import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/notion/notion_api_client.dart';
import 'package:belog/features/blog/data/notion/notion_connection_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_connection_port.dart';
import 'package:belog/features/blog/domain/notion/notion_blocks.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// The Notion database as a content source.
///
/// It talks to the official REST API with the user's own integration token
/// (see [NotionConnectionManager]) and to nothing else: no no-wave request, no
/// session, no account. A missing or revoked token makes *this* source
/// unavailable ([ArticleSourceAvailability.needsAuthorization] /
/// [ArticleSourceAvailability.rejected]) and leaves the other two untouched.
///
/// Field mapping is always read from the connection: the app never hard-codes
/// a property name, and a schema that changed since the mapping was chosen is
/// re-resolved before a write so a rename cannot silently drop a field.
class NotionArticleSource implements ArticleSource {
  NotionArticleSource({
    required this.connections,
    required this.clientBuilder,
    this.mapper = const NotionArticleMapper(),
    this.converter = const NotionBlockConverter(),
    this.schemaCache,
  });

  final NotionConnectionManager connections;

  /// Builds a client for one operation. Injected so tests can hand in a client
  /// backed by a mock HTTP client.
  final NotionApiClient Function(String token) clientBuilder;

  final NotionArticleMapper mapper;
  final NotionBlockConverter converter;

  /// Optional last-known schema, used when a read needs a mapping but the
  /// schema fetch would double the request count. Null means "always read".
  final NotionDatabaseSchema? schemaCache;

  @override
  ArticleSourceId get id => ArticleSourceId.notion;

  @override
  ArticleSourceCapabilities get capabilities => ArticleSourceCapabilities.notion;

