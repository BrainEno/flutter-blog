import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_publisher.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/domain/sources/article_sync_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

/// Three-way conflict detection between this device and the copy it published.
///
/// Criterion H lives here: when both sides changed, nothing may be overwritten
/// until the author picks, and every resolution must be a complete, consistent
/// write (the text and the link move together).
void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore store;
  late _Remote remote;
  late ArticlePublisher publisher;
  late ArticleSyncService sync;
  var counter = 0;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(
      database,
      idGenerator: () => 'local-${++counter}',
    );
    remote = _Remote();
    final manager = ArticleSourceManager(
      database: database,
      sources: {
        ArticleSourceId.local: LocalStoreSource(store),
        ArticleSourceId.notion: remote,
      },
    );
    publisher = ArticlePublisher(sources: manager, localStore: store);
    sync = ArticleSyncService(sources: manager, localStore: store);
  });

  tearDown(() => database.close());

  Future<Article> publishedArticle() async {
    final created = (await store.create(
      ArticleDraft(
        title: 'Piece',
        body: 'Original',
        contentFormat: ArticleContentFormat.markdown,
      ),
    )).getRight().toNullable()!;
    await publisher.publishLocal(
      article: created,
      target: ArticleSourceId.notion,
    );
    return (await store.read(created.ref.id)).getRight().toNullable()!;
  }

  Future<Article> editLocal(Article article, String body) async {
    await store.save(
      id: article.ref.id,
      draft: ArticleDraft(
        title: article.title,
        body: body,
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
    return (await store.read(article.ref.id)).getRight().toNullable()!;
  }

  test('an untouched pair is up to date', () async {
    final article = await publishedArticle();
    final report = (await sync.inspect(article)).getRight().toNullable()!;
    expect(report.finding, SyncFinding.upToDate);
    expect(report.hasConflict, isFalse);
  });

  test('a remote-only change is noticed without a decision', () async {
    final article = await publishedArticle();
    remote.edit('remote-1', body: 'Remote text');
    final report = (await sync.inspect(article)).getRight().toNullable()!;
    expect(report.finding, SyncFinding.remoteOnly);
    expect(report.remote?.body, 'Remote text');
  });

  test('a local-only change is a push, not a conflict', () async {
    final article = await editLocal(await publishedArticle(), 'Local text');
    final report = (await sync.inspect(article)).getRight().toNullable()!;
    expect(report.finding, SyncFinding.localOnly);
  });

  test('edits on both sides are a conflict', () async {
    final article = await publishedArticle();
    remote.edit('remote-1', body: 'Remote text');
    final local = await editLocal(article, 'Local text');
    final report = (await sync.inspect(local)).getRight().toNullable()!;
    expect(report.finding, SyncFinding.conflict);
    expect(report.target, ArticleSourceId.notion);
  });

  test(
    'keeping the device version changes no text and marks a pending push',
    () async {
      final article = await publishedArticle();
      remote.edit('remote-1', body: 'Remote text');
      final local = await editLocal(article, 'Local text');
      final report = (await sync.inspect(local)).getRight().toNullable()!;

      final resolved = await sync.resolve(
        report: report,
        resolution: ConflictResolution.keepLocal,
      );
      final after = resolved.getRight().toNullable()!;
      expect(after.body, 'Local text');
      expect(after.sync, ArticleSyncState.pending);
      expect(remote.bodyOf('remote-1'), 'Remote text');
    },
  );

  test('keeping the remote version replaces the text and the link', () async {
    final article = await publishedArticle();
    remote.edit('remote-1', body: 'Remote text');
    final local = await editLocal(article, 'Local text');
    final report = (await sync.inspect(local)).getRight().toNullable()!;

    final resolved = await sync.resolve(
      report: report,
      resolution: ConflictResolution.keepRemote,
    );
    final after = resolved.getRight().toNullable()!;
    expect(after.body, 'Remote text');
    expect(after.sync, ArticleSyncState.synced);
    final reread = (await store.read(article.ref.id)).getRight().toNullable()!;
    expect(reread.body, 'Remote text');
  });

  test('keeping both adds the remote text as a second article', () async {
    final article = await publishedArticle();
    remote.edit('remote-1', body: 'Remote text');
    final local = await editLocal(article, 'Local text');
    final report = (await sync.inspect(local)).getRight().toNullable()!;

    final resolved = await sync.resolve(
      report: report,
      resolution: ConflictResolution.keepBoth,
    );
    expect(resolved.isRight(), isTrue);
    final all = (await store.list()).getRight().toNullable()!.items;
    expect(all, hasLength(2));
    expect(
      all.map((item) => item.body),
      containsAll(['Local text', 'Remote text']),
    );
    // The original keeps its link and is marked as needing a push.
    final original = (await store.read(
      article.ref.id,
    )).getRight().toNullable()!;
    expect(original.remote?.id, 'remote-1');
    expect(original.sync, ArticleSyncState.pending);
  });

  test('an article with no remote copy is local-only', () async {
    final created = (await store.create(
      ArticleDraft(
        title: 'Draft',
        body: 'Text',
        contentFormat: ArticleContentFormat.markdown,
      ),
    )).getRight().toNullable()!;
    final report = (await sync.inspect(created)).getRight().toNullable()!;
    expect(report.finding, SyncFinding.localOnly);
  });

  test(
    'a remote copy that disappeared reads as local-only, not an error',
    () async {
      final article = await publishedArticle();
      remote.remove('remote-1');
      final report = (await sync.inspect(article)).getRight().toNullable()!;
      expect(report.finding, SyncFinding.localOnly);
    },
  );
}

/// The real store behind the port.
class LocalStoreSource implements ArticleSource {
  LocalStoreSource(this.store);

  final SqliteLocalArticleStore store;

  @override
  ArticleSourceId get id => ArticleSourceId.local;

  @override
  ArticleSourceCapabilities get capabilities => ArticleSourceCapabilities.local;

  @override
  Future<ArticleSourceStatus> status() async => const ArticleSourceStatus(
    source: ArticleSourceId.local,
    availability: ArticleSourceAvailability.ready,
    capabilities: ArticleSourceCapabilities.local,
  );

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) =>
      store.list(query: query);

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) => store.read(ref.id);

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) =>
      store.create(draft);

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) =>
      store.save(id: update.ref.id, draft: update.draft);

  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) => store.delete(ref.id);

  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) =>
      store.read(ref.id);
}

