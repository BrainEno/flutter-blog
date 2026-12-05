import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

import '../../support/local_test_database.dart';

/// Family C - what the author finds when the app comes back.
///
/// The realistic shapes of "it died while saving" are not a random byte
/// corruption but a handful of well-defined states: the buffer is newer than the
/// row, older than it, or exactly equal; the row was deleted while a save was in
/// flight; or the file cannot be opened at all. Each case below states which of
/// those it builds, and what the next launch must therefore show.
///
/// Test boundary: a test cannot kill the app, so a crash is simulated by
/// dropping a database handle without closing it and reopening the same file.
/// That reproduces the recovery point exactly - the durable state is whatever
/// the last committed transaction left - but it does not exercise SIGKILL
/// handling, WAL checkpointing under memory pressure, or a disk that fails in
/// the middle of a write. Those remain untested, and no claim is made about
/// them.
void main() {
  final t0 = DateTime.utc(2026, 11, 29, 8);
  const id = 'local:0123456789abcdef';
  LocalArticle article({String body = 'B', int revision = 0}) => LocalArticle(
    id: id,
    title: 'T',
    body: body,
    createdAt: t0,
    updatedAt: t0,
    revision: revision,
  );
  LocalArticleRepository repositoryOver(AppDatabase db) =>
      LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
  // `load()` is awaited instead of fired by the constructor, so no assertion
  // below can read a state the first read has not settled yet.
  // `debounce` defaults to a short one because most cases here flush by hand; a
  // case that must not save at all passes one no test can outwait.
  Future<LocalEditorCubit> openedEditor(
    LocalArticleRepository repository, {
    String? articleId,
    Duration debounce = const Duration(milliseconds: 5),
  }) async {
    final cubit = LocalEditorCubit(
      repository: repository,
      articleId: articleId,
      debounce: debounce,
    );
    // 幂等：需要提前收尾的用例自己 close，避免同一个 Cubit 被释放两次。
    addTearDown(() => cubit.isClosed ? null : cubit.close());
    await cubit.load();
    return cubit;
  }

  T right<T>(Either<Failure, T> result) => result.fold(
    (failure) =>
        fail('expected success, got ${failure.code}: ${failure.message}'),
    (value) => value,
  );

  test(
    'a buffer newer than the row is restored and shown as unsaved',
    () async {
      final harness = await LocalTestDatabase.create('buffer-newer');
      var db = await harness.open();
      var store = SqliteLocalArticleStore(db);
      await store.create(article(body: '上一次成功保存的'));
      // The state a crash leaves when the author typed after the last save:
      // the row is one revision behind the buffer, and the buffer names the
      // revision it was typed against.
      await store.putAutosave(
        LocalAutosave(
          articleId: id,
          title: 'T',
          body: '打完但没存下来的段落',
          baseRevision: 0,
          savedAt: t0,
        ),
      );
      await harness.closeAll();
      db = await harness.open();
      final cubit = await openedEditor(repositoryOver(db), articleId: id);
      await cubit.flush();
      expect(cubit.state.recovered, isTrue);
      expect(cubit.state.body, '打完但没存下来的段落');
      expect(right(await repositoryOver(db).get(id))!.body, '打完但没存下来的段落');
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a new draft outlives a launch that never got as far as a row',
    () async {
      // What a kill in front of the first create leaves: an article that does
      // not exist, and text that lives only in the device slot. The next launch
      // has to find both - including that there is still no row, because
      // reading a draft back is not the author's decision to have an article.
      final harness = await LocalTestDatabase.create('new-draft-across-launch');
      var db = await harness.open();
      await SqliteLocalArticleStore(db).putAutosave(
        LocalAutosave(
          articleId: LocalArticleIds.newDraftSlot,
          title: '没有成篇',
          body: '重启前打下的字',
          baseRevision: 0,
          savedAt: t0,
        ),
      );
      await harness.closeAll();

      db = await harness.open();
      final reopened = await openedEditor(repositoryOver(db), articleId: null);
      expect(reopened.state.recovered, isTrue);
      expect(reopened.state.title, '没有成篇');
      expect(reopened.state.body, '重启前打下的字');
      expect(reopened.state.articleId, isNull);
      expect(await harness.countRows('local_articles'), 0);

      // And the slot is still there while the author decides, so a second
      // launch that ends the same way loses nothing either.
      await reopened.flush();
      expect(await harness.countRows('local_articles'), 0);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a buffer typed against an older revision never overwrites the row',
    () async {
      final harness = await LocalTestDatabase.create('buffer-older');
      var db = await harness.open();
      final store = SqliteLocalArticleStore(db);
      await store.create(article());
      await store.commit(article(body: '别人后来保存的版本'), expectedRevision: 0);
      await store.putAutosave(
        LocalAutosave(
          articleId: id,
          title: 'T',
          body: '我这里还没更新的旧字',
          baseRevision: 0,
          savedAt: t0,
        ),
      );
      await harness.closeAll();
      db = await harness.open();
      final reopened = SqliteLocalArticleStore(db);
      final cubit = await openedEditor(repositoryOver(db), articleId: id);
      // Applied blind, this would be a silent overwrite of someone else's save;
      // deleted instead, it would be the author's own text vanishing. So: keep
      // the row, keep the buffer, and say that something needs a decision.
      expect(cubit.state.body, '别人后来保存的版本', reason: '行里的文本必须还是胜出的一方');
      expect(cubit.state.error, LocalEditorError.conflict);
      expect(
        (await reopened.getAutosave(id))?.body,
        '我这里还没更新的旧字',
        reason: '未经确认就丢掉缓冲区，丢的可能是唯一的一份',
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a save interrupted mid-flight leaves the row and the buffer consistent',
    () async {
      final harness = await LocalTestDatabase.create('torn-commit');
      var db = await harness.open();
      final store = SqliteLocalArticleStore(db);
      await store.create(article(body: 'v0'));
      await store.putAutosave(
        LocalAutosave(
          articleId: id,
          title: 'T',
          body: 'v1',
          baseRevision: 0,
          savedAt: t0,
        ),
      );
      right(
        await repositoryOver(
          db,
        ).commit(article(body: 'v1'), expectedRevision: 0),
      );
      await harness.closeAll();
      db = await harness.open();
      final reopened = SqliteLocalArticleStore(db);
      final row = await reopened.get(id);
      final buffer = await reopened.getAutosave(id);
      // `commit` writes the row and drops the buffer in one transaction, so
      // only two states are reachable, and the reader can tell them apart.
      expect(row!.revision, 1);
      expect(row.body, 'v1');
      expect(
        buffer == null || buffer.body == row.body,
        isTrue,
        reason: '缓冲区要么已随提交清掉，要么仍是那份更新的文本，不能是提交内容的残渣',
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a database that cannot be read is a failure, not a crash or a false saved',
    () async {
      final harness = await LocalTestDatabase.create('broken');
      var db = await harness.open();
      await repositoryOver(db).create(article());
      await harness.closeAll();
      // The failure this models is a file the migration could not complete (or
      // a disk that refuses writes), not a hand-edited database: the table is
      // simply absent, which is what a rolled-back v23 step looks like.
      harness.writeRaw((raw) => raw.execute('DROP TABLE local_articles'));
      db = await harness.open();
      final repository = repositoryOver(db);
      final listed = await repository.list();
      listed.fold<void>(
        (failure) => expect(failure.kind, FailureKind.storage),
        (articles) => fail('缺表必须报故障，不能当成空库'),
      );
      final cubit = await openedEditor(repository, articleId: id);
      expect(
        cubit.state.status == LocalSaveStatus.saved,
        isFalse,
        reason: '读不到就是读不到，界面不能显示「已保存」',
      );
      expect(cubit.state.error, LocalEditorError.storage);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test('the second launch sees what the first one committed', () async {
    final harness = await LocalTestDatabase.create('double-start');
    final first = await harness.open();
    await repositoryOver(first).create(article(body: '第一个进程写的'));
    // A fresh handle on the same file is what a relaunch or a second window
    // gets: the committed rows, read from the file rather than from whichever
    // connection wrote them. Closing in between keeps that deterministic - the
    // property under test is durability across a process boundary, not two
    // live connections racing for the same write lock.
    await harness.closeAll();

    final second = await harness.open();
    final secondRepo = repositoryOver(second);
    expect(
      right(await secondRepo.get(id))!.body,
      '第一个进程写的',
      reason: '重开必须看到上一次提交的正文',
    );
    // 建档写下的是第 0 版，重开后读到的也是它；「第二个进程」必须基于当前版推进。
    right(
      await secondRepo.commit(article(body: '第二个进程改的'), expectedRevision: 0),
    );
    await harness.closeAll();

    // 拿着 revision 0 的那位再来保存，只能被拒；磁盘上留的是较新的文本。
    final third = await harness.open();
    final thirdRepo = repositoryOver(third);
    final stale = await thirdRepo.commit(
      article(body: '第一个进程的旧草稿'),
      expectedRevision: 0,
    );
    expect(
      stale.fold<Failure?>((f) => f, (_) => null)!.code,
      LocalArticleFailureCodes.conflict,
      reason: '过期版本必须被拒，否则上一次的修改被无声退回',
    );
    expect(right(await thirdRepo.get(id))!.body, '第二个进程改的');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test(
    'the first keystroke of a new article puts a row on disk before any save',
    () async {
      final harness = await LocalTestDatabase.create('lead-create');
      final db = await harness.open();
      final repository = repositoryOver(db);
      // A debounce this long cannot fire during the test: the only write that
      // can reach the file is the leading create itself, which is the point.
      final cubit = LocalEditorCubit(
        repository: repository,
        articleId: null,
        debounce: const Duration(minutes: 5),
      );
      // 幂等：本用例在关句柄前先自己收尾，避免同一个 Cubit 被释放两次。
      addTearDown(() => cubit.isClosed ? null : cubit.close());
      await cubit.load();

      cubit.edit(title: '刚起的头', body: '只打了这一句');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await cubit.bufferOnExit();
      // A process killed here never called `flush`: without the leading create,
      // a brand-new article has no row and no buffer can exist for an id it
      // does not have yet, so the sentence would be gone. With it, the row is
      // already on disk and the buffer keeps the newer text.
      // 收尾顺序与真实页面一致：编辑器先结束，句柄再释放；反过来等于让
      // `close()` 去等一个已经没人推进的写请求。
      await cubit.close();
      await harness.closeAll();
      final reopened = await harness.open();
      final store = SqliteLocalArticleStore(reopened);
      final articles = await store.list();
      expect(articles, hasLength(1));
      expect(articles.single.title, '刚起的头');
      final buffer = await store.getAutosave(articles.single.id);
      if (buffer != null) {
        expect(buffer.body, '只打了这一句');
      } else {
        expect(articles.single.body, '只打了这一句');
      }
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'an abandoned editor page keeps the pending text in the buffer',
    () async {
      final harness = await LocalTestDatabase.create('dispose-buffer');
      var db = await harness.open();
      final store = SqliteLocalArticleStore(db);
      await store.create(article(body: '已存'));
      final cubit = await openedEditor(
        repositoryOver(db),
        articleId: id,
        debounce: const Duration(minutes: 5),
      );
      await cubit.flush();
      cubit.edit(title: 'T', body: '没按保存就离开了');
      // Not every exit runs `flush`; a page can be torn down with text still
      // debouncing. `bufferOnExit` is that path, and it must not touch the row.
      await cubit.bufferOnExit();
      await cubit.close();
      await harness.closeAll();
      db = await harness.open();
      final reopened = SqliteLocalArticleStore(db);
      expect((await reopened.get(id))!.body, '已存');
      expect((await reopened.getAutosave(id))!.body, '没按保存就离开了');
      final next = await openedEditor(repositoryOver(db), articleId: id);
      expect(next.state.recovered, isTrue);
      expect(next.state.body, '没按保存就离开了');
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test('a deleted article stays deleted through a reopen', () async {
    final harness = await LocalTestDatabase.create('deleted-stays');
    var db = await harness.open();
    final store = SqliteLocalArticleStore(db);
    await store.create(article());
    await store.putAutosave(
      LocalAutosave(
        articleId: id,
        title: 'T',
        body: '删之前还在打',
        baseRevision: 0,
        savedAt: t0,
      ),
    );
    right(await repositoryOver(db).delete(id));
    await harness.closeAll();
    db = await harness.open();
    final reopened = SqliteLocalArticleStore(db);
    expect(await reopened.get(id), isNull);
    expect(
      await reopened.getAutosave(id),
      isNull,
      reason: '删除是两张表一起提交的，重启后不该只剩缓冲区来「复活」它',
    );
    expect(await reopened.list(), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
