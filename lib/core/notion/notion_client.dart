import 'dart:async';
import 'dart:convert';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:http/http.dart' as http;

/// The Notion API version this client speaks.
///
/// Notion asks every request to name the version it is written against, and
/// the answer changes what the API returns - the query endpoint, the data
/// source shape and the block types all moved between versions. Pinning it
/// here means the client and the tests agree on one shape, and a future
/// upgrade is one line rather than a hunt.
///
/// The value is the one the API documents as current; it is not read from the
/// network, so it cannot change under the app.
const String kNotionApiVersion = '2026-03-11';

/// One page of query results.
///
/// The results are the wire shape, not typed objects: the domain reads them
/// through a mapper that knows Notion's own vocabulary, and a transport type
/// of its own would be a second shape to keep in step.
class NotionQueryPage {
  const NotionQueryPage({
    required this.results,
    required this.hasMore,
    this.nextCursor,
    this.incompleteReason,
  });

  /// The pages or rows the query returned.
  final List<Map<String, dynamic>> results;

  /// Whether Notion says there is more.
  final bool hasMore;

  /// The cursor for the next page, handed back to Notion unchanged.
  ///
  /// Null with [hasMore] true would be a broken answer, so the client treats
  /// it as the end of the list rather than asking for the same page forever.
  final String? nextCursor;

  /// Why the answer is not the whole answer, when Notion says so.
  ///
  /// Notion caps what one query may return and says so instead of quietly
  /// handing over fewer rows. The list is real, and it may be missing rows -
  /// so the reader is told, rather than being left to believe they had
  /// reached the end of the table.
  final String? incompleteReason;

  /// Whether this page is the whole answer.
  bool get isComplete => incompleteReason == null;
}

/// One page of a block's children.
class NotionBlockPage {
  const NotionBlockPage({
    required this.blocks,
    required this.hasMore,
    this.nextCursor,
  });

  /// The child blocks, in the order Notion returned them.
  final List<Map<String, dynamic>> blocks;

  /// Whether Notion says there is more.
  final bool hasMore;

  /// The cursor for the next page, handed back to Notion unchanged.
  final String? nextCursor;
}

/// The shape both kinds of page are read into, before it is named.
///
/// Query results and block children come back with the same three parts and
/// differ only in what the rows are called. Reading them into one shape
/// keeps the two readers from drifting apart, and the names the domain uses
/// stay on the outside of it.
class _RawPage {
  const _RawPage({
    required this.results,
    required this.hasMore,
    this.nextCursor,
    this.incompleteReason,
  });

  final List<Map<String, dynamic>> results;
  final bool hasMore;
  final String? nextCursor;
  final String? incompleteReason;
}

/// One column of a data source, as the table described it.
///
/// Notion nests a column's settings under a key with its own type name
/// (`{"type": "multi_select", "multi_select": {"options": [...]}}`), so a
/// column's words arrive in the same request that says what the column *is*.
/// Reading them there is why this class exists: the alternative is a second
/// request, which is a second moment at which the table can have changed.
///
/// [options] is not empty when a column has no choices to offer - it is
/// **null** then. A caller that cannot tell "the table offered no words" from
/// "the answer carried none" would read a truncated response as an empty
/// vocabulary and refuse a write the workspace would have accepted.
class NotionPropertyColumn {
  const NotionPropertyColumn({required this.type, this.options});

  /// The column's type, as Notion named it (`date`, `multi_select`, `formula`).
  final String type;

  /// The words the column selects from, in the order the table lists them.
  ///
  /// Null means this column's answer carried no option list at all, which is a
  /// different fact from an empty one: a `select` column with zero options
  /// refuses every word, while a column whose options never arrived has simply
  /// not been asked.
  final List<String>? options;
}

/// A data source's columns, from the one request that describes the table.
///
/// This is metadata about a table rather than an article's content, which is
/// why it is typed here while query results stay the wire shape: the mapper
/// that reads a page has to interpret values, whereas a column list is already
/// a fact the app asks a question about, and [NotionDataSource] sets the
/// precedent for naming it.
///
/// [types] and [optionWords] answer the two questions the app actually asks -
/// which kind is this column, and which words does it offer - and they are
/// derived from [columns] rather than stored beside it, so a caller cannot be
/// handed a type and a word list that disagree about the table they came from.
class NotionPropertySchema {
  const NotionPropertySchema(this.columns);