  @override
  Future<ArticleSourceStatus> status() async {
    final connection = connections.connection;
    if (connection == null || connection.token.isEmpty) {
      return const ArticleSourceStatus(
        source: ArticleSourceId.notion,
        availability: ArticleSourceAvailability.needsAuthorization,
        capabilities: ArticleSourceCapabilities.notion,
      );
    }
    final availability =
        connections.state == NotionConnectionState.rejected
        ? ArticleSourceAvailability.rejected
        : ArticleSourceAvailability.ready;
    return ArticleSourceStatus(
      source: ArticleSourceId.notion,
      availability: availability,
      capabilities: ArticleSourceCapabilities.notion,
      accountLabel: connection.workspaceName.isEmpty
          ? null
          : connection.workspaceName,
      detail: connection.dataSourceName,
    );
  }

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) async {
    final ready = _ready();
    if (ready != null) return left(ready);
    final connection = connections.connection!;
    final dataSourceId = connection.dataSourceId;
    if (dataSourceId == null || dataSourceId.isEmpty) {
      return left(
        const Failure(
          '尚未选择 Notion 数据库',
          kind: FailureKind.validation,
          code: 'notion.no_database',
        ),
      );
    }
    final client = clientBuilder(connection.token);
    try {
      final schema = await _schema(client, connection, dataSourceId);
      final mapping = _mappingFor(connection, schema);
      final result = await client.queryDataSource(
        dataSourceId,
        startCursor: query.cursor,
        pageSize: query.limit.clamp(1, 100),
        sorts: const [
          {
            'timestamp': 'last_edited_time',
            'direction': 'descending',
          },
        ],
      );
      final articles = <Article>[];
      for (final page in result.pages) {
        if (page.inTrash) continue;
        final article = mapper.toArticle(
          page: page,
          schema: schema,
          mapping: mapping,
          // The body is not fetched for a list: Notion charges one request per
          // page-level block set, and a 20-row list would spend the minute's
          // budget before a single article opened.
          body: '',
          databaseName: connection.dataSourceName,
        );
        articles.add(article);
      }
      final filtered = _filter(articles, query);
      return right(
        ArticlePage(
          items: filtered,
          nextCursor: result.hasMore ? result.nextCursor : null,
          isComplete: result.isComplete,
        ),
      );
    } on NotionApiException catch (error) {
      _note(error);
      return left(NotionConnectionManager.notionFailure(error));
    } finally {
      client.close();
    }
  }

  List<Article> _filter(List<Article> articles, ArticleQuery query) {
    final needle = query.search.trim().toLowerCase();
    return [
      for (final article in articles)
        if ((query.includeDrafts || !article.isDraft) &&
            (query.tag == null || article.tags.contains(query.tag)) &&
            (needle.isEmpty ||
                article.title.toLowerCase().contains(needle) ||
                article.summary.toLowerCase().contains(needle) ||
                article.tags.any((tag) => tag.toLowerCase().contains(needle))))
          article,
    ];
  }

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) async {
    final ready = _ready();
    if (ready != null) return left(ready);
    final connection = connections.connection!;
    final client = clientBuilder(connection.token);
    try {
      final page = await client.getPage(ref.id);
      final schema = await _schema(client, connection, _dataSourceOf(connection, page));
      final mapping = _mappingFor(connection, schema);
      final body = await _readBody(client, ref.id);
      return right(
        mapper.toArticle(
          page: page,
          schema: schema,
          mapping: mapping,
          body: body.markdown,
          bodyLoss: body.loss,
          databaseName: connection.dataSourceName,
        ),
      );
    } on NotionApiException catch (error) {
      _note(error);
      return left(NotionConnectionManager.notionFailure(error));
    } finally {
      client.close();
    }
  }

  /// Reads the page's child blocks and turns them into Markdown.
  ///
  /// Children of layout wrappers (columns, toggles, callouts, synced blocks)
  /// are fetched and spliced in as siblings: Markdown has no such containers,
  /// and dropping their content would lose real paragraphs. Each extra level
  /// costs a request, so nesting stops at [NotionBlockConverter.maxDepth].
  Future<NotionMarkdown> _readBody(NotionApiClient client, String pageId) async {
    final collected = <NotionBlock>[];
    var complete = true;
    Future<void> read(String blockId, int depth) async {
      final children = await client.blockChildren(blockId);
      for (final block in children.blocks) {
        // A container (column, toggle, callout, synced block) contributes its
        // children, not itself: Markdown has nowhere to put the wrapper, and
        // dropping the children would lose real paragraphs.
        if (_isContainer(block)) {
          if (block.hasChildren && depth < NotionBlockConverter.maxDepth) {
            await read(block.id, depth + 1);
          }
          continue;
        }
        collected.add(block);
        if (block.type == 'table' && block.hasChildren) {
          // A table's rows are its own children; read them so the converter
          // can flatten the cells into lines instead of losing the table.
          final rows = await client.blockChildren(block.id);
          collected.addAll(rows.blocks);
          if (!rows.complete) complete = false;
        }
      }
      if (!children.complete) complete = false;
    }

    await read(pageId, 0);
    return converter.toMarkdown(
      NotionChildBlocks(blocks: collected, complete: complete),
    );
  }

  static const _containerTypes = {
    'column_list',
    'column',
    'toggle',
    'callout',
    'synced_block',
  };

  static bool _isContainer(NotionBlock block) =>
      _containerTypes.contains(block.type);

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) async {
    final ready = _ready();
    if (ready != null) return left(ready);
    final connection = connections.connection!;
    final dataSourceId = connection.dataSourceId;
    if (dataSourceId == null || dataSourceId.isEmpty) {
      return left(
        const Failure(
          '尚未选择 Notion 数据库',
          kind: FailureKind.validation,
          code: 'notion.no_database',
        ),
      );
    }
    final client = clientBuilder(connection.token);
    try {
      final schema = await _schema(client, connection, dataSourceId);
      final mapping = _mappingFor(connection, schema);
      final properties = mapper.toProperties(
        draft: draft,
        schema: schema,
        mapping: mapping,
      );
      if (properties.properties.isEmpty) {
        return left(
          Failure(
            'Notion 字段映射不完整',
            kind: FailureKind.validation,
            code: 'notion.mapping_incomplete',
            cause: properties.unsupported,
          ),
        );
      }
      final body = converter.toBlocks(draft.body);
      if (body.refused) {
        // A body with a table or raw HTML would lose structure on the way in.
        // Refusing is the documented contract: the author is told, and nothing
        // is written that they would have to re-do by hand.
        return left(
          Failure(
            '这篇正文包含 Notion 无法无损保存的结构',
            kind: FailureKind.validation,
            code: 'notion.conversion_refused',
            cause: body.refusalNotes,
          ),
        );
      }
      final page = await client.createPage(
        dataSourceId: dataSourceId,
        properties: properties.properties,
        children: body.blocks,
      );
      final loss = ContentLoss(
        notes: [
          ...properties.unsupported,
          ...body.refusalNotes,
        ],
      );
      final article = mapper.toArticle(
        page: page,
        schema: schema,
        mapping: mapping,
        body: draft.body,
        bodyLoss: loss,
        databaseName: connection.dataSourceName,
      );
      return right(article);
    } on NotionApiException catch (error) {
      _note(error);
      return left(NotionConnectionManager.notionFailure(error));
    } finally {
      client.close();
    }
  }

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) async {
    final ready = _ready();
    if (ready != null) return left(ready);
    final connection = connections.connection!;
    final client = clientBuilder(connection.token);
    try {
      // A stale revision is a conflict, not an overwrite. Notion has no
      // conditional write, so the check happens here against the page's own
      // last_edited_time, and a mismatch is reported before anything changes.
      final current = await client.getPage(update.ref.id);
      if (update.expectedRevision != null &&
          current.revision != update.expectedRevision) {
        return left(sourceConflict(ArticleSourceId.notion));
      }
      final schema = await _schema(
        client,
        connection,
        _dataSourceOf(connection, current),
      );
      final mapping = _mappingFor(connection, schema);
      final properties = mapper.toProperties(
        draft: update.draft,
        schema: schema,
        mapping: mapping,
      );
      if (properties.properties.isEmpty) {
        return left(
          Failure(
            'Notion 字段映射不完整',
            kind: FailureKind.validation,
            code: 'notion.mapping_incomplete',
            cause: properties.unsupported,
          ),
        );
      }
      final body = converter.toBlocks(update.draft.body);
      if (body.refused) {
        return left(
          Failure(
            '这篇正文包含 Notion 无法无损保存的结构',
            kind: FailureKind.validation,
            code: 'notion.conversion_refused',
            cause: body.refusalNotes,
          ),
        );
      }
      var page = await client.updatePageProperties(
        update.ref.id,
        properties.properties,
      );
      if (body.blocks.isNotEmpty) {
        await client.replacePageBody(update.ref.id, body.blocks);
        page = await client.getPage(update.ref.id);
      }
      return right(
        mapper.toArticle(
          page: page,
          schema: schema,
          mapping: mapping,
          body: update.draft.body,
          bodyLoss: ContentLoss(notes: properties.unsupported),
          databaseName: connection.dataSourceName,
        ),
      );
    } on NotionApiException catch (error) {
      _note(error);
      return left(NotionConnectionManager.notionFailure(error));
    } finally {
      client.close();
    }
  }

  /// Moves the page to the workspace trash. It stays recoverable in Notion for
  /// 30 days, which is why this is not called a permanent delete anywhere in
  /// the UI.
  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) async {
    final ready = _ready();
    if (ready != null) return left(ready);
    final client = clientBuilder(connections.token);
    try {
      await client.trashPage(ref.id);
      return right(true);
    } on NotionApiException catch (error) {
      _note(error);
      return left(NotionConnectionManager.notionFailure(error));
    } finally {
      client.close();
    }
  }

  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) => get(ref);

  /// Reads the schema for the data source this connection writes into, or for
  /// the one the page itself belongs to (so a page from another database can
  /// still be opened).
  Future<NotionDatabaseSchema> _schema(
    NotionApiClient client,
    NotionConnection connection,
    String dataSourceId,
  ) async {
    final cached = schemaCache;
    if (cached != null && cached.dataSourceId == dataSourceId) return cached;
    return client.dataSourceSchema(dataSourceId);
  }

  String _dataSourceOf(NotionConnection connection, NotionPage page) {
    final configured = connection.dataSourceId;
    if (configured != null && configured.isNotEmpty) return configured;
    // No configured data source: the page's own schema is still readable, and
    // reading it is what lets the app open a page from another database.
    return page.id;
  }

  /// The mapping in effect, re-resolved against [schema] so a renamed or
  /// retyped property cannot be written to the wrong field.
  NotionFieldMapping _mappingFor(
    NotionConnection connection,
    NotionDatabaseSchema schema,
  ) {
    final mapping = connection.mapping;
    if (mapping == null || !mapping.isUsable) {
      return NotionFieldMapping.suggest(schema);
    }
    return mapping.remap(schema);
  }

  /// A failure when the source cannot be used, or null when it can.
  Failure? _ready() {
    final connection = connections.connection;
    if (connection == null || connection.token.isEmpty) {
      return const Failure(
        '尚未连接 Notion',
        kind: FailureKind.auth,
        code: 'notion.unauthorized',
      );
    }
    return null;
  }

  void _note(NotionApiException error) {
    if (error.code == NotionErrorCode.unauthorized) {
      // Record the rejection so the UI can offer "reconnect" without treating
      // the whole app as signed out.
      connections.markRejected(error);
    }
  }
}
