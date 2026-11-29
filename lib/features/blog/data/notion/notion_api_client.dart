import 'dart:async';
import 'dart:convert';

import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:http/http.dart' as http;

/// Raised for every Notion transport or protocol problem, already classified.
///
/// The adapter above turns this into one [Failure] with the stable codes below;
/// nothing above this layer parses a Notion error body.
class NotionApiException implements Exception {
  const NotionApiException(
    this.code,
    this.message, {
    this.httpStatus,
    this.retryAfter,
    this.cause,
  });

  /// One of the `notion.*` codes this app keys on.
  final String code;
  final String message;
  final int? httpStatus;

  /// The server's `Retry-After` for a 429/529.
  final Duration? retryAfter;

  /// Diagnostic only; never shown.
  final Object? cause;

  @override
  String toString() =>
      'NotionApiException($code${httpStatus == null ? '' : ', $httpStatus'})';
}

/// Stable codes shared with the UI and the tests.
abstract final class NotionErrorCode {
  static const unauthorized = 'notion.unauthorized';
  static const notFound = 'notion.not_found';
  static const rateLimited = 'notion.rate_limited';
  static const invalidRequest = 'notion.invalid_request';
  static const conflict = 'notion.conflict';
  static const server = 'notion.server';
  static const network = 'notion.network';
  static const timeout = 'notion.timeout';
  static const offline = 'notion.offline';

  /// The database has more rows than Notion returns in one page and the answer
  /// may be incomplete.
  static const incomplete = 'notion.incomplete';
}