  /// The columns by name, in the order the table listed them.
  final Map<String, NotionPropertyColumn> columns;

  /// Each column's type - the shape a column mapping check reads.
  Map<String, String> get types => {
    for (final entry in columns.entries) entry.key: entry.value.type,
  };

  /// The words each column offers, for the columns whose answer carried an
  /// option list.
  ///
  /// A column absent from this map has not been asked, which is what the
  /// writing side refuses on: promising a word the app never saw is how a tag
  /// gets silently dropped.
  Map<String, Set<String>> get optionWords => {
    for (final entry in columns.entries)
      if (entry.value.options != null)
        entry.key: Set<String>.of(entry.value.options!),
  };
}

/// One data source of a Notion database.
///
/// A database may hold several - the "multi source" databases - and each one
/// is queried on its own.
class NotionDataSource {
  const NotionDataSource({required this.id, required this.title});

  /// The data source's id, which is what the query endpoint takes.
  final String id;

  /// The data source's name, as the workspace wrote it.
  final String title;
}

/// The Notion API client.
///
/// What it is responsible for, and nothing else:
///
/// * sends the `Notion-Version` header and the bearer token on every request,
///   because Notion refuses a request that names no version and one that
///   names no integration;
/// * turns an HTTP status into a stable error code, so the layer above never
///   has to know what 429 means;
/// * waits when Notion asks it to wait - `Retry-After` on a 429 or a 529 -
///   but only for as long as it is willing to, and says so when it gives up;
/// * hands the cursor back exactly as Notion wrote it, because a cursor is
///   Notion's own token and re-encoding it is how a page gets skipped.
///
/// The token is read through a callback rather than held in a field, so the
/// client never keeps a credential alive longer than a request needs it and
/// a store that rotates it is picked up on the next call.
class NotionClient {
  NotionClient({
    required this.baseUrl,
    required Future<String?> Function() readToken,
    http.Client? httpClient,
    this.timeout = AppDurations.requestTimeout,
    Future<void> Function(Duration)? delay,
  }) : _readToken = readToken,
       _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _delay = delay ?? Future<void>.delayed;

  /// Where the requests go: Notion's API origin.
  final Uri baseUrl;

  /// The client every request goes through.
  final http.Client _httpClient;

  /// Whether this client owns the HTTP client and has to close it.
  ///
  /// A client that was handed one does not: the owner of that client closes
  /// it, and closing it twice is not something a container should have to
  /// think about.
  final bool _ownsHttpClient;

  /// Reads the integration token at the moment a request is made.
  ///
  /// It is a callback and not a field because the token lives in the
  /// platform's secure storage: reading it is asynchronous, and a store that
  /// rotates it must be picked up on the next call rather than on the next
  /// launch.
  final Future<String?> Function() _readToken;

  /// Releases the HTTP client, when this client owns it.
  ///
  /// The Notion source has its own scope, and a scope that is thrown away
  /// takes its transport with it: an HTTP client left open keeps its
  /// connections - and, in a workspace's shared quota, its share of it -
  /// for a source the app is no longer reading.
  void close() {
    if (!_ownsHttpClient) return;
    _httpClient.close();
  }

  /// How long one request may take.
  final Duration timeout;

  /// How the client waits between a rate-limited attempt and the next one.
  final Future<void> Function(Duration) _delay;

  /// Asks who the token belongs to.
  ///
  /// This is the reachability probe for a Notion source: a 200 says both that
  /// the origin answers and that the credential works, and a 401 says the
  /// credential does not. There is no separate health endpoint to ask.
  Future<Map<String, dynamic>> readWorkspace() async {
    final body = await _send('GET', '/v1/users/me');
    if (body is! Map<String, dynamic>) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    return body;
  }

  /// Reads one page.
  ///
  /// A page and its body are two requests: this one answers the page's own
  /// properties, and the body comes from the page's blocks.
  Future<Map<String, dynamic>> readPage({required String pageId}) async {
    final body = await _send('GET', '/v1/pages/$pageId');
    if (body is! Map<String, dynamic>) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    return body;
  }

