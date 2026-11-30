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

/// Forwards to the real repository and can be told to fail commits, so save
/// failures and write counts are observed on the real code path.
class _CountingRepository implements LocalArticleRepository {
  _CountingRepository(this.inner);

  final LocalArticleRepository inner;
  int commits = 0;
  bool failCommits = false;

  /// 最近一次提交声明"吸收到这里"的时刻；null 表示走的是旧的粗契约。
  DateTime? lastAbsorbedAt;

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
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    commits++;
    lastAbsorbedAt = absorbsAutosaveSavedAtOrBefore;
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
    newId: () => _id,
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
      expect(cubit.state.articleId, _id);
      expect(_ok(await repository.get(_id))?.title, 'Hi');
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

  test('a save bounds the buffer clear to the instant it absorbed', () async {
    // 编辑器用同一个 `now` 写缓冲与文章行。把那个时刻交给仓储，清除范围就
    // 到此为止——别人更晚写下的缓冲不会被这次提交顺手带走。
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();
    cubit.edit(title: 'Title', body: 'typed');
    expect(await cubit.flush(), isTrue);
    expect(counting.commits, 1);
    expect(
      counting.lastAbsorbedAt,
      _t0,
      reason: 'cubit 的时钟是 _t0，边界必须就是它写入缓冲的那一刻',
    );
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
      // What the process left behind: the buffer was written, the commit never ran.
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

  test('a buffer typed against an older revision is not restored', () async {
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
  });

  test(
    'a second writer is told about the conflict and nothing is overwritten',
    () async {
      await seed(body: 'base');
      final first = editorFor(repository);
      final second = editorFor(repository);
      addTearDown(first.close);
      addTearDown(second.close);
      await first.load();
      await second.load();

      first.edit(title: 'Title', body: 'from A');
      expect(await first.flush(), isTrue);

      second.edit(title: 'Title', body: 'from B');
      expect(await second.flush(), isFalse);
      expect(second.state.error, LocalEditorError.conflict);
      expect(second.state.status, LocalSaveStatus.failed);
      expect(_ok(await repository.get(_id))?.body, 'from A');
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
