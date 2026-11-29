import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_cubit.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

/// Short enough to keep the suite fast, long enough to test the ordering.
const _debounce = Duration(milliseconds: 5);
const _quiet = Duration(milliseconds: 60);
final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

String _hexId(int n) => n.toRadixString(16).padLeft(16, '0');

/// Forwards to the real repository and can be told to fail commits, so save
/// failures and write counts are observed on the real code path.
class _CountingRepository implements LocalArticleRepository {
  _CountingRepository(this.inner);

  final LocalArticleRepository inner;
  int commits = 0;
  bool failCommits = false;

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) => inner.list(folder: folder, query: query);

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) => inner.get(id);

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) =>
      inner.create(article);

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
  }) async {
    commits++;
    if (failCommits) {
      return left(
        const Failure(
          'disk unavailable',
          kind: FailureKind.storage,
          code: LocalArticleFailureCodes.storage,
        ),
      );
    }
    return inner.commit(article, expectedRevision: expectedRevision);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) =>
      inner.putAutosave(autosave);

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) =>
      inner.getAutosave(id);

  @override
  Future<Either<Failure, void>> discardAutosave(
    String id, {
    required String title,
    required String body,
  }) => inner.discardAutosave(id, title: title, body: body);

  @override
  bool tryLeaseArticle(String id) => inner.tryLeaseArticle(id);

  @override
  void releaseArticle(String id) => inner.releaseArticle(id);

  @override
  Future<Either<Failure, void>> delete(String id) => inner.delete(id);
}

T _ok<T>(Either<Failure, T> result) => result.fold(
  (failure) => throw StateError('${failure.code}: ${failure.message}'),
  (value) => value,
);