  /// The data sources a database holds.
  ///
  /// A Notion database may be made of several data sources - the "multi
  /// source" databases - and the query endpoint takes a *data source* id, not
  /// a database id. Using the database id where the data source id belongs
  /// is a 404 that reads like the database is gone, so the id is looked up
  /// first.
  Future<List<NotionDataSource>> readDataSources({
    required String databaseId,
  }) async {
    final body = await _send('GET', '/v1/databases/$databaseId');
    if (body is! Map<String, dynamic>) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    final raw = body['data_sources'];
    if (raw is! List) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    return [
      for (final item in raw)
        if (item is Map<String, dynamic> && item['id'] is String)
          NotionDataSource(
            id: item['id'] as String,
            title: _plainTextOf(item['title']),
          ),
    ];
  }

  /// The columns a data source declares: each one's type, and the words it
  /// offers when it selects from a list.
  ///
  /// A page's payload shows the columns **it filled in**, which is not the same
  /// question: an article whose date column is empty is indistinguishable from
  /// a table that never had a date column, and a misconfigured map then reads
  /// as "this article has no date" instead of "you pointed me at a checkbox".
  /// The schema answers that from the table itself, before any page is fetched
  /// - which is also the cheapest possible request to make it with (one call,
  /// no paging, no quota worth mentioning).  Notion files a data source's
  /// properties as an object keyed by name, with the same name repeated inside
  /// each entry. The key is what is returned: it is what a page's `properties`
  /// object is keyed by, so the two always agree, and a workspace that renamed
  /// a column without Notion updating the inner `name` would otherwise produce
  /// a schema that matches nothing.  An entry with no `type` is skipped rather
  /// than guessed: a caller that cannot see a column says so, which is honest,
  /// and a caller that invents one does not.
  ///
  /// The option list is read from the entry nested under the type's own name,
  /// so no copy of "which types select" is kept here. The table is the only
  /// place that knows whether a column offers words; a client that decided by
  /// type would be a second opinion, and it would be the one that goes stale
  /// when Notion adds a type.
  Future<NotionPropertySchema> readPropertyColumns({
    required String dataSourceId,
  }) async {
    final body = await _send('GET', '/v1/data_sources/$dataSourceId');
    if (body is! Map<String, dynamic>) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    final raw = body['properties'];
    if (raw is! Map) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    final columns = <String, NotionPropertyColumn>{};
    for (final entry in raw.entries) {
      if (entry.key is! String) continue;
      final value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final type = value['type'];
      if (type is! String || type.isEmpty) continue;
      columns[entry.key as String] = NotionPropertyColumn(
        type: type,
        options: _optionNamesOf(value[type]),
      );
    }
    return NotionPropertySchema(columns);
  }

  /// The words a column's settings list, or null when it lists none.
  ///
  /// Shape-driven on purpose: `value[type]` is where Notion puts a type's own
  /// settings, and `options` is where the selecting types put their words. An
  /// option that carries no name is skipped - a word the app cannot write is
  /// not a word the app can promise - while the column itself is still
  /// reported, because losing it would answer "no such column" to a reader who
  /// was asking about a column that does exist.
  List<String>? _optionNamesOf(Object? settings) {
    if (settings is! Map) return null;
    final options = settings['options'];
    if (options is! List) return null;
    final names = <String>[];
    for (final option in options) {
      if (option is! Map) continue;
      final name = option['name'];
      if (name is String && name.isNotEmpty) names.add(name);
    }
    return names;
  }

  /// The words of a Notion rich text list, with no formatting in them.
  ///
  /// Kept here rather than borrowed from the domain layer: the client is
  /// below the domain, and the domain must not be below it.
  String _plainTextOf(Object? richText) {
    if (richText is! List) return '';
    final buffer = StringBuffer();
    for (final part in richText) {
      if (part is! Map<String, dynamic>) continue;
      final text = part['plain_text'];
      if (text is String) buffer.write(text);
    }
    return buffer.toString();
  }

  /// Queries a data source - the table of pages the workspace shares with the
  /// integration.
  ///
  /// [cursor] is the cursor Notion handed out for the next page, given back
  /// unchanged. [pageSize] is capped at the API's own limit: asking for more
  /// is not an error, it is silently ignored, and a reader would then wonder
  /// why the page is short.
  ///
  /// [filter] is Notion's own filter shape, handed over untouched: the
  /// repository knows which property it means, and this layer has no opinion
  /// about what a filter is.
  Future<NotionQueryPage> queryDataSource({
    required String dataSourceId,
    String? cursor,
    int? pageSize,
    Map<String, dynamic>? filter,
  }) async {
    final body = <String, dynamic>{
      'page_size': _pageSize(pageSize),
      if (cursor != null && cursor.isNotEmpty) 'start_cursor': cursor,
      'filter': ?filter,
    };
    final answer = await _send(
      'POST',
      '/v1/data_sources/$dataSourceId/query',
      body: body,
    );
    return _pageOf(answer, 'results');
  }

