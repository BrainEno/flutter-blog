import 'dart:convert';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/domain/sources/local_article_store.dart';
import 'package:drift/drift.dart';
import 'package:fpdart/fpdart.dart';
import 'package:uuid/uuid.dart';

/// Every article this device holds, and where each was published.
///
/// This is the persistence half of the local content source, kept apart from
/// the port so the publishing/copy code can read and write the device's rows
/// without going through a source adapter (it may be operating *on* that
/// adapter's output). It never touches the network, never reads a token and
/// never scopes rows to an account: an article written here is the device's,
/// and stays readable when no one is signed in.
class SqliteLocalArticleStore implements LocalArticleStore {
  SqliteLocalArticleStore(this.database, {String Function()? idGenerator})
    : _newId = idGenerator ?? (() => const Uuid().v4());

  final AppDatabase database;

  /// Injectable so a test can assert an exact id. Defaults to a v4 UUID, which
  /// is what makes two devices' local ids non-colliding when a backup moves
  /// between them.
  final String Function() _newId;

  Future<void> _writeTail = Future<void>.value();

  /// Serializes writes so an autosave cannot overtake the create that has to
  /// happen before it, and a delete cannot be followed by a late autosave that
  /// resurrects the article.
  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _writeTail.then((_) => operation());
    _writeTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  /// Creates a new local article, writing [draft] with a fresh id.
  Future<Either<Failure, Article>> create(ArticleDraft draft) =>
      _serialize(() async {
        try {
          final id = _newId();
          final now = DateTime.now().toUtc();
          await database.upsertLocalArticle(
            id: id,
            title: draft.title,
            body: draft.body,
            summary: draft.summary,
            tagsJson: jsonEncode(draft.tags),
            folder: draft.folder,
            isDraft: draft.isDraft,
            contentFormat: draft.contentFormat.wireName,
            contentLossJson: jsonEncode(draft.contentLoss.toJson()),
            createdAt: now.microsecondsSinceEpoch,
            updatedAt: now.microsecondsSinceEpoch,
          );
          final row = await database.readLocalArticle(id);
          if (row == null) {
            return left<Failure, Article>(Failure.storage());
          }
          return right<Failure, Article>(_toArticle(row));
        } on Object catch (error) {
          return left<Failure, Article>(Failure.storage(cause: error));
        }
      });

  /// Alias for [create] used by the editor, whose wording is "save" whether the
  /// article is new or not.
  Future<Either<Failure, Article>> insert({required ArticleDraft draft}) =>
      create(draft);

  /// Saves an existing local article. A missing row is a storage failure, not a
  /// silent create: an autosave must never resurrect a deleted article.
  Future<Either<Failure, Article>> save({
    required String id,
    required ArticleDraft draft,
    DateTime? updatedAt,
  }) => _serialize(() async {
    // Default to "now": every caller that means "the author just edited this"
    // omits it, and only a caller replaying a dated change (a conflict
    // resolution taking the remote text) passes the original timestamp.
    final stamp = updatedAt ?? DateTime.now().toUtc();
    try {
      final existing = await database.readLocalArticle(id);
      if (existing == null) {
        return left<Failure, Article>(
          Failure(
            '文章已不存在',
            kind: FailureKind.storage,
            code: 'storage.local_missing',
          ),
        );
      }
      await database.upsertLocalArticle(
        id: id,
        title: draft.title,
        body: draft.body,
        summary: draft.summary,
        tagsJson: jsonEncode(draft.tags),
        folder: draft.folder,
        isDraft: draft.isDraft,
        contentFormat: draft.contentFormat.wireName,
        contentLossJson: jsonEncode(draft.contentLoss.toJson()),
        sourceArticle: existing.readNullable<String>('source_article'),
        createdAt: existing.read<int>('created_at'),
        updatedAt: stamp.microsecondsSinceEpoch,
        publishedAt: existing.readNullable<int>('published_at'),
      );
      final row = await database.readLocalArticle(id);
      if (row == null) return left<Failure, Article>(Failure.storage());
      return right<Failure, Article>(_toArticle(row));
    } on Object catch (error) {
      return left<Failure, Article>(Failure.storage(cause: error));
    }
  });

  Future<Either<Failure, Article>> read(String id) async {
    try {
      final row = await database.readLocalArticle(id);
      if (row == null) {
        return left<Failure, Article>(
          Failure(
            '文章不存在',
            kind: FailureKind.validation,
            code: 'source.not_found',
          ),
        );
      }
      return right<Failure, Article>(_toArticle(row));
    } on Object catch (error) {
      return left<Failure, Article>(Failure.storage(cause: error));
    }
  }

