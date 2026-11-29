import 'dart:async';
import 'dart:io';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/repositories/local_article_repository_impl.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:belog/features/blog/presentation/editor/auto_save_banner.dart';
import 'package:belog/features/blog/presentation/editor/local_article_autosave.dart';
import 'package:drift/native.dart';
import 'package:fpdart/fpdart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/either_peek.dart';

/// The editor's save loop, against a real SQLite file.
///
/// Everything here is about order and honesty: which text reaches storage, how
/// many times, and what the status line is allowed to claim. Timers are timers,
/// so these tests use an 8ms pause and wait it out rather than faking a clock.
void main() {
  late Directory dir;
  late AppDatabase db;
  late LocalArticleRepository repository;
  late _Log log;
  late _Text text;
  late LocalArticleAutosave autosave;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-autosave-');
    db = AppDatabase(NativeDatabase(File('${dir.path}/autosave.sqlite')));
    log = _Log();
    text = _Text();
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
    autosave = LocalArticleAutosave(
      repository: _Counting(repository, log),
      // Exactly what the page does: the id is whatever storage last confirmed,
      // so the first save creates and later saves update that same row.
      buildEdit: (expectedRevision) {
        if (text.dead) throw StateError('controllers are disposed');
        return LocalArticleEdit(
          id: autosave.saved?.id,
          title: text.title,
          content: text.body,
          expectedRevision: expectedRevision,
        );
      },
      delay: const Duration(milliseconds: 8),
    );
  });

  tearDown(() async {
    autosave.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await pumpEventQueue(times: 50);
  }

  test(
    'typing does not write; one quiet moment later one write covers it all',
    () async {
      text.title = '山中的三日';
      for (final body in ['第', '第一', '第一天', '第一天在赶路。']) {
        text.body = body;
        autosave.edited();
        expect(log.writes, 0, reason: '每个字符落一次库，输入就会先卡住');
      }

      await settle();

      expect(await repository.count().value, 1);
      final stored = (await repository.list().value)!.single;
      expect(stored.content, '第一天在赶路。');
      expect(stored.title, '山中的三日');
      expect(log.writes, 1);
      expect(autosave.status, AutoSaveStatus.saved);
      expect(autosave.hasUnsavedEdits, isFalse);
      expect(autosave.isSynced, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'an edit typed while a write is in flight is written after it',
    () async {
      log.hold = Completer<void>();
      // Whatever the assertions decide below, the hold must not outlive the
      // test: an unfinished Completer turns a wrong expectation into a stall.
      addTearDown(() => log.hold?.complete());
      text.title = '第一段';
      text.body = '一';
      autosave.edited();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(log.writes, 1, reason: '第一次写已经开始了');

      text.body = '二';
      autosave.edited();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      log.hold!.complete();
      log.hold = null;
      await settle();

      final stored = (await repository.list().value)!.single;
      expect(stored.content, '二', reason: '最后输入的必须是库里的内容');
      expect(log.writes, 2);
      expect(stored.revision, 2);
      expect(autosave.status, AutoSaveStatus.saved);
      expect(autosave.hasUnsavedEdits, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'the first save creates the row and later saves update that same row',
    () async {
      text.title = '只有一篇';
      text.body = '甲';
      await autosave.saveNow();
      final created = autosave.saved!;

      text.body = '乙';
      await autosave.saveNow();

      expect(autosave.saved!.id, created.id);
      expect(autosave.saved!.revision, 2);
      expect(await repository.count().value, 1);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a refused write says so and stops instead of resurrecting the article',
    () async {
      text.title = '会被删掉';
      text.body = '甲';
      await autosave.saveNow();
      final id = autosave.saved!.id;
      expect(await repository.delete(id).value, isTrue);

      text.body = '删除之后又敲了几个字';
      await settle();

      expect(autosave.status, AutoSaveStatus.failed);
      expect(autosave.refused, isTrue);
      expect(await repository.count().value, 0, reason: '删掉的文章不得自己长回来');

      final writesBefore = log.writes;
      text.body = '再敲一次';
      autosave.edited();
      await settle();

      expect(log.writes, writesBefore, reason: '被拒绝之后不得继续写');
      expect(await repository.count().value, 0);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a storage failure is reported as failure and stays retryable',
    () async {
      text.title = '存储坏了';
      text.body = '甲';
      await db.close();

      await autosave.saveNow();

      expect(autosave.status, AutoSaveStatus.failed);
      expect(autosave.refused, isFalse, reason: '盘坏了不代表这篇不该再写');
      expect(autosave.hasUnsavedEdits, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'flush before leaving folds the pending edit into one final write',
    () async {
      text.title = '要走了';
      text.body = '还没静下来';
      autosave.edited();

      await autosave.flushBeforeExit();

      expect(log.writes, 1);
      expect((await repository.list().value)!.single.content, '还没静下来');
      expect(autosave.hasUnsavedEdits, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test('leaving with nothing pending writes nothing', () async {
    text.title = '刚存过';
    text.body = '甲';
    await autosave.saveNow();
    final writes = log.writes;

    await autosave.flushBeforeExit();
    autosave.flushAfterExit();

    expect(log.writes, writes);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test('an editor that never typed creates no empty article', () async {
    await autosave.flushBeforeExit();
    autosave.flushAfterExit();

    expect(log.writes, 0);
    expect(await repository.count().value, 0);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a late save after the controllers are gone raises nothing and writes nothing',
    () async {
      text.title = '正在写';
      text.body = '一句话没写完';
      await autosave.saveNow();
      final writes = log.writes;

      // Reading a disposed controller is the normal shape of "the page closed
      // while a debounce was pending". It must not surface as an unhandled async
      // error, and it must not write a half-taken snapshot.
      text.dead = true;
      text.body = '这一句永远读不到了';
      autosave.edited();
      await settle();
      autosave.flushAfterExit();

      expect(log.writes, writes);
      expect(autosave.status, AutoSaveStatus.saved);
      expect((await repository.list().value)!.single.content, '一句话没写完');
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'adopting an article starts from that row without claiming a save',
    () async {
      final other = (await repository.save(
        const LocalArticleEdit(title: '另一篇', content: '已有内容'),
      )).value!;

      autosave.adopt(other);

      expect(autosave.status, AutoSaveStatus.idle);
      expect(autosave.saved!.revision, other.revision);
      expect(autosave.isSynced, isTrue);
      expect(log.writes, 0, reason: '只是打开，不是编辑');
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}

/// The text the editor would hand over, mutable so a test can type.
class _Text {
  String title = '';
  String body = '';
  bool dead = false;
}

/// Write counter, with an optional hold so two saves can be made to overlap.
class _Log {
  int writes = 0;
  Completer<void>? hold;
}

class _Counting implements LocalArticleRepository {
  _Counting(this._inner, this._log);

  final LocalArticleRepository _inner;
  final _Log _log;

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticleEdit edit) =>
      _inner.create(edit);

  @override
  Future<Either<Failure, LocalArticle>> read(LocalArticleId id) =>
      _inner.read(id);

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String query = '',
    int limit = 100,
    int offset = 0,
  }) => _inner.list(query: query, limit: limit, offset: offset);

  @override
  Future<Either<Failure, int>> count({String query = ''}) =>
      _inner.count(query: query);

  @override
  Future<Either<Failure, bool>> delete(LocalArticleId id) => _inner.delete(id);

  @override
  Future<LocalArticleSaveResult> save(LocalArticleEdit edit) async {
    _log.writes++;
    final hold = _log.hold;
    if (hold != null) await hold.future;
    return _inner.save(edit);
  }
}
