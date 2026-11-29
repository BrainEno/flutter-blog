import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_publisher.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

/// Cross-source publishing: what a repeat publish does (updates, not
/// duplicates - criterion G), what a failure does (nothing to the device -
/// criterion F), and what a remote edit does (asks first - criterion H).
void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore store;
  late _Remote remote;
  late ArticlePublisher publisher;
  var counter = 0;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(
      database,
      idGenerator: () => 'local-${++counter}',
    );
    remote = _Remote();
    publisher = ArticlePublisher(
      sources: ArticleSourceManager(
        database: database,
        sources: {
          ArticleSourceId.local: LocalSourceFor(store),
          ArticleSourceId.notion: remote,
        },
      ),
      localStore: store,
    );
  });

  tearDown(() => database.close());

  Future<Article> localArticle({String body = 'Text'}) async {
    final created = await store.create(
      ArticleDraft(
        title: 'Article',
        body: body,
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
    return created.getRight().toNullable()!;
  }

  test('the first publish creates and records the link', () async {
    final article = await localArticle();
    final result = await publisher.publishLocal(
      article: article,
      target: ArticleSourceId.notion,
    );
    final published = result.getRight().toNullable()!;
    expect(published.updatedExisting, isFalse);
    expect(published.remote.id, 'remote-1');
    final link = await store.publication(
      article.ref.id,
      ArticleSourceId.notion,
    );
    expect(link?.id, 'remote-1');
  });

  test(
    'a second publish updates the same article instead of duplicating',
    () async {
      final article = await localArticle();
      await publisher.publishLocal(
        article: article,
        target: ArticleSourceId.notion,
      );
      final second = await publisher.publishLocal(
        article: (await store.read(article.ref.id)).getRight().toNullable()!,
        target: ArticleSourceId.notion,
      );
      expect(second.getRight().toNullable()?.updatedExisting, isTrue);
      expect(remote.created, 1);
      expect(remote.updated, 1);
    },
  );

  test('a copy creates a second remote article and records no link', () async {
    final article = await localArticle();
    await publisher.publishLocal(
      article: article,
      target: ArticleSourceId.notion,
      mode: PublishMode.copy,
    );
    await publisher.publishLocal(
      article: article,
      target: ArticleSourceId.notion,
      mode: PublishMode.copy,
    );
    expect(remote.created, 2);
    expect(
      await store.publication(article.ref.id, ArticleSourceId.notion),
      isNull,
    );
  });

  test(
    'a failed publish leaves the device article byte-for-byte intact',
    () async {
      final article = await localArticle(body: 'Original text');
      remote.failNext = true;
      final result = await publisher.publishLocal(
        article: article,
        target: ArticleSourceId.notion,
      );
      expect(result.isLeft(), isTrue);
      final after = (await store.read(article.ref.id)).getRight().toNullable()!;
      expect(after.body, 'Original text');
      expect(after.updatedAt, article.updatedAt);
      expect(
        await store.publication(article.ref.id, ArticleSourceId.notion),
        isNull,
      );
    },
  );

  test('a remote edit is a conflict until it is confirmed', () async {
    final article = await localArticle();
    await publisher.publishLocal(
      article: article,
      target: ArticleSourceId.notion,
    );
    remote.bumpRevision();
    final blocked = await publisher.publishLocal(
      article: (await store.read(article.ref.id)).getRight().toNullable()!,
      target: ArticleSourceId.notion,
    );
    expect(blocked.getLeft().toNullable()?.code, 'publish.conflict');
    expect(remote.updated, 0);

    final confirmed = await publisher.publishLocal(
      article: (await store.read(article.ref.id)).getRight().toNullable()!,
      target: ArticleSourceId.notion,
      confirmedOverwrite: true,
    );
    expect(confirmed.getRight().toNullable()?.updatedExisting, isTrue);
    expect(remote.updated, 1);
  });

  test('checkTarget reports the remote article when it changed', () async {
    final article = await localArticle();
    await publisher.publishLocal(
      article: article,
      target: ArticleSourceId.notion,
    );
    expect(
      (await publisher.checkTarget(
        local: article,
        target: ArticleSourceId.notion,
      )).getRight().toNullable(),
      isNull,
    );
    remote.bumpRevision();
    expect(
      (await publisher.checkTarget(
        local: article,
        target: ArticleSourceId.notion,
      )).getRight().toNullable(),
      isNotNull,
    );
  });

  test(
    'a deleted remote copy is republished rather than treated as a conflict',
    () async {
      final article = await localArticle();
      await publisher.publishLocal(
        article: article,
        target: ArticleSourceId.notion,
      );
      remote.removeRemote();
      final again = await publisher.publishLocal(
        article: (await store.read(article.ref.id)).getRight().toNullable()!,
        target: ArticleSourceId.notion,
      );
      expect(again.isRight(), isTrue);
      expect(remote.created, 2);
    },
  );

  test('publishing an article that is not the device refuses', () async {
    final article = await localArticle();
    // A remote article cannot be "published from".
    final foreign = article.withRef(
      const ArticleRef(source: ArticleSourceId.nowave, id: 'x'),
    );
    final result = await publisher.publishLocal(
      article: foreign,
      target: ArticleSourceId.notion,
    );
    expect(result.getLeft().toNullable()?.code, 'publish.source_not_local');
  });

  test('the device itself is never a publish target', () async {
    expect(publisher.publishTargets, [ArticleSourceId.notion]);
  });

  test('copying a remote article onto the device is idempotent', () async {
    remote.put('remote-7', title: 'Remote', body: 'Remote body');
    final remoteArticle = (await remote.get(
      const ArticleRef(source: ArticleSourceId.notion, id: 'remote-7'),
    )).getRight().toNullable()!;

    final first = await publisher.copyToLocal(remoteArticle);
    expect(first.getRight().toNullable()?.created, isTrue);
    final second = await publisher.copyToLocal(remoteArticle);
    expect(second.getRight().toNullable()?.created, isFalse);
    expect(
      first.getRight().toNullable()?.article.ref.id,
      second.getRight().toNullable()?.article.ref.id,
    );

    final forced = await publisher.copyToLocal(
      remoteArticle,
      replaceExisting: true,
    );
    expect(forced.getRight().toNullable()?.created, isTrue);
  });

  test('a copy reads the body rather than trusting the list row', () async {
    remote.put('remote-8', title: 'T', body: 'The real body');
    final row = (await remote.get(
      const ArticleRef(source: ArticleSourceId.notion, id: 'remote-8'),
    )).getRight().toNullable()!;
    final sparse = ArticleCopy(of: row, body: '');
    final copied = await publisher.copyToLocal(sparse);
    expect(copied.getRight().toNullable()?.article.body, 'The real body');
  });
}

/// A local source over the real store, so the publisher is tested against the
/// SQLite contract rather than a stub.
class LocalSourceFor implements ArticleSource {
  LocalSourceFor(this.store);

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

/// An in-memory remote that behaves like the Notion source's contract:
/// creations get sequential ids, revisions move when "someone else" edits, and
/// a failure can be injected.
class _Remote implements ArticleSource {
  final Map<String, Article> _articles = {};
  var created = 0;
  var updated = 0;
  var failNext = false;
  var _revision = 1;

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

  void bumpRevision() => _revision += 1;

  void removeRemote() => _articles.clear();

  void put(String id, {required String title, required String body}) {
    _articles[id] = _build(id, title, body);
  }

  Article _build(String id, String title, String body) => Article(
    ref: ArticleRef(source: ArticleSourceId.notion, id: id),
    title: title,
    body: body,
    contentFormat: ArticleContentFormat.markdown,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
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
          'not found',
          kind: FailureKind.validation,
          code: 'source.not_found',
        ),
      );
    }
    return right(article);
  }

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) async {
    if (failNext) {
      failNext = false;
      return left(
        const Failure(
          'offline',
          kind: FailureKind.network,
          code: 'notion.offline',
        ),
      );
    }
    created += 1;
    final id = 'remote-$created';
    _articles[id] = _build(id, draft.title, draft.body);
    return right(_articles[id]!);
  }

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) async {
    updated += 1;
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