  /// One page of the device's articles. [limit] is the caller's page size; the
  /// store applies it in SQL so a large library is never fully materialised.
  @override
  Future<Either<Failure, ArticlePage>> list({
    ArticleQuery query = const ArticleQuery(),
    int maxLimit = 200,
  }) async {
    try {
      final rows = await database.readLocalArticles(
        search: query.search,
        folder: query.folder,
        // Drafts are filtered below, after a row's tags are known; SQL
        // narrows by search/folder and caps the page.
        draftOnly: false,
        limit: query.limit.clamp(1, maxLimit),
      );
      final articles = <Article>[];
      for (final row in rows) {
        final article = await _withLinks(_toArticle(row));
        if (!query.includeDrafts && article.isDraft) continue;
        if (query.tag != null && !article.tags.contains(query.tag)) continue;
        articles.add(article);
      }
      // isComplete is false when the page filled up: there may be more rows the
      // caller has not asked for yet. It is also false when a draft or tag
      // filter removed rows here rather than in SQL - the page then held fewer
      // items than it selected, and claiming "that is everything" would be a
      // lie the paging caller acts on.
      final narrowedHere = !query.includeDrafts || query.tag != null;
      return right<Failure, ArticlePage>(
        ArticlePage(
          items: articles,
          isComplete: rows.length < query.limit && !narrowedHere,
        ),
      );
    } on Object catch (error) {
      return left<Failure, ArticlePage>(Failure.storage(cause: error));
    }
  }

  Future<Either<Failure, List<String>>> folders() async {
    try {
      return right<Failure, List<String>>(await database.readLocalFolders());
    } on Object catch (error) {
      return left<Failure, List<String>>(Failure.storage(cause: error));
    }
  }

  Future<Either<Failure, bool>> delete(String id) => _serialize(() async {
    try {
      await database.deleteLocalArticle(id);
      return right<Failure, bool>(true);
    } on Object catch (error) {
      return left<Failure, bool>(Failure.storage(cause: error));
    }
  });

  /// Writes an article that came from somewhere else (a Notion import, a
  /// no-wave copy or a restored backup) under a new local id, and returns the
  /// stored row. [remote] is recorded as the publication link so a later
  /// publish updates that remote article instead of creating a second one.
  Future<Either<Failure, Article>> insertImported({
    required String title,
    required String body,
    String summary = '',
    List<String> tags = const [],
    String folder = '',
    bool isDraft = true,
    ArticleContentFormat contentFormat = ArticleContentFormat.markdown,
    ContentLoss contentLoss = ContentLoss.none,
    ArticleRemoteLink? remote,
    ArticleSyncState sync = ArticleSyncState.synced,
  }) => _serialize(() async {
    try {
      final id = _newId();
      final now = DateTime.now().toUtc();
      await database.upsertLocalArticle(
        id: id,
        title: title,
        body: body,
        summary: summary,
        tagsJson: jsonEncode(tags),
        folder: folder,
        isDraft: isDraft,
        contentFormat: contentFormat.wireName,
        contentLossJson: jsonEncode(contentLoss.toJson()),
        sourceArticle: remote == null ? null : remote.ref.key,
        createdAt: now.microsecondsSinceEpoch,
        updatedAt: now.microsecondsSinceEpoch,
        publishedAt: remote == null ? null : now.microsecondsSinceEpoch,
      );
      if (remote != null) {
        await database.upsertLocalArticleLink(
          localId: id,
          targetSource: remote.source.wireName,
          remoteId: remote.ref.id,
          remoteUrl: remote.url,
          remoteRevision: remote.revision,
          syncState: sync.wireName,
          contentLossJson: jsonEncode(contentLoss.toJson()),
          lastPublishedAt: now.microsecondsSinceEpoch,
        );
      }
      final row = await database.readLocalArticle(id);
      if (row == null) return left<Failure, Article>(Failure.storage());
      return right<Failure, Article>(await _withLinks(_toArticle(row)));
    } on Object catch (error) {
      return left<Failure, Article>(Failure.storage(cause: error));
    }
  });

  /// Records where [localId] was published and when.
  Future<Either<Failure, Unit>> recordPublication({
    required String localId,
    required ArticleRemoteLink remote,
    required ArticleSyncState sync,
    ContentLoss contentLoss = ContentLoss.none,
    required DateTime publishedAt,
  }) => _serialize(() async {
    try {
      await database.upsertLocalArticleLink(
        localId: localId,
        targetSource: remote.source.wireName,
        remoteId: remote.ref.id,
        remoteUrl: remote.url,
        remoteRevision: remote.revision,
        syncState: sync.wireName,
        contentLossJson: jsonEncode(contentLoss.toJson()),
        lastPublishedAt: publishedAt.microsecondsSinceEpoch,
      );
      final row = await database.readLocalArticle(localId);
      if (row != null) {
        await database.upsertLocalArticle(
          id: localId,
          title: row.read<String>('title'),
          body: row.read<String>('body'),
          summary: row.read<String>('summary'),
          tagsJson: row.read<String>('tags'),
          folder: row.read<String>('folder'),
          isDraft: row.read<int>('is_draft') == 1,
          contentFormat: row.read<String>('content_format'),
          contentLossJson: row.read<String>('content_loss'),
          sourceArticle: remote.ref.key,
          createdAt: row.read<int>('created_at'),
          updatedAt: row.read<int>('updated_at'),
          publishedAt: publishedAt.microsecondsSinceEpoch,
        );
      }
      return right<Failure, Unit>(unit);
    } on Object catch (error) {
      return left<Failure, Unit>(Failure.storage(cause: error));
    }
  });