/// A token bucket for the documented per-connection limits.
///
/// Notion allows 180 requests per minute (about 3/s) on Free and Plus and 600
/// on Business/Enterprise, plus a separate ~3/s limit for data source queries,
/// and answers 429 with `Retry-After` when a caller exceeds either. Two things
/// follow, and both are here rather than at a call site:
///
/// * the client paces itself *before* sending, so a page of blocks (N requests)
///   does not burn the minute's budget and turn into a wall of 429s;
/// * a 429 is respected exactly as instructed and retried a bounded number of
///   times. A silent unbounded retry would look like a hang.
class NotionRateLimiter {
  NotionRateLimiter({
    this.maxRequestsPerMinute = 180,
    this.maxQueryPerSecond = 3,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// The per-minute budget (180 on Free/Plus, 600 on Business/Enterprise).
  final int maxRequestsPerMinute;

  /// The separate data-source query budget.
  final int maxQueryPerSecond;

  final DateTime Function() _clock;
  final List<DateTime> _sent = [];

  /// Waits until a request may be sent. [isQuery] applies the stricter query
  /// limit as well.
  Future<void> acquire({bool isQuery = false}) async {
    while (true) {
      final now = _clock();
      _sent.removeWhere(
        (stamp) => now.difference(stamp) > const Duration(minutes: 1),
      );
      final wait = _waitFor(now, isQuery: isQuery);
      if (wait == null) {
        _sent.add(now);
        return;
      }
      await Future<void>.delayed(wait);
    }
  }

  Duration? _waitFor(DateTime now, {required bool isQuery}) {
    if (_sent.length >= maxRequestsPerMinute) {
      final oldest = _sent.first;
      final until = oldest.add(const Duration(minutes: 1));
      if (until.isAfter(now)) return until.difference(now);
    }
    if (isQuery) {
      // Count the queries in the last second: at most maxQueryPerSecond.
      final window = now.subtract(const Duration(seconds: 1));
      final recent = _sent.where((stamp) => stamp.isAfter(window)).length;
      if (recent >= maxQueryPerSecond) {
        return const Duration(milliseconds: 350);
      }
    }
    return null;
  }

  /// Records a wait the server asked for, so the next request does not open a
  /// fresh request into an exhausted window.
  void penalize(Duration retryAfter) {
    final until = _clock().add(retryAfter);
    // One synthetic entry per second of the wait keeps the minute window from
    // emptying while the server is still counting.
    final seconds = retryAfter.inSeconds.clamp(1, 60);
    for (var i = 0; i < seconds && _sent.length < maxRequestsPerMinute; i++) {
      _sent.add(until.subtract(Duration(seconds: i + 1)));
    }
  }
}

/// The Notion REST surface this app uses, and nothing more.
///
/// Pinned to `Notion-Version: 2026-03-11`, the version whose data-source model
/// this app targets: pages are created with `parent.data_source_id`, a database
/// is read to discover its data sources, and a data source is read for its
/// schema and queried for its rows.
///
/// Deliberate behaviour:
///
/// * unknown response fields are ignored - Notion only adds fields within a
///   version, so refusing them would break the app on a platform-side
///   improvement;
/// * every request sets the version header (a missing one is a 400 from the
///   server, and the SDK would have hidden that mistake);
/// * a 401 revokes nothing here - the token is the user's, and this client only
///   reports it;
/// * at most [_maxRetries] retries per request, so a wedged server becomes a
///   visible failure rather than a spinner.
class NotionApiClient {
  NotionApiClient({
    required this.token,
    http.Client? httpClient,
    ConnectionChecker? connectionChecker,
    NotionRateLimiter? rateLimiter,
    this.apiBaseUrl = 'https://api.notion.com',
    this.notionVersion = '2026-03-11',
    DateTime Function()? clock,
  }) : _http = httpClient ?? http.Client(),
       _connectionChecker = connectionChecker,
       _limiter = rateLimiter ?? NotionRateLimiter(),
       _clock = clock ?? DateTime.now;

  /// The user's integration token. Held in memory only; the caller reads it
  /// from secure storage for the lifetime of one operation.
  final String token;

  final http.Client _http;
  final ConnectionChecker? _connectionChecker;
  final NotionRateLimiter _limiter;
  final String apiBaseUrl;
  final String notionVersion;
  final DateTime Function() _clock;

  static const _maxRetries = 3;
  static const _pageSize = 100;

  /// Fetches the bot and workspace the token belongs to.
  Future<NotionIdentity> me() async {
    final json = await _request('GET', '/v1/users/me');
    return NotionIdentity(
      botId: _string(json['id']),
      workspaceName: _string(json['bot']?['workspace_name']) ??
          _string(json['name']) ??
          '',
    );
  }

  /// Every data source the integration has been shared with.
  ///
  /// With the 2025-09-03 model a database contains one or more data sources;
  /// search returns both objects, and only the data sources can be queried.
  Future<List<NotionDataSourceRef>> searchDataSources() async {
    final json = await _request(
      'POST',
      '/v1/search',
      body: {
        'filter': {'property': 'object', 'value': 'data_source'},
        'page_size': _pageSize,
      },
    );
    final results = json['results'];
    final list = <NotionDataSourceRef>[];
    if (results is List) {
      for (final entry in results) {
        if (entry is! Map) continue;
        final id = _string(entry['id']);
        if (id == null) continue;
        list.add(
          NotionDataSourceRef(
            id: id,
            databaseId: _string(entry['parent']?['database_id']),
            title: _titleOf(entry),
          ),
        );
      }
    }
    return list;
  }

  /// A database's data sources, from `GET /v1/databases/{id}`.
  Future<List<NotionDataSourceRef>> databaseDataSources(String databaseId) async {
    final json = await _request('GET', '/v1/databases/${_clean(databaseId)}');
    final refs = <NotionDataSourceRef>[];
    final sources = json['data_sources'];
    if (sources is List) {
      for (final entry in sources) {
        if (entry is! Map) continue;
        final id = _string(entry['id']);
        if (id == null) continue;
        refs.add(
          NotionDataSourceRef(
            id: id,
            databaseId: databaseId,
            title: _string(entry['name']) ?? '',
          ),
        );
      }
    }
    return refs;
  }

  /// One data source's schema.
  Future<NotionDatabaseSchema> dataSourceSchema(String dataSourceId) async {
    final json = await _request(
      'GET',
      '/v1/data_sources/${_clean(dataSourceId)}',
    );
    return NotionDatabaseSchema.fromJson(json);
  }

  /// One page of rows, newest-edited first unless [sorts] says otherwise.
  Future<NotionQueryPage> queryDataSource(
    String dataSourceId, {
    String? startCursor,
    Map<String, Object?>? filter,
    List<Map<String, Object?>>? sorts,
    int pageSize = _pageSize,
  }) async {
    final json = await _request(
      'POST',
      '/v1/data_sources/${_clean(dataSourceId)}/query',
      body: {
        'page_size': pageSize.clamp(1, _pageSize),
        if (startCursor != null) 'start_cursor': startCursor,
        if (filter != null) 'filter': filter,
        if (sorts != null && sorts.isNotEmpty) 'sorts': sorts,
      },
      isQuery: true,
    );
    final results = json['results'];
    final pages = <NotionPage>[];
    if (results is List) {
      for (final entry in results) {
        if (entry is Map) {
          pages.add(NotionPage.fromJson(entry.cast<String, Object?>()));
        }
      }
    }
    final requestStatus = json['request_status'];
    return NotionQueryPage(
      pages: pages,
      nextCursor: _string(json['next_cursor']),
      hasMore: json['has_more'] == true,
      incompleteReason: requestStatus is Map
          ? _string(requestStatus['incomplete_reason'])
          : null,
    );
  }

  Future<NotionPage> getPage(String pageId) async {
    final json = await _request('GET', '/v1/pages/${_clean(pageId)}');
    return NotionPage.fromJson(json);
  }

  /// Reads a page's top-level blocks, following pagination.
  ///
  /// [maxBlocks] bounds one article: a 4000-block page is a book, and reading
  /// it would exhaust the request budget for every other article.
  Future<NotionChildBlocks> blockChildren(
    String blockId, {
    int maxBlocks = 1000,
  }) async {
    final blocks = <NotionBlock>[];
    String? cursor;
    var complete = true;
    while (blocks.length < maxBlocks) {
      final json = await _request(
        'GET',
        '/v1/blocks/${_clean(blockId)}/children',
        query: {
          'page_size': '$_pageSize',
          if (cursor != null) 'start_cursor': cursor,
        },
      );
      final results = json['results'];
      if (results is List) {
        for (final entry in results) {
          if (entry is Map && blocks.length < maxBlocks) {
            blocks.add(NotionBlock.fromJson(entry.cast<String, Object?>()));
          }
        }
      }
      cursor = _string(json['next_cursor']);
      if (json['has_more'] != true || cursor == null) break;
      if (blocks.length >= maxBlocks) {
        complete = false;
        break;
      }
    }
    return NotionChildBlocks(blocks: blocks, complete: complete);
  }

  /// Creates a page in a data source.
  Future<NotionPage> createPage({
    required String dataSourceId,
    required Map<String, Object?> properties,
    List<Map<String, Object?>>? children,
  }) async {
    final json = await _request(
      'POST',
      '/v1/pages',
      body: {
        'parent': {'type': 'data_source_id', 'data_source_id': dataSourceId},
        'properties': properties,
        if (children != null && children.isNotEmpty) 'children': children,
      },
    );
    return NotionPage.fromJson(json);
  }

  /// Updates a page's properties (and nothing else).
  Future<NotionPage> updatePageProperties(
    String pageId,
    Map<String, Object?> properties,
  ) async {
    final json = await _request(
      'PATCH',
      '/v1/pages/${_clean(pageId)}',
      body: {'properties': properties},
    );
    return NotionPage.fromJson(json);
  }

  /// Replaces a page's body.
  ///
  /// Notion has no "replace children" call: the existing blocks are removed
  /// (moved to the trash, which keeps them recoverable for 30 days in the
  /// workspace) and the new ones appended in batches of [_pageSize]. Both steps
  /// are reported separately, because a failure between them leaves a page
  /// with a title and no body - the caller must be able to say so.
  Future<NotionBodyWrite> replacePageBody(
    String pageId,
    List<Map<String, Object?>> children,
  ) async {
    final existing = await blockChildrenIds(pageId);
    for (final id in existing) {
      await _request('DELETE', '/v1/blocks/${_clean(id)}');
    }
    for (var index = 0; index < children.length; index += _pageSize) {
      final end = (index + _pageSize).clamp(0, children.length);
      await _request(
        'PATCH',
        '/v1/blocks/${_clean(pageId)}/children',
        body: {'children': children.sublist(index, end)},
      );
    }
    return NotionBodyWrite(removed: existing.length, added: children.length);
  }

  /// Ids of a page's existing child blocks, for a body replacement.
  Future<List<String>> blockChildrenIds(String pageId) async {
    final ids = <String>[];
    String? cursor;
    while (ids.length < 500) {
      final json = await _request(
        'GET',
        '/v1/blocks/${_clean(pageId)}/children',
        query: {
          'page_size': '$_pageSize',
          if (cursor != null) 'start_cursor': cursor,
        },
      );
      final results = json['results'];
      if (results is List) {
        for (final entry in results) {
          if (entry is Map) {
            final id = _string(entry['id']);
            if (id != null) ids.add(id);
          }
        }
      }
      cursor = _string(json['next_cursor']);
      if (json['has_more'] != true || cursor == null) break;
    }
    return ids;
  }

  /// Moves a page to the workspace trash (`in_trash` on this version).
  Future<NotionPage> trashPage(String pageId) async {
    final json = await _request(
      'PATCH',
      '/v1/pages/${_clean(pageId)}',
      body: {'in_trash': true},
    );
    return NotionPage.fromJson(json);
  }

  void close() => _http.close();

  // --- transport ------------------------------------------------------------

  Future<Map<String, Object?>> _request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool isQuery = false,
  }) async {
    if (token.trim().isEmpty) {
      throw const NotionApiException(
        NotionErrorCode.unauthorized,
        'No Notion token configured.',
      );
    }
    if (_connectionChecker != null && !await _connectionChecker.isConnected) {
      throw const NotionApiException(
        NotionErrorCode.offline,
        'Device is offline.',
      );
    }
    final uri = Uri.parse('$apiBaseUrl$path').replace(queryParameters: query);
    Object? lastError;
    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      await _limiter.acquire(isQuery: isQuery);
      http.Response response;
      try {
        final request = http.Request(method, uri)
          ..headers.addAll({
            'Authorization': 'Bearer $token',
            'Notion-Version': notionVersion,
            if (body != null) 'Content-Type': 'application/json',
          });
        if (body != null) request.body = jsonEncode(body);
        response = await http.Response.fromStream(
          await _http.send(request),
        ).timeout(const Duration(seconds: 30));
      } on TimeoutException catch (error) {
        lastError = error;
        if (attempt == _maxRetries) {
          throw NotionApiException(
            NotionErrorCode.timeout,
            'Notion did not answer in time.',
            cause: error,
          );
        }
        await Future<void>.delayed(_backoff(attempt));
        continue;
      } on http.ClientException catch (error) {
        // A transport failure is retried: the request may not have been sent.
        lastError = error;
        if (attempt == _maxRetries) {
          throw NotionApiException(
            NotionErrorCode.network,
            'Could not reach Notion.',
            cause: error,
          );
        }
        await Future<void>.delayed(_backoff(attempt));
        continue;
      }
      final status = response.statusCode;
      if (status >= 200 && status < 300) {
        final decoded = _decode(response.body);
        if (decoded == null) {
          throw const NotionApiException(
            NotionErrorCode.server,
            'Notion answered with a body this app could not read.',
          );
        }
        return decoded;
      }
      final code = _errorCode(response.body);
      if (status == 429 || status == 529) {
        final retryAfter = _retryAfter(response.headers, attempt);
        _limiter.penalize(retryAfter);
        lastError = NotionApiException(
          NotionErrorCode.rateLimited,
          'Notion rate limit reached.',
          httpStatus: status,
          retryAfter: retryAfter,
        );
        if (attempt == _maxRetries) throw lastError as NotionApiException;
        await Future<void>.delayed(retryAfter);
        continue;
      }
      if (status >= 500) {
        lastError = NotionApiException(
          NotionErrorCode.server,
          'Notion failed the request.',
          httpStatus: status,
        );
        if (attempt == _maxRetries) throw lastError as NotionApiException;
        await Future<void>.delayed(_backoff(attempt));
        continue;
      }
      throw _classify(status, code);
    }
    throw NotionApiException(
      NotionErrorCode.network,
      'Notion request failed.',
      cause: lastError,
    );
  }

  static NotionApiException _classify(int status, String? code) {
    if (status == 401) {
      return const NotionApiException(
        NotionErrorCode.unauthorized,
        'Notion rejected the token.',
        httpStatus: 401,
      );
    }
    if (status == 404 || code == 'object_not_found') {
      return const NotionApiException(
        NotionErrorCode.notFound,
        'The page or database is not shared with this integration.',
        httpStatus: 404,
      );
    }
    if (status == 409) {
      return const NotionApiException(
        NotionErrorCode.conflict,
        'The page changed while it was being written.',
        httpStatus: 409,
      );
    }
    if (status == 400) {
      return NotionApiException(
        NotionErrorCode.invalidRequest,
        'Notion refused the request as invalid.',
        httpStatus: 400,
        cause: code,
      );
    }
    return NotionApiException(
      NotionErrorCode.server,
      'Notion failed the request.',
      httpStatus: status,
      cause: code,
    );
  }

  static Duration _retryAfter(Map<String, String> headers, int attempt) {
    final raw = headers['retry-after'] ?? headers['Retry-After'];
    final seconds = raw == null ? null : int.tryParse(raw.trim());
    if (seconds != null && seconds > 0) {
      // Cap at the documented maximum so one wedged response cannot park the
      // app for minutes; the retry then fails visibly.
      return Duration(seconds: seconds.clamp(1, 60));
    }
    return Duration(milliseconds: 500 * (attempt + 1));
  }

  static Duration _backoff(int attempt) =>
      Duration(milliseconds: 400 * (1 << attempt));

  static Map<String, Object?>? _decode(String body) {
    if (body.isEmpty) return const {};
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return decoded.cast<String, Object?>();
    } on FormatException {
      return null;
    }
    return null;
  }

  static String? _errorCode(String body) {
    final decoded = _decode(body);
    final code = decoded?['code'];
    return code is String ? code : null;
  }

  static String _clean(String id) => id.replaceAll('-', '').trim();

  static String? _string(Object? value) => value is String ? value : null;

  static String _titleOf(Map<Object?, Object?> entry) {
    final title = entry['title'];
    if (title is! List) return '';
    final buffer = StringBuffer();
    for (final part in title) {
      if (part is Map) {
        final plain = part['plain_text'];
        if (plain is String) buffer.write(plain);
        continue;
      }
      if (part is String) buffer.write(part);
    }
    return buffer.toString().trim();
  }
}