  /// Reads a block's children - the body of a page, one level at a time.
  ///
  /// Notion's blocks nest, so a page's body is read by walking down: this
  /// reads one level, and the caller asks again for the children of a block
  /// that has any.
  Future<NotionBlockPage> readBlockChildren({
    required String blockId,
    String? cursor,
    int? pageSize,
  }) async {
    final query = <String, String>{
      'page_size': '${_pageSize(pageSize)}',
      if (cursor != null && cursor.isNotEmpty) 'start_cursor': cursor,
    };
    final answer = await _send(
      'GET',
      '/v1/blocks/$blockId/children',
      query: query,
    );
    return _blockPageOf(answer, 'results');
  }

  /// Writes a page's properties, leaving the body alone.
  ///
  /// `PATCH /v1/pages/{id}` with only a `properties` key: Notion merges the
  /// columns named and keeps every other column as it was, which is the whole
  /// reason this app can write a poem's tag without rewriting its title. The
  /// body of a page is not this request's business - a write that changed the
  /// properties and the blocks in one call could not say which half failed, and
  /// the account plans them as separate requests for exactly that reason.
  ///
  /// [properties] is the payload this app's own serializer builds from a
  /// [NotionWritePlan] (`notionWriteProperties`), so the columns named here are
  /// the columns the plan said would take the value: a name Notion does not
  /// have in this data source is a bug above this client, and it comes back as
  /// a 400 whose cause the reader is told through [NotionApiException.notionCode]
  /// rather than through Notion's quoted prose.
  Future<Map<String, dynamic>> updatePageProperties({
    required String pageId,
    required Map<String, dynamic> properties,
  }) async {
    final id = pageId.trim();
    if (id.isEmpty) {
      throw const NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '写回需要页面的编号',
        kind: FailureKind.validation,
      );
    }
    if (properties.isEmpty) {
      // An empty properties object is accepted and does nothing, which is a
      // request spent to say nothing. The account already refuses a write with
      // no columns to carry; this is the same rule at the transport.
      throw const NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '写回没有任何要写的栏',
        kind: FailureKind.validation,
      );
    }
    final answer = await _send(
      'PATCH',
      '/v1/pages/$id',
      body: <String, dynamic>{'properties': properties},
      writing: true,
    );
    return _objectOf(answer, 'page');
  }

  /// Creates a new row of the data source named [dataSourceId] and answers its id, or
  /// **null** when Notion accepted the request and this app cannot tell which row.
  ///
  /// `POST /v1/pages`, with `parent` pointed at a **data source** rather than a page:
  /// that is the shape Notion requires for a row of a table (`docs/multi-source-program.md`,
  /// §二·附). The id comes back as a plain string because it is the only fact the caller
  /// needs — the columns the row now holds are read back through the reader, never from
  /// this answer, exactly as for [updatePageProperties].
  ///
  /// **null is not a failure and never means "nothing was created".** It means the answer
  /// arrived as accepted and said nothing readable: no `id`, a blank one, a body that is not
  /// a page object, JSON this client cannot read. In every one of those the row is likely
  /// already in the author's table. That is why this returns a nullable id instead of throwing
  /// the way [readPage] does: an exception is what the layer above turns into a *retryable*
  /// stop, and a retryable stop on a create is how one article becomes two rows. Notion offers
  /// no idempotency key on this endpoint to make a second POST safe, and no delete verb to
  /// take the first one back, so the only honest channel is a value that says "accepted,
  /// unidentified" and lets the caller report it as unknown.
  ///
  /// A throw here still means something specific: the request was refused or never answered,
  /// and the caller can tell which from the code - which is exactly the case where sending
  /// again costs one request rather than one duplicate.
  Future<String?> createPage({
    required String dataSourceId,
    required Map<String, dynamic> properties,
  }) async {
    final table = dataSourceId.trim();
    if (table.isEmpty) {
      throw const NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '新建一行需要数据源编号',
        kind: FailureKind.validation,
      );
    }
    if (properties.isEmpty) {
      // A POST with no properties creates a nameless row the table shows as "Untitled",
      // which is a row nobody asked for and this app cannot point at afterwards.
      throw const NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '新建一行没有任何要写的栏',
        kind: FailureKind.validation,
      );
    }
    final answer = await _send(
      'POST',
      '/v1/pages',
      body: <String, dynamic>{
        'parent': <String, dynamic>{
          'type': 'data_source_id',
          'data_source_id': table,
        },
        'properties': properties,
      },
      writing: true,
    );
    // Read defensively rather than through `_objectOf`: that helper throws on a shape it did
    // not expect, and after an accepted POST a throw is the one answer the caller must not
    // receive - it reads as "the write did not happen".
    if (answer is! Map) return null;
    if (answer['object'] != 'page') return null;
    final created = answer['id'];
    if (created is! String) return null;
    final id = created.trim();
    // Never a blank string standing in for a real id: an empty id would let the caller
    // "record" a row that points nowhere, which is worse than admitting it is unknown.
    return id.isEmpty ? null : id;
  }

  /// Appends a batch of blocks to the end of a page or block.
  ///
  /// `PATCH /v1/blocks/{id}/children`. Notion gives an append no idempotency
  /// key, so the batch a caller sends is a batch the caller has to be able to
  /// name again: [children] arrives in reading order and the caller resumes at
  /// a whole batch, never at half of one (docs/multi-source-program.md, P2 的
  /// 第九片). [afterBlockId] inserts after that block instead of at the end.
  ///
  /// The cap is enforced here, before the request: Notion accepts at most
  /// [AppLimits.notionBlockChildrenPerRequest] children per call, and a caller
  /// that sent more would learn it from a 400 - after which it could not tell
  /// whether the workspace had already taken the first hundred. Refusing
  /// locally keeps that question answerable.
  Future<NotionBlockPage> appendBlockChildren({
    required String blockId,
    required List<Map<String, dynamic>> children,
    String? afterBlockId,
  }) async {
    final id = blockId.trim();
    if (id.isEmpty) {
      throw const NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '追加正文需要父块的编号',
        kind: FailureKind.validation,
      );
    }
    if (children.isEmpty) {
      throw const NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '追加正文没有任何要写的块',
        kind: FailureKind.validation,
      );
    }
    final limit = AppLimits.notionBlockChildrenPerRequest;
    if (children.length > limit) {
      throw NotionApiException(
        code: NotionApiException.codeRefusedLocally,
        message: '一次追加最多 $limit 个块，这次带了 ${children.length} 个',
        kind: FailureKind.validation,
      );
    }
    final after = afterBlockId?.trim();
    final body = <String, dynamic>{
      'children': children,
      if (after != null && after.isNotEmpty)
        'position': <String, dynamic>{
          'type': 'after_block',
          'after_block': <String, dynamic>{'id': after},
        },
    };
    final answer = await _send(
      'PATCH',
      '/v1/blocks/$id/children',
      body: body,
      writing: true,
    );
    return _blockPageOf(answer, 'results');
  }

  /// The one object an answer names, or a parse failure saying it was not one.
  ///
  /// A write's answer is only read for its `object` and `id`: the app has to be
  /// able to say "the row exists and answered", and the values it now holds are
  /// read back through the reader when the screen wants them. Echoing a write's
  /// whole answer into the domain would be a second, worse mapper.
  Map<String, dynamic> _objectOf(Object? answer, String field) {
    if (answer is! Map) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    // The answer's own `object` field is what decides: Notion replies to a page
    // patch with `page` and to an append with `list`, so a caller that expected
    // one and got the other was pointed at the wrong endpoint - which is worth
    // noticing here rather than three layers up.
    if (answer['object'] != field) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    return Map<String, dynamic>.from(answer);
  }

  /// The size to ask for, capped at what the API accepts.
  int _pageSize(int? asked) {
    final wanted = asked ?? AppLimits.notionPageSize;
    if (wanted <= 0) return AppLimits.notionPageSize;
    if (wanted > AppLimits.notionPageSize) return AppLimits.notionPageSize;
    return wanted;
  }

  /// Reads one page of results out of an answer.
  ///
  /// The raw answer is read once and shaped into whichever page type the
  /// caller asked for: the two differ only in the name of the field that
  /// holds the rows, and a shared reader keeps them from drifting apart.
  _RawPage _rawPageOf(Object? answer, String field) {
    if (answer is! Map<String, dynamic>) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    final raw = answer[field];
    if (raw is! List) {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
    final results = <Map<String, dynamic>>[
      for (final item in raw)
        if (item is Map<String, dynamic>) item,
    ];
    final hasMore = answer['has_more'] == true;
    final cursor = answer['next_cursor'];
    final status = answer['request_status'];
    String? incomplete;
    if (status is Map<String, dynamic>) {
      final reason = status['incomplete_reason'];
      if (reason is String && reason.isNotEmpty) incomplete = reason;
    }
    return _RawPage(
      results: results,
      hasMore: hasMore,
      // A cursor is Notion's own token: it is handed back exactly as it came.
      nextCursor: cursor is String && cursor.isNotEmpty ? cursor : null,
      incompleteReason: incomplete,
    );
  }

  /// A page of query results.
  NotionQueryPage _pageOf(Object? answer, String field) {
    final raw = _rawPageOf(answer, field);
    return NotionQueryPage(
      results: raw.results,
      hasMore: raw.hasMore,
      nextCursor: raw.nextCursor,
      incompleteReason: raw.incompleteReason,
    );
  }

  /// A page of a block's children.
  NotionBlockPage _blockPageOf(Object? answer, String field) {
    final raw = _rawPageOf(answer, field);
    return NotionBlockPage(
      blocks: raw.results,
      hasMore: raw.hasMore,
      nextCursor: raw.nextCursor,
    );
  }

  /// Sends one request and returns the decoded body.
  ///
  /// [body] is sent as JSON; the answer is decoded as JSON, and a body that
  /// is not JSON is a parse failure rather than a silent empty result.
  ///
  /// A rate-limited or busy answer is waited out once, because Notion's
  /// `Retry-After` is the only thing that knows how long the shared quota
  /// needs. The wait is capped: a workspace whose quota is spent for an hour
  /// must not hold the reader's screen for an hour, so past the cap the
  /// client gives up and says the quota is spent.
  Future<Object?> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool writing = false,
  }) async {
    final token = await _readToken();
    if (token == null || token.isEmpty) {
      // Asking without a credential is the same mistake as sending a wrong
      // one, and it costs a round trip to find out.
      throw const NotionApiException(
        code: NotionApiException.codeUnauthorized,
        message: '还没有配置 Notion 令牌',
        kind: FailureKind.auth,
      );
    }
    final uri = baseUrl.replace(
      path: path,
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
    for (var attempt = 1; attempt <= AppLimits.notionMaxAttempts; attempt++) {
      final response = await _sendOnce(method, uri, token, body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return _decode(response.bodyBytes);
      }
      final failure = _failureFor(response, writing: writing);
      final isLast = attempt == AppLimits.notionMaxAttempts;
      if (isLast || !_isRetryable(failure)) throw failure;
      final wait = _waitFor(failure);
      // Past the cap the client does not wait: the reader is told the quota
      // is spent, and the screen is theirs again.
      if (wait > AppDurations.notionRetryAfterCap) throw failure;
      if (wait > Duration.zero) await _delay(wait);
    }
    // The loop always returns or throws; this is only here so the analyzer
    // can see that the method cannot fall through.
    throw const NotionApiException(
      code: NotionApiException.codeServerError,
      message: 'Notion 服务暂时不可用，请稍后重试',
      kind: FailureKind.server,
    );
  }

  /// Whether a failure is worth one more try.
  ///
  /// Only the answer that means "not now, try again": the workspace's quota
  /// is spent - which is what a 429 and a 529 both mean here, so they share
  /// one code. A wrong token or a missing share is not going to change, and
  /// asking again would only waste the reader's time.
  ///
  /// This is also why the client dares to retry a **write**. A 429 and a 529 are
  /// answered before the body is processed, so the batch that was refused was
  /// not applied, and sending it again is the same single write rather than the
  /// two that a blind retry of a 500 could leave in the author's page - Notion
  /// gives an append no idempotency key to tell them apart with. A 500, which
  /// says nothing about whether the write landed, is therefore never retried:
  /// the reader is told it stopped, and the resume is the account's whole-batch
  /// `remainingAfter`.
  bool _isRetryable(NotionApiException failure) =>
      failure.code == NotionApiException.codeRateLimited;

  /// How long to wait before the second attempt.
  ///
  /// Notion's own word first; when it did not give one, the client's own
  /// short backoff. The answer is never negative.
  Duration _waitFor(NotionApiException failure) {
    final asked = failure.retryAfter;
    if (asked == null) return AppDurations.notionRetryBackoff;
    if (asked.isNegative) return Duration.zero;
    return asked;
  }

  /// One request, without the retry around it.
  ///
  /// The body is read here rather than in [http.Client.get]: a streamed
  /// answer that breaks halfway through has to fail the same way a missing
  /// one does, and the two are only the same once the bytes are in hand.
  Future<http.Response> _sendOnce(
    String method,
    Uri uri,
    String token,
    Map<String, dynamic>? body,
  ) async {
    final started = DateTime.now();
    try {
      final streamed = await _httpClient
          .send(_request(method, uri, token, body))
          .timeout(timeout);
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(timeout);
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      AppLogger.debug(
        'notion $method ${uri.path} -> ${response.statusCode} (${elapsed}ms)',
      );
      return response;
    } on TimeoutException {
      throw const NotionApiException(
        code: NotionApiException.codeTimeout,
        message: '请求超时，请稍后重试',
        kind: FailureKind.timeout,
      );
    } on Object catch (error) {
      // The cause goes to the log and not into the exception, because the
      // exception is what a reader sees and "check your network" is the right
      // sentence for them. It is not the right sentence for whoever is reading
      // a red test: a request that died for a reason unrelated to the network -
      // a body this client could not even write - otherwise reads as
      // `notion.network` with nothing left to follow.
      AppLogger.debug(
        'notion $method ${uri.path} failed before it was read: $error',
      );
      throw const NotionApiException(
        code: NotionApiException.codeNetwork,
        message: '无法连接到网络，请检查网络设置',
        kind: FailureKind.network,
      );
    }
  }

  /// The request as it goes on the wire.
  ///
  /// The token is in the header and nowhere else: it is never logged, never
  /// put in a URL and never part of an error message.
  http.Request _request(
    String method,
    Uri uri,
    String token,
    Map<String, dynamic>? body,
  ) {
    final request = http.Request(method, uri);
    request.headers['Authorization'] = 'Bearer $token';
    request.headers['Notion-Version'] = kNotionApiVersion;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      // The bytes, not `request.body`. `http.Request.body` encodes with the
      // charset named in `Content-Type` and falls back to **latin-1** when there
      // is none, and `latin1.encode('关于春天')` throws - so the one line that
      // looked like the simplest in this file was a write that could not carry a
      // Chinese title. JSON is UTF-8 by definition (RFC 8259), which is also why
      // the header carries no charset parameter: the mirror of [_decode], which
      // reads the answer as UTF-8 for the same reason.
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    return request;
  }

  /// The decoded body, or a parse failure.
  ///
  /// The bytes are read as UTF-8 whatever the content type says. Notion's
  /// API answers JSON, and JSON is UTF-8 by definition (RFC 8259), so a
  /// header that says something else - a proxy that rewrote it, a transport
  /// that did not set one - must not turn a Chinese title into mojibake.
  Object? _decode(List<int> bytes) {
    if (bytes.isEmpty) return null;
    try {
      final raw = utf8.decode(bytes);
      if (raw.trim().isEmpty) return null;
      return jsonDecode(raw);
    } on FormatException {
      throw const NotionApiException(
        code: NotionApiException.codeParse,
        message: 'Notion 的回答不是预期格式',
        kind: FailureKind.server,
      );
    }
  }

  /// The failure a status answers with.
  ///
  /// A rate-limited or busy answer is waited out once, because Notion's own
  /// `Retry-After` is the only thing that knows how long the shared quota
  /// needs. The wait is capped: a workspace whose quota is spent for an hour
  /// must not hold the reader's screen for an hour, so past the cap the
  /// client gives up and says the quota is spent.
  /// Turns an answer into the exception the app reports.
  ///
  /// [writing] changes the *sentence*, not the code: a 403 on a read means the
  /// integration was never shared the table, and a 403 on a write means it was
  /// shared for reading only - which is the same table with a different setting,
  /// and a reader who is told to "share the data source" has already done it.
  /// Notion's own machine code rides along on every branch
  /// ([NotionApiException.notionCode]) because the code is what tells a write's
  /// 400 apart: `validation_error` on a properties write and the same code on a
  /// children write are different broken things, and the account says which one
  /// was in flight.
  NotionApiException _failureFor(
    http.Response response, {
    bool writing = false,
  }) {
    final status = response.statusCode;
    final notionCode = _notionCodeOf(response);
    NotionApiException fail({
      required String code,
      required String message,
      required FailureKind kind,
      Duration? retryAfter,
    }) => NotionApiException(
      code: code,
      message: message,
      kind: kind,
      statusCode: status,
      retryAfter: retryAfter,
      notionCode: notionCode,
    );
    if (status == 401) {
      return fail(
        code: NotionApiException.codeUnauthorized,
        message: 'Notion 令牌无效或已失效',
        kind: FailureKind.auth,
      );
    }
    if (status == 403) {
      return fail(
        code: NotionApiException.codeForbidden,
        message: writing
            // Sharing a table for reading and sharing it for writing are two
            // settings, and a reader told to "share it" has usually done the
            // first one already. Notion says this as `restricted_resource`.
            ? '这个 Notion 集成只能读这张表，写不进去'
            : '这个 Notion 集成没有权限读取该内容',
        kind: FailureKind.permission,
      );
    }
    if (status == 404) {
      return fail(
        code: NotionApiException.codeNotFound,
        message: writing
            // Either the row was deleted in the workspace or the integration
            // lost its share of it; both mean the same to the writer: the
            // thing this write was addressed to is not there to address.
            ? '要写的那个页面或块已经不在这张表里了'
            : '找不到这个 Notion 数据源',
        kind: FailureKind.validation,
      );
    }
    if (status == 406) {
      // Notion answers 406 when the query asked for more rows than one
      // answer may hold. The rows are real, and they are not all of them.
      return fail(
        code: NotionApiException.codeIncomplete,
        message: '这次查询的结果不完整，Notion 限制了单次返回的条数',
        kind: FailureKind.validation,
      );
    }
    if (status == 429 || status == 529) {
      return fail(
        code: NotionApiException.codeRateLimited,
        message: 'Notion 的请求额度暂时用尽，请稍后再试',
        kind: FailureKind.server,
        retryAfter: _retryAfterOf(response),
      );
    }
    if (status >= 500) {
      return fail(
        code: NotionApiException.codeServerError,
        message: 'Notion 服务暂时不可用，请稍后重试',
        kind: FailureKind.server,
      );
    }
    return fail(
      code: NotionApiException.codeBadRequest,
      message: writing ? 'Notion 拒绝了这次写入' : 'Notion 拒绝了这次请求',
      kind: FailureKind.validation,
    );
  }

  /// Notion's own machine code out of an error body, if it is one.
  ///
  /// Notion answers a refusal with `{"object":"error","code":"...",
  /// "message":"..."}`. Only the code is read, and only in the shape a code has
  /// (`validation_error`, `object_not_found`, `rate_limited`, …): the message
  /// next to it quotes the rejected value back, and an exception that carries
  /// it would carry a piece of the author's article into every log line. A body
  /// that is not JSON, has no code, or puts prose where the code goes yields
  /// null - which is what the reader gets today, and no worse.
  String? _notionCodeOf(http.Response response) {
    final Object? decoded;
    try {
      decoded = _decode(response.bodyBytes);
    } on Object {
      return null;
    }
    if (decoded is! Map) return null;
    if (decoded['object'] != 'error') return null;
    final code = decoded['code'];
    if (code is! String) return null;
    return RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(code) ? code : null;
  }

  /// How long Notion asked the client to wait.
  ///
  /// `Retry-After` is either a number of seconds or an HTTP date; the number
  /// is the one Notion sends for a quota, and a date is parsed as "from
  /// now" so a clock that disagrees cannot make the wait negative.
  Duration? _retryAfterOf(http.Response response) {
    final header = response.headers['retry-after'];
    if (header == null) return null;
    final seconds = int.tryParse(header.trim());
    if (seconds != null) {
      if (seconds <= 0) return Duration.zero;
      return AppDurations.notionRetryAfter(seconds);
    }
    final when = DateTime.tryParse(header.trim());
    if (when == null) return null;
    final delta = when.difference(DateTime.now());
    if (delta.isNegative) return Duration.zero;
    return delta;
  }
}