LocalArticle _seed({String body = 'saved'}) => LocalArticle(
  id: _id,
  title: 'Title',
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;
  late _CountingRepository counting;
  var idSeq = 0;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    counting = _CountingRepository(repository);
  });

  tearDown(() async {
    await database.close();
  });

  LocalEditorCubit editorFor(
    LocalArticleRepository repo, {
    String? articleId = _id,
  }) => LocalEditorCubit(
    repository: repo,
    articleId: articleId,
    debounce: _debounce,
    now: () => _t0,
    // Every new article, and every conflict copy, gets its own id.
    newId: () => LocalArticleIds.fromRandomHex(_hexId(++idSeq)),
  );

  Future<void> seed({String body = 'saved'}) async {
    _ok(await repository.create(_seed(body: body)));
  }

  test(
    'a new article is written on the first save and reports saved',
    () async {
      final cubit = editorFor(counting, articleId: null);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.loading, isFalse);
      expect(cubit.state.status, LocalSaveStatus.idle);

      cubit.edit(title: 'Hi', body: 'Body');
      expect(cubit.state.status, LocalSaveStatus.unsaved);
      expect(await cubit.flush(), isTrue);

      expect(cubit.state.status, LocalSaveStatus.saved);
      final created = cubit.state.articleId;
      expect(created, isNotNull);
      expect(_ok(await repository.get(created!))?.title, 'Hi');
    },
  );

  test('an untouched new article is never written', () async {
    final cubit = editorFor(counting, articleId: null);
    addTearDown(cubit.close);
    await cubit.load();
    expect(await cubit.flush(), isTrue);
    expect(counting.commits, 0);
    expect(_ok(await repository.list()), isEmpty);
  });

  test('a burst of edits collapses into one debounced write', () async {
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();

    for (var i = 1; i <= 5; i++) {
      cubit.edit(title: 'Title', body: 'draft $i');
    }
    await Future<void>.delayed(_quiet);

    expect(counting.commits, 1);
    expect(cubit.state.status, LocalSaveStatus.saved);
    expect(_ok(await repository.get(_id))?.body, 'draft 5');
  });

  test('a failed save shows failed, keeps the text, and retries', () async {
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();

    counting.failCommits = true;
    cubit.edit(title: 'Title', body: 'typed while offline');
    expect(await cubit.flush(), isFalse);

    expect(cubit.state.status, LocalSaveStatus.failed);
    expect(cubit.state.error, LocalEditorError.storage);

    counting.failCommits = false;
    expect(await cubit.flush(), isTrue);
    expect(cubit.state.status, LocalSaveStatus.saved);
    expect(cubit.state.error, isNull);
    expect(_ok(await repository.get(_id))?.body, 'typed while offline');
  });

  test(
    'queued saves run in order and a stale save never overwrites newer text',
    () async {
      await seed();
      final cubit = editorFor(counting);
      addTearDown(cubit.close);
      await cubit.load();

      cubit.edit(title: 'Title', body: 'one');
      final first = cubit.save();
      cubit.edit(title: 'Title', body: 'two');
      final second = cubit.save();
      await Future.wait([first, second]);

      // The first run takes the latest text ('two') and writes it once; the
      // second run finds nothing dirty and writes nothing. Revision 0 -> 1.
      final stored = _ok(await repository.get(_id));
      expect(stored?.body, 'two');
      expect(counting.commits, 1);
      expect(stored?.revision, 1);
      expect(cubit.state.error, isNull);
      expect(cubit.state.status, LocalSaveStatus.saved);
    },
  );

  test('a late autosave after delete does not revive the article', () async {
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();

    cubit.edit(title: 'Title', body: 'pending');
    expect(await cubit.deleteArticle(), isTrue);
    cubit.edit(title: 'Title', body: 'late');
    await cubit.save();
    await Future<void>.delayed(_quiet);

    expect(cubit.state.deleted, isTrue);
    expect(_ok(await repository.get(_id)), isNull);
    expect(_ok(await repository.getAutosave(_id)), isNull);
  });

  test(
    'a crash leaves a buffer that the next open restores and then clears',
    () async {
      await seed(body: 'saved');
      // The process left a written buffer behind; the commit never ran.
      _ok(
        await repository.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'Title',
            body: 'typed before the crash',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );

      final reopened = editorFor(counting);
      addTearDown(reopened.close);
      await reopened.load();
      expect(reopened.state.recovered, isTrue);
      expect(reopened.state.body, 'typed before the crash');

      expect(await reopened.flush(), isTrue);
      expect(_ok(await repository.get(_id))?.body, 'typed before the crash');
      expect(_ok(await repository.getAutosave(_id)), isNull);
    },
  );

  test('a buffer typed against an older revision is kept as a copy', () async {
    await seed(body: 'v0');
    _ok(
      await repository.putAutosave(
        LocalAutosave(
          articleId: _id,
          title: 'Title',
          body: 'stale draft',
          baseRevision: 0,
          savedAt: _t0,
        ),
      ),
    );
    _ok(await repository.commit(_seed(body: 'v1'), expectedRevision: 0));

    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();
    expect(cubit.state.recovered, isFalse);
    expect(cubit.state.body, 'v1');
    // The stale text is not written over v1, and is not dropped either.
    expect(cubit.state.savedAsCopy, isTrue);
    final copies = _ok(await repository.list()).where((a) => a.id != _id);
    expect(copies.map((a) => a.body), ['stale draft']);
    expect(_ok(await repository.getAutosave(_id)), isNull);
    expect(_ok(await repository.get(_id))?.body, 'v1');
  });

  test(
    'a conflict keeps the pending text as a copy and overwrites nothing',
    () async {
      await seed(body: 'base');
      final cubit = editorFor(counting);
      addTearDown(cubit.close);
      await cubit.load();
      // Another writer, outside this editor, commits first.
      _ok(
        await repository.commit(
          _seed(body: 'from other'),
          expectedRevision: 0,
        ),
      );

      cubit.edit(title: 'Title', body: 'from B');
      expect(await cubit.flush(), isTrue);
      expect(cubit.state.savedAsCopy, isTrue);
      expect(cubit.state.detached, isTrue);
      expect(cubit.state.error, isNull);
      expect(_ok(await repository.get(_id))?.body, 'from other');
      final copies = _ok(await repository.list()).where((a) => a.id != _id);
      expect(copies.map((a) => a.body), ['from B']);
      expect(_ok(await repository.getAutosave(_id)), isNull);

      // A detached editor writes nothing more to the article.
      cubit.edit(title: 'Title', body: 'after the copy');
      expect(await cubit.flush(), isTrue);
      expect(_ok(await repository.list()), hasLength(2));
      expect(_ok(await repository.get(_id))?.body, 'from other');
    },
  );

  test(
    'a second open of the same article is read-only while the first holds it',
    () async {
      await seed(body: 'base');
      final first = editorFor(repository);
      final second = editorFor(repository);
      addTearDown(first.close);
      addTearDown(second.close);
      await first.load();
      await second.load();

      expect(second.state.openElsewhere, isTrue);
      expect(second.state.detached, isTrue);
      expect(second.state.body, 'base');
      second.edit(title: 'Title', body: 'from B');
      expect(await second.flush(), isTrue);
      expect(_ok(await repository.getAutosave(_id)), isNull);
      expect(_ok(await repository.get(_id))?.body, 'base');

      first.edit(title: 'Title', body: 'from A');
      expect(await first.flush(), isTrue);
      expect(_ok(await repository.get(_id))?.body, 'from A');
    },
  );

  test(
    'closing the first editor releases the article for the next open',
    () async {
      await seed(body: 'base');
      final first = editorFor(repository);
      await first.load();
      await first.close();

      final next = editorFor(repository);
      addTearDown(next.close);
      await next.load();
      expect(next.state.openElsewhere, isFalse);
      expect(next.state.detached, isFalse);
    },
  );

  test('a deleted article opened from a stale link shows as missing', () async {
    final cubit = editorFor(repository);
    addTearDown(cubit.close);
    await cubit.load();
    expect(cubit.state.missing, isTrue);
    cubit.edit(title: 'x', body: 'y');
    expect(cubit.state.status, isNot(LocalSaveStatus.unsaved));
  });
}