/// Who the token acts as.
class NotionIdentity {
  const NotionIdentity({required this.botId, required this.workspaceName});

  final String? botId;
  final String workspaceName;
}

/// A data source reference (what older Notion versions called "a database").
class NotionDataSourceRef {
  const NotionDataSourceRef({
    required this.id,
    required this.title,
    this.databaseId,
  });

  final String id;
  final String title;
  final String? databaseId;

  ArticleRemoteLink get remote => ArticleRemoteLink(
    source: ArticleSourceId.notion,
    id: id,
  );
}

/// One page of a data source query.
class NotionQueryPage {
  const NotionQueryPage({
    required this.pages,
    required this.hasMore,
    this.nextCursor,
    this.incompleteReason,
  });

  final List<NotionPage> pages;
  final bool hasMore;
  final String? nextCursor;

  /// `request_status.incomplete_reason`: the answer may omit rows. Shown to
  /// the author rather than presented as "that is everything".
  final String? incompleteReason;

  /// True only when the server promised there is nothing more and did not
  /// report an incomplete answer.
  bool get isComplete => !hasMore && incompleteReason == null;
}

class NotionBodyWrite {
  const NotionBodyWrite({required this.removed, required this.added});

  final int removed;
  final int added;
}

/// The parts of a Notion page this app reads.
class NotionPage {
  const NotionPage({
    required this.id,
    required this.properties,
    this.url,
    this.lastEditedTime,
    this.coverUrl,
    this.coverExpiresAt,
    this.inTrash = false,
  });