  /// The publication of [localId] in [target], or null.
  Future<ArticleRemoteLink?> publication(
    String localId,
    ArticleSourceId target,
  ) async {
    final row = await database.readLocalArticleLink(localId, target.wireName);
    if (row == null) return null;
    return ArticleRemoteLink(
      source: target,
      id: row.read<String>('remote_id'),
      url: row.readNullable<String>('remote_url'),
      revision: row.readNullable<String>('remote_revision'),
    );
  }

  /// When [localId] was last published to [target], as epoch microseconds, or
  /// 0 when it never was. Used by the sync check to tell "edited after the last
  /// publish" from "unchanged since".
  Future<int> lastPublishedMicros(
    String localId,
    ArticleSourceId target,
  ) async {
    final row = await database.readLocalArticleLink(localId, target.wireName);
    return row?.read<int>('last_published_at') ?? 0;
  }

  /// The device's article that [remoteId] in [target] was published from.
  Future<Article?> findByRemote(ArticleSourceId target, String remoteId) async {
    final row = await database.findLocalArticleByRemote(
      target.wireName,
      ArticleRef.normalizeId(target, remoteId),
    );
    if (row == null) return null;
    return _withLinks(_toArticle(row));
  }

  Future<int> count() => database.countLocalArticles();

  Article _toArticle(QueryRow row) {
    final rawLoss = row.read<String>('content_loss');
    return Article(
      ref: ArticleRef(
        source: ArticleSourceId.local,
        id: row.read<String>('id'),
      ),
      title: row.read<String>('title'),
      body: row.read<String>('body'),
      summary: row.read<String>('summary'),
      tags: _decodeList(row.read<String>('tags')),
      folder: row.read<String>('folder'),
      isDraft: row.read<int>('is_draft') == 1,
      createdAt: DateTime.fromMicrosecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(
        row.read<int>('updated_at'),
        isUtc: true,
      ),
      contentFormat: ArticleContentFormat.tryParse(
        row.read<String>('content_format'),
      ),
      contentLoss: _decodeLoss(rawLoss),
      sync: ArticleSyncState.localOnly,
    );
  }

  /// Adds the publication links to [article]: its remote identity and the sync
  /// state the last publish recorded.
  Future<Article> _withLinks(Article article) async {
    final rows = await database.readLocalArticleLinks(article.ref.id);
    if (rows.isEmpty) return article;
    // The most recently published target is the article's "remote": that is
    // the copy an edit has to be pushed to first.
    rows.sort(
      (a, b) => b
          .read<int>('last_published_at')
          .compareTo(a.read<int>('last_published_at')),
    );
    final newest = rows.first;
    final target = ArticleSourceId.tryParse(
      newest.read<String>('target_source'),
    );
    if (target == null) return article;
    final sync = ArticleSyncState.tryParse(
      newest.readNullable<String>('sync_state'),
    );
    if (sync == null) return article;
    final links = {
      for (final row in rows)
        'published:${row.read<String>('target_source')}': row.read<String>(
          'remote_id',
        ),
    };
    return Article(
      ref: article.ref,
      title: article.title,
      body: article.body,
      summary: article.summary,
      tags: article.tags,
      folder: article.folder,
      isDraft: article.isDraft,
      createdAt: article.createdAt,
      updatedAt: article.updatedAt,
      coverUrl: article.coverUrl,
      authorName: article.authorName,
      contentFormat: article.contentFormat,
      contentLoss: article.contentLoss,
      remote: ArticleRemoteLink(
        source: target,
        id: newest.read<String>('remote_id'),
        url: newest.readNullable<String>('remote_url'),
        revision: newest.readNullable<String>('remote_revision'),
      ),
      sync: sync == ArticleSyncState.localOnly ? ArticleSyncState.synced : sync,
      sourceMetadata: {...article.sourceMetadata, ...links},
    );
  }

  static List<String> _decodeList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is String) item,
        ];
      }
    } on FormatException {
      // A hand-edited row falls back to "no tags" instead of failing the read.
    }
    return const [];
  }

  static ContentLoss _decodeLoss(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ContentLoss.fromJson(decoded.cast<String, Object?>());
      }
    } on FormatException {
      // ignore: an unreadable loss is reported as none, never as a crash.
    }
    return ContentLoss.none;
  }
}