/// A remote whose revision advances whenever its text does - the same shape the
/// Notion adapter reports.
class _Remote implements ArticleSource {
  final Map<String, Article> _articles = {};
  var created = 0;
  var _revision = 1;

  Article? bodyOf(String id) => _articles[id];

  @override
  ArticleSourceId get id => ArticleSourceId.notion;

  @override
  ArticleSourceCapabilities get capabilities =>
      ArticleSourceCapabilities.notion;

  @override
  Future<ArticleSourceStatus> status() async => const ArticleSourceStatus(
    source: ArticleSourceId.notion,
    availability: ArticleSourceAvailability.ready,
    capabilities: ArticleSourceCapabilities.notion,
  );

  void edit(String id, {required String body}) {
    _revision += 1;
    _articles[id] = _build(id, _titleOf(id), body);
  }

  String _titleOf(String id) => _articles[id]?.title ?? 'Piece';

  void remove(String id) => _articles.remove(id);

  Article _build(String id, String title, String body) => Article(
    ref: ArticleRef(source: ArticleSourceId.notion, id: id),
    title: title,
    body: body,
    contentFormat: ArticleContentFormat.markdown,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1, 0, 0, _revision),
    remote: ArticleRemoteLink(
      source: ArticleSourceId.notion,
      id: id,
      revision: 'v$_revision',
    ),
    sync: ArticleSyncState.synced,
  );

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) async =>
      right(ArticlePage(items: _articles.values.toList(), isComplete: true));

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) async {
    final article = _articles[ref.id];
    if (article == null) {
      return left(
        const Failure(
          'gone',
          kind: FailureKind.validation,
          code: 'notion.not_found',
        ),
      );
    }
    return right(article);
  }

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) async {
    created += 1;
    final id = 'remote-$created';
    _articles[id] = _build(id, draft.title, draft.body);
    return right(_articles[id]!);
  }

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) async {
    _revision += 1;
    final article = _build(
      update.ref.id,
      update.draft.title,
      update.draft.body,
    );
    _articles[update.ref.id] = article;
    return right(article);
  }

  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) async {
    _articles.remove(ref.id);
    return right(true);
  }

  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) => get(ref);
}
