import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/storage/database_busy_retry.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import '../support/local_test_database.dart';

final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

/// Family F - what two openers of one file actually do to each other.
///
/// The families before this one had to write "a second connection is out of
/// reach here", and that left the two claims this round rests on untested: that
/// a migration publishes atomically to *another* connection rather than only to
/// the process that ran it, and that a write from a second connection is seen by
/// the compare-and-swap instead of being overwritten. Both are testable inside
/// one test process, because SQLite keeps its locks per open handle: two handles
/// - or two isolates - on one file contend the way two launches of the app
/// would. [LocalTestDatabase.openLikeTheApp] gives those handles the production
/// `setup` (WAL and `PRAGMA busy_timeout = 5000`), which is what makes a loser
/// wait and then fail rather than hang forever. `launchLikeTheApp` is the same
/// handle with the shorter probe timeout a real launch opens with, plus the
/// retries around it - which is where "the launch says wait" gets tested.
///
/// The boundary that did not move: a connection cannot be killed. Dropping a
/// handle leaves it locked and mid-transaction inside this process, which is the
/// opposite of a process death - the operating system releases the lock and
/// SQLite rolls back on the next open. So "the writer died" stays modelled the
/// way family C models it, by reading what the last committed transaction left
/// in the file, and power loss, signal handling and a disk failing mid-write
/// stay outside this suite. Where a case below leans on SQLite's own rollback,
/// it says so in its comment.
void main() {
  late LocalTestDatabase harness;

  /// A cache table in the shape v7 rebuilt from, plus the rows that have to
  /// come out the other side. Same recipe as family A, kept local so this file
  /// can be read on its own.
  void writeV6Cache(LocalTestDatabase db, {int rows = 2}) {
    db.writeRaw((sqlite) {
      sqlite.execute('PRAGMA user_version = 6');
      sqlite.execute(
        'CREATE TABLE blog_cache (id TEXT PRIMARY KEY, '
        "article_id TEXT NOT NULL DEFAULT '', title TEXT NOT NULL, "
        'content TEXT NOT NULL, poster_id TEXT NOT NULL, '
        "image_url TEXT NOT NULL, tags TEXT NOT NULL, "
        'updated_at INTEGER NOT NULL, poster_name TEXT, '
        'poster_avatar TEXT, document_json TEXT)',
      );
      for (var i = 0; i < rows; i++) {
        sqlite.execute(
          "INSERT INTO blog_cache(id, article_id, title, content, "
          "poster_id, image_url, tags, updated_at) VALUES ('id$i', 'a$i', "
          "'标题$i', '正文', 'author', '', '[]', ${1700000000000000 + i})",
        );
      }
    });
  }

  LocalArticle article({String body = 'B'}) => LocalArticle(
    id: _id,
    title: 'T',
    body: body,
    createdAt: _t0,
    updatedAt: _t0,
  );

  LocalArticleRepository repoFor(AppDatabase db) =>
      LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));

  T ok<T>(Either<Failure, T> result) => result.fold(
    (failure) =>
        fail('expected success, got ${failure.code}: ${failure.message}'),
    (value) => value,
  );

  Failure failed<T>(Either<Failure, T> result) => result.fold(
    (failure) => failure,
    (value) => fail('expected a failure, got $value'),
  );

  /// Opens like the app and reports what it saw, so a `busy` loser can be told
  /// apart from a real bug by the test that reads the report. Same shape as
  /// [_openAndReport] in the child isolate: an error here must become a report,
  /// or `Future.wait` would fail the race and hide what the other opener saw.
  Future<String> openAndReport() async {
    try {
      // 有界必须罩住 open 本身，不是它后面的那次读：drift 的排队发生在第一次查询上，
      // 而 `openLikeTheApp()` 里的 `SELECT 1` 就是那一次查询——写成
      // `_describe(await openLikeTheApp())` 时 `await` 在 `_within` 之外求值，
      // 界限管不到会卡住的那一步。
      return await _within(
        harness.openLikeTheApp().then(_describe),
        ifLate: 'busy: gave up waiting for the write lock',
      );
    } on Object catch (error) {
      final text = error.toString();
      return text.contains('locked') ? 'busy: $text' : 'error: $text';
    }
  }

  test(
    'a migration publishes its new tables and its new version together',
    () async {
      // The mechanism `_stampUserVersion` relies on, measured on the engine:
      // `user_version` lives in the database header, so the transaction that
      // wrote it rolls it back too. The app cannot be interrupted from a test, so
      // the two halves are held open by hand and read from a second handle - the
      // read another app performs while the first one is mid-migration.
      harness = await LocalTestDatabase.create('publish-together');
      writeV6Cache(harness);
      final migrating = raw.sqlite3.open(harness.file.path);
      final watching = raw.sqlite3.open(harness.file.path);
      addTearDown(migrating.close);
      addTearDown(watching.close);
      watching.execute('PRAGMA busy_timeout = 200');

      migrating.execute('BEGIN IMMEDIATE');
      migrating.execute(
        'CREATE TABLE local_articles (id TEXT PRIMARY KEY, title TEXT)',
      );
      // The hand-made migration claims the version that introduced the Local
      // tables, on a file whose shape is still the v6 one: the number is
      // behind the shape, which is the whole point of this case. The app
      // below has to open such a file without breaking it.
      migrating.execute('PRAGMA user_version = 23');

      expect(
        _int(watching, 'PRAGMA user_version'),
        6,
        reason: '事务未提交时，别的连接不能读到新版本号',
      );
      expect(
        _names(watching),
        isNot(contains('local_articles')),
        reason: '也不能先读到新表 - 形状与版本必须一起出现',
      );

      migrating.execute('COMMIT');
      expect(_int(watching, 'PRAGMA user_version'), 23);
      expect(_names(watching), contains('local_articles'));

      // A file whose schema is ahead of its version is the whole point: the next
      // start would replay every step against an already-built schema.
      final reopened = await harness.open();
      expect(await harness.userVersion(), reopened.schemaVersion);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'an opener blocked by a held write lock must not half-migrate the file',
    () async {
      // Real contention on the real startup path. One connection owns the write
      // lock, so `AppDatabase.open`'s migration waits, and after the five seconds
      // of `busy_timeout` it fails. Both outcomes are acceptable here; a file no
      // version of the app recognises is not - and that is what this asserts,
      // whichever branch the scheduler takes.
      harness = await LocalTestDatabase.create('blocked-open');
      writeV6Cache(harness);
      final holder = raw.sqlite3.open(harness.file.path);
      addTearDown(holder.close);
      holder.execute('PRAGMA busy_timeout = 100');
      holder.execute('BEGIN IMMEDIATE');
      holder.execute(
        "INSERT INTO blog_cache(id, article_id, title, content, poster_id, "
        "image_url, tags, updated_at) VALUES ('held', 'a9', '锁里的行', "
        "'正文', 'author', '', '[]', 1)",
      );

      AppDatabase? opened;
      Object? openFailure;
      try {
        opened = await harness.openLikeTheApp();
      } on Object catch (error) {
        openFailure = error;
      }
      expect(
        openFailure?.toString() ?? '',
        anyOf(isEmpty, contains('locked')),
        reason: '等不到就只能报 SQLITE_BUSY，不能带伤成功',
      );
      expect(await harness.userVersion(), 6, reason: '迁移没有提交，就不许留下新版本号');
      expect(
        await harness.objectNames(),
        isNot(contains('blog_cache_v6')),
        reason: '被挡住的迁移也不能把表改名改到一半',
      );

      // 释放写锁靠 COMMIT，不靠 close：句柄留给 teardown 关一次，手动再关就成了
      // 对同一个 sqlite3 句柄调用两次 dispose。
      holder.execute('COMMIT');
      final db = opened ?? await harness.openLikeTheApp();
      final titles = await db
          .customSelect('SELECT title FROM blog_cache')
          .get();
      expect(
        titles.map((row) => row.read<String>('title')).toList(),
        containsAll(['标题0', '标题1', '锁里的行']),
        reason:
            '三行都要在。不比顺序：按 id 排会把 held 排在 id0 前面，'
            '按 updated_at 排又只是在猜时间戳',
      );
      expect(await harness.userVersion(), db.schemaVersion);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'two openers racing to migrate one file must agree on the final result',
    () async {
      // The case family B could only approximate: a second opener with its own
      // connection, its own busy timeout and its own event loop, launched while
      // this one migrates the same file. Whoever loses waits; both must finish on
      // the same schema, and neither may leave the stranded copy table that an
      // interrupted rename used to produce.
      harness = await LocalTestDatabase.create('racing-openers');
      writeV6Cache(harness, rows: 5);
      final path = harness.file.path;

      final raced = Future.wait<String>([
        Isolate.run(() => _openAndReport(path)),
        openAndReport(),
      ]);
      final reports = await raced.timeout(const Duration(seconds: 60));

      // 失败信息里带上现场。这条用例只在 CI 上跑，本地复现不了；只留一行
      // expect 断言的话，下一个读日志的人什么也看不见。
      final evidence =
          'reports=$reports '
          'userVersion=${await harness.userVersion()} '
          'rows=${await harness.countRows('blog_cache')} '
          'objects=${await harness.objectNames()}';
      for (final report in reports) {
        if (!report.startsWith('ok') && !report.startsWith('busy')) {
          fail(
            '每个 opener 要么看到完整迁移、要么干净地等到；实际：$report\n'
            '$evidence',
          );
        }
      }
      if (!reports.any((report) => report.startsWith('ok'))) {
        fail('至少一个 opener 要真读到迁移后的内容\n$evidence');
      }
      // The file is at the schema this build writes: the openers migrated it.
      final db = await harness.open();
      expect(
        await harness.userVersion(),
        db.schemaVersion,
        reason: evidence,
      );
      expect(
        await harness.objectNames(),
        isNot(contains('blog_cache_v6')),
        reason: '并发迁移不能留下无人认领的副本表\n$evidence',
      );
      expect(await harness.countRows('blog_cache'), 5, reason: evidence);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'a second connection saving at the same revision is refused, not applied',
    () async {
      // Cross-connection compare-and-swap, which is what two editor windows on two
      // launches look like: both hold the row at one revision. The row must move
      // once and the loser must be told why - the outcome the editor's conflict
      // copy depends on - and the loser's retry at the new revision still has to
      // land, so refusing is not locking out.
      harness = await LocalTestDatabase.create('two-connections');
      final first = await harness.openLikeTheApp();
      final second = await harness.openLikeTheApp();
      final firstRepo = repoFor(first);
      final secondRepo = repoFor(second);

      ok(await firstRepo.create(article(body: 'first window')));
      ok(
        await firstRepo.commit(
          article(body: 'first window saved'),
          expectedRevision: 0,
        ),
      );

      final loser = await secondRepo.commit(
        article(body: 'second window saved'),
        expectedRevision: 0,
      );
      expect(failed(loser).code, LocalArticleFailureCodes.conflict);
      final seenByLoser = ok(await secondRepo.get(_id));
      expect(
        seenByLoser?.body,
        'first window saved',
        reason: '输的连接必须读到赢家的内容，而不是自己那份',
      );
      expect(seenByLoser?.revision, 1);

      ok(
        await secondRepo.commit(
          article(body: 'second window saved'),
          expectedRevision: 1,
        ),
      );
      expect(ok(await firstRepo.get(_id))?.body, 'second window saved');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'a bounded commit spares a buffer another connection wrote later',
    () async {
      // The window ADR 0005 used to only document. A buffer written after the
      // instant this commit absorbed survives it, whoever wrote it; the unbounded
      // form still drops the whole buffer, because that is the contract every
      // other caller was written against.
      harness = await LocalTestDatabase.create('bounded-clear');
      final saver = await harness.openLikeTheApp();
      final other = await harness.openLikeTheApp();
      final saverRepo = repoFor(saver);
      final otherStore = SqliteLocalArticleStore(other);
      ok(await saverRepo.create(article()));

      ok(
        await saverRepo.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'T',
            body: '被这次提交吸收的缓冲',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );
      final landed = await otherStore.putAutosave(
        LocalAutosave(
          articleId: _id,
          title: 'T',
          body: '另一个窗口更晚的缓冲',
          baseRevision: 0,
          savedAt: _t0.add(const Duration(minutes: 1)),
        ),
      );
      expect(landed, isTrue, reason: '文章行在，缓冲就该写得进去');

      ok(
        await saverRepo.commit(
          article(body: '提交'),
          expectedRevision: 0,
          absorbsAutosaveSavedAtOrBefore: _t0,
        ),
      );
      expect(
        (await otherStore.getAutosave(_id))?.body,
        '另一个窗口更晚的缓冲',
        reason: '晚于吸收时刻的缓冲是别人还没落盘的字，不能跟着清掉',
      );

      ok(
        await saverRepo.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'T',
            body: '第三次缓冲',
            baseRevision: 1,
            savedAt: _t0.add(const Duration(minutes: 2)),
          ),
        ),
      );
      ok(await saverRepo.commit(article(body: '第二次提交'), expectedRevision: 1));
      expect(await otherStore.getAutosave(_id), isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'a launch that cannot get the lock names the lock instead of the install',
    () async {
      // 启动页靠 `isDatabaseBusy` 决定给哪一句指引，所以这个谓词必须对**真的**
      // drift/sqlite3 报错成立——手写的字符串想让它是真的它就是真的，那一条留给
      // 单元测试去钉形状，这里钉的是现实。
      harness = await LocalTestDatabase.create('launch-busy');
      writeV6Cache(harness);
      final holder = raw.sqlite3.open(harness.file.path);
      addTearDown(holder.close);
      holder.execute('PRAGMA busy_timeout = 100');
      holder.execute('BEGIN IMMEDIATE');

      final failure = await harness.launchFailure();
      expect(failure, isNot('opened'), reason: '锁还握着，启动就该失败；悄悄成功才是问题');
      expect(
        isDatabaseBusy(failure),
        isTrue,
        reason: '认不出这次 BUSY，启动页就会把"稍等"说成"安装坏了"：$failure',
      );

      // 放弃的那一次不许把文件卡住：锁仍然只属于持有者，它提交之后一次正常启动
      // 就能打开并把迁移做完——这才是"失败时先关句柄"那条注释的实际后果。
      holder.execute('COMMIT');
      final launched = await harness.launchLikeTheApp();
      expect(await harness.userVersion(), launched.schemaVersion);
      expect(await harness.countRows('blog_cache'), 2);
      expect(
        await harness.objectNames(),
        isNot(contains('blog_cache_v6')),
        reason: '重来的这一次必须干净地收尾，不能带着上一次的残骸',
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'a launch that only had to wait out a short migration reports nothing',
    () async {
      // 迁移是一次事务，锁早晚会放。这里要的是"等得起"，而**退避的间隔**才是盖住
      // 锁的那一层：CI 实测，锁被握着时最先抛的是 `setup` 里的
      // `PRAGMA journal_mode = WAL`，那条不吃 `busy_timeout`、当场失败（探针因此几
      // 毫秒内连败六次）。所以每次重试之间必须真的等一会儿：50 ms 起、倍增封顶，六次
      // 累计超过一秒，才够到占锁方 150 ms 后的提交。断言只写最终状态——第几次成功是
      // 调度，不是契约。
      harness = await LocalTestDatabase.create('launch-retry');
      writeV6Cache(harness, rows: 3);
      final holder = raw.sqlite3.open(harness.file.path);
      addTearDown(holder.close);
      holder.execute('PRAGMA busy_timeout = 100');
      holder.execute('BEGIN IMMEDIATE');
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 150), () {
          holder.execute('COMMIT');
        }),
      );

      final launched = await harness.launchLikeTheApp(
        initialDelay: const Duration(milliseconds: 50),
      );
      expect(
        await harness.userVersion(),
        launched.schemaVersion,
        reason: '重试把一次暂时的占用变成了没人需要知道的一次等待',
      );
      expect(await harness.countRows('blog_cache'), 3);
      expect(launched, isA<AppDatabase>());
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}

/// What one opener sees when it reaches the file, as a sendable string.
///
/// Top-level because `Isolate.run` copies the closure: it may capture the path
/// and nothing else, so neither the harness nor a widget binding comes along.
Future<String> _openAndReport(String path) async {
  final db = AppDatabase.open(File(path));
  String report;
  try {
    report = await _within(
      _describe(db),
      ifLate: 'busy: gave up waiting for the write lock',
    );
  } on Object catch (error) {
    // A busy timeout is a legitimate answer for the loser of a migration race.
    // Anything else is a bug, and the report carries the text for the test.
    final text = error.toString();
    report = text.contains('locked') ? 'busy: $text' : 'error: $text';
  }
  // 关闭也必须有界：一次失败的 open 能把 drift 的 close 卡在没人在等的队列上，
  // 而那个 isolate 不结束、`Isolate.run` 就永不返回，父侧会跟着一起挂到最后只留
  // 一次作业超时。这里宁可带一句 "(close did not finish)" 回来。
  final closed = await _within(db.close().then((_) => true), ifLate: false);
  return closed ? report : '$report (close did not finish)';
}

/// Gives [work] a bound and answers [ifLate] instead of waiting forever.
Future<T> _within<T>(Future<T> work, {required T ifLate}) =>
    work.timeout(const Duration(seconds: 20), onTimeout: () => ifLate);

/// `ok v<版本> n<行数>`, read through the handle the caller just opened.
Future<String> _describe(AppDatabase db) async {
  final rows = await db
      .customSelect('SELECT title FROM blog_cache ORDER BY updated_at')
      .get();
  final stamped = await db.customSelect('PRAGMA user_version').getSingle();
  return 'ok v${stamped.read<int>('user_version')} n=${rows.length}';
}

int _int(raw.Database db, String sql) =>
    db.select(sql).single.values.first as int;

List<String> _names(raw.Database db) => db
    .select("SELECT name FROM sqlite_master WHERE type = 'table'")
    .map((row) => row.values.first as String)
    .toList();