  final String id;

  /// Raw property values, keyed by property name. Mapping them to article
  /// fields is `NotionArticleMapper`'s job, not this parser's: the same page
  /// means different things under different schemas.
  final Map<String, Object?> properties;
  final String? url;
  final DateTime? lastEditedTime;
  final String? coverUrl;

  /// When [coverUrl] stops opening, for a Notion-hosted (signed) cover.
  final DateTime? coverExpiresAt;
  final bool inTrash;

  ArticleRef get ref => ArticleRef(
    source: ArticleSourceId.notion,
    id: ArticleRef.normalizeId(ArticleSourceId.notion, id),
  );

  /// The opaque revision used for conflict detection.
  String? get revision => lastEditedTime?.toUtc().toIso8601String();

  factory NotionPage.fromJson(Map<String, Object?> json) {
    final properties = json['properties'];
    final cover = json['cover'];
    return NotionPage(
      id: (json['id'] as String?)?.replaceAll('-', '') ?? '',
      properties: properties is Map
          ? properties.cast<String, Object?>()
          : const {},
      url: json['url'] as String?,
      lastEditedTime: DateTime.tryParse(
        json['last_edited_time'] as String? ?? '',
      ),
      coverUrl: cover is Map
          ? (cover['external']?['url'] as String?) ??
                (cover['file']?['url'] as String?)
          : null,
      coverExpiresAt: cover is Map && cover['file'] is Map
          ? DateTime.tryParse(
              (cover['file'] as Map)['expiry_time'] as String? ?? '',
            )
          : null,
      inTrash: json['in_trash'] == true || json['archived'] == true,
    );
  }
}

/// One child block.
class NotionBlock {
  const NotionBlock({
    required this.id,
    required this.type,
    this.data = const {},
    this.hasChildren = false,
  });

  final String id;
  final String type;

  /// The block's own payload (the value under [type]).
  final Map<String, Object?> data;
  final bool hasChildren;

  factory NotionBlock.fromJson(Map<String, Object?> json) {
    final type = json['type'] as String? ?? 'unsupported';
    final payload = json[type];
    return NotionBlock(
      id: json['id'] as String? ?? '',
      type: type,
      data: payload is Map ? payload.cast<String, Object?>() : const {},
      hasChildren: json['has_children'] == true,
    );
  }
}

class NotionChildBlocks {
  const NotionChildBlocks({required this.blocks, required this.complete});

  final List<NotionBlock> blocks;

  /// False when [NotionApiClient.blockChildren] stopped at its own bound.
  final bool complete;
}
