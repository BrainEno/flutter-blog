import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

import '../../support/local_test_database.dart';

final _t0 = DateTime.utc(2026, 11, 29, 8);

const _id = 'local:0123456789abcdef';

LocalArticle _article({
  String id = _id,
  String title = 'T',
  String body = 'B',
  int revision = 0,
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
  revision: revision,
);

LocalAutosave _buffer(String body, {int baseRevision = 0, String? id}) =>
    LocalAutosave(
      articleId: id ?? _id,
      title: 'T',
      body: body,
      baseRevision: baseRevision,
      savedAt: _t0,
    );

/// Family B - concurrent writers over one article library.
///
/// Two editors on one article, a debounced autosave racing the manual save, a
/// stale request arriving after the row moved on, a delete landing while a save
/// is in flight. Each case asserts an *invariant* rather than a schedule: the
/// point is not which writer wins, but that the loser is told, nothing is
/// half-written, and no revision is skipped or silently overwritten.
///
/// Test boundary, stated plainly: these run against one `AppDatabase` handle in
/// one isolate, which is the shape the app actually has - the editor page, the
/// library page and the autosave buffer share one connection, so "two editors"
/// here means two interleaved writers on it. What they cannot show is a second
/// *connection*: that moved to `test/concurrency/`, where two handles and two
/// isolates fight over one file for real, WAL and `busy_timeout` included. What
/// neither place shows is a connection being killed mid-write, which no test in
/// this process can do; `local_crash_recovery_test.dart` covers the closest
/// thing to it, reopening a file a dropped handle left behind.
void main() {
  late LocalTestDatabase harness;
  late AppDatabase db;
  late SqliteLocalArticleStore store;
  late LocalArticleRepository repository;

  setUp(() async {
    harness = await LocalTestDatabase.create('concurrency');
    db = await harness.open();
    store = SqliteLocalArticleStore(db);
    repository = LocalArticleRepositoryImpl(store);
    await store.create(_article());
  });
  LocalArticle right(Either<Failure, LocalArticle> result) => result.fold(
    (failure) => fail('expected success, got ${failure.code}'),
    (value) => value,
  );
  Failure leftOf(Either<Failure, Object?> result) => result.fold(
    (failure) => failure,
    (value) => fail('expected a failure, got $value'),
  );

  test(
    'two editors on one revision: only one advances it, the other conflicts',
    () async {
      final outcomes = await Future.wait(<Future<Object>>[
        store
            .commit(_article(body: '甲的正文'), expectedRevision: 0)
            .then<Object>((saved) => saved),
        store
            .commit(_article(body: '乙的正文'), expectedRevision: 0)
            .then<Object>((saved) => saved, onError: (Object error) => error),
      ]);
      final written = outcomes.whereType<LocalArticle>().toList();
      final refused = outcomes
          .whereType<LocalArticleConflictException>()
          .toList();
      expect(written.length + refused.length, 2);
      expect(written, hasLength(1), reason: '同一版只能推进一次');
      // This is the definition of "no lost update": the stored revision equals
      // the number of accepted writes, and the text on disk is one of the two
      // the authors actually submitted - never a blend, never neither.
      final stored = await store.get(_id);
      expect(stored!.revision, written.length);
      expect([stored.body], contains(written.single.body));
      expect(refused.single.id, _id);
      expect(refused.single.expectedRevision, 0, reason: '冲突要说清输给的是哪一版');
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a stale save that arrives late is refused and changes nothing',
    () async {
      await store.commit(_article(body: '新正文'), expectedRevision: 0);
      final stale = leftOf(
        await repository.commit(_article(body: '过期草稿'), expectedRevision: 0),
      );
      expect(stale.code, LocalArticleFailureCodes.conflict);
      expect((await store.get(_id))!.body, '新正文');
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a save cycle keeps the buffer it just wrote, and clears it with the row',
    () async {
      // The order the editor relies on: buffer first, then the row, and the
      // buffer goes away only with a commit that the row accepted. A refused
      // commit must leave both the row and the buffer exactly as they were -
      // that is what keeps a conflict recoverable instead of destructive.
      await store.putAutosave(_buffer('打字中……'));
      right(
        await repository.commit(_article(body: '打字中……'), expectedRevision: 0),
      );
      expect(await store.getAutosave(_id), isNull);
      expect((await store.get(_id))!.body, '打字中……');

      await store.putAutosave(_buffer('下一次按键'));
      final stale = leftOf(
        await repository.commit(_article(body: '别的窗口'), expectedRevision: 0),
      );
      expect(stale.code, LocalArticleFailureCodes.conflict);
      expect((await store.get(_id))!.body, '打字中……');
      expect(
        (await store.getAutosave(_id))!.body,
        '下一次按键',
        reason: '被拒绝的写不能顺手清掉缓冲区，那是唯一一份未落盘的字',
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test('a burst of saves advances the revision one step at a time', () async {
    for (var i = 1; i <= 20; i++) {
      right(
        await repository.commit(
          _article(body: '第 $i 次', title: 'T$i'),
          expectedRevision: i - 1,
        ),
      );
    }
    final stored = await store.get(_id);
    expect(stored!.revision, 20, reason: '跳号就是一次保存被静默吞掉');
    expect(stored.body, '第 20 次');
    expect(stored.title, 'T20');
    expect(stored.createdAt, _t0, reason: '保存不能改写创建时间');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test(
    'a late autosave after a delete leaves neither a buffer nor a row',
    () async {
      await store.putAutosave(_buffer('未存的字'));
      await store.delete(_id);
      expect(
        leftOf(await repository.putAutosave(_buffer('删掉之后才到的字'))).code,
        LocalArticleFailureCodes.notFound,
      );
      expect(await store.get(_id), isNull);
      expect(await store.getAutosave(_id), isNull);
      expect(await harness.countRows('local_articles'), 0);
      expect(
        await harness.countRows('local_article_autosaves'),
        0,
        reason: '孤儿缓冲区会在下次打开时被当成新文章恢复',
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a delete racing a save never leaves a buffer without its article',
    () async {
      await store.putAutosave(_buffer('正在打'));
      await Future.wait(<Future<Object?>>[
        repository.delete(_id),
        repository.commit(_article(body: '正在打'), expectedRevision: 0),
      ]);
      final row = await store.get(_id);
      final buffer = await store.getAutosave(_id);
      if (row == null) {
        expect(buffer, isNull, reason: '两张表必须一起消失，否则删除只做了一半');
      } else {
        expect(row.revision, 1);
      }
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'the same new article built twice: the loser conflicts, it does not crash',
    () async {
      const other = 'local:aaaa0000bbbb1111';
      final draft = _article(id: other, body: '第一次按键');
      Future<Object?> attempt() => repository
          .create(draft)
          .then<Object?>(
            (result) =>
                result.fold<Object?>((failure) => failure.code, (a) => a),
          );
      final outcomes = await Future.wait(<Future<Object?>>[
        attempt(),
        attempt(),
      ]);
      expect(
        outcomes.whereType<LocalArticle>(),
        hasLength(1),
        reason: '建档只能成功一次（唯一约束不能被两次写都当成自己赢了）',
      );
      expect(outcomes.whereType<String>(), [
        LocalArticleFailureCodes.conflict,
      ], reason: '撞号要说成冲突，报成存储故障等于告诉作者文章丢了');
      expect(await harness.countRows('local_articles'), 2);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'deleting twice is not an error, so a double tap is not data loss',
    () async {
      await repository.delete(_id);
      final second = await repository.delete(_id);
      // The row is already gone. Turning that into a failure would make the
      // editor tell the author their delete failed when the state they asked
      // for is exactly what holds, and the page would sit on an error over an
      // article that is no longer in the library.
      second.fold<void>(
        (failure) => fail('第二次删除不该报错，却得到 ${failure.code}'),
        (_) {},
      );
      expect(await harness.countRows('local_articles'), 0);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'an id outside the Local namespace is refused by every write path',
    () async {
      const foreign = 'my-slug';
      expect(
        leftOf(await repository.create(_article(id: foreign))).kind,
        FailureKind.storage,
      );
      expect(
        leftOf(
          await repository.commit(_article(id: foreign), expectedRevision: 0),
        ).kind,
        FailureKind.storage,
      );
      expect(
        leftOf(await repository.delete(foreign)).kind,
        FailureKind.storage,
      );
      expect(
        leftOf(await repository.putAutosave(_buffer('B', id: foreign))).kind,
        FailureKind.storage,
      );
      expect(
        await harness.countRows('local_articles'),
        1,
        reason: '越界请求不能牵连库里已有的那一行',
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
