import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import '../../support/local_test_database.dart';

/// Migrations as the author's file actually experiences them: an old database,
/// a step that fails, a retry, and the wreckage of a build killed halfway
/// through.
///
/// `AppDatabase` hand-writes its schema changes, and several of them rename a
/// table, copy it and drop the original. Run to completion that is invisible;
/// interrupted in the middle it is the difference between "the offline library
/// is cold" and "my reading history is gone". These tests drive real files
/// through the real `MigrationStrategy` - no DDL text assertions - because the
/// property that matters (the file is either fully migrated or untouched) only
/// exists across a commit boundary.
void main() {
  /// A cache table in the shape v7 expected, with one row whose `id` cannot
  /// survive the copy: the new table declares `id TEXT NOT NULL`, so the v7
  /// `INSERT … SELECT` fails on real data rather than on a contrived hook.
  void writeV6CacheWithABadRow(LocalTestDatabase db) {
    db.writeRaw((raw) {
      raw.execute('PRAGMA user_version = 6');
      raw.execute(
        'CREATE TABLE blog_cache (id TEXT PRIMARY KEY, '
        "article_id TEXT NOT NULL DEFAULT '', title TEXT NOT NULL, "
        'content TEXT NOT NULL, poster_id TEXT NOT NULL, image_url TEXT NOT NULL, '
        'tags TEXT NOT NULL, updated_at INTEGER NOT NULL, poster_name TEXT, '
        'poster_avatar TEXT, document_json TEXT)',
      );
      raw.execute(
        "INSERT INTO blog_cache(id, article_id, title, content, poster_id, "
        "image_url, tags, updated_at) VALUES ('good', 'a1', '好文章', '正文', "
        "'author', '', '[]', 1700000000000000)",
      );
      raw.execute(
        "INSERT INTO blog_cache(id, article_id, title, content, poster_id, "
        "image_url, tags, updated_at) VALUES (NULL, 'a2', '旧行', '正文', "
        "'author', '', '[]', 1700000000000001)",
      );
    });
  }

  test(
    'a migration that fails leaves the file exactly as it was found',
    () async {
      final db = await LocalTestDatabase.create('atomic');
      writeV6CacheWithABadRow(db);
      expect(await db.userVersion(), 6);
      // The half-open handle is deliberately not closed: the failed migration is
      // the subject of the test, and the file is what it leaves behind.
      // Before the steps were wrapped in a transaction, the table had already
      // been renamed to `blog_cache_v6` at this point, so the next launch built
      // an empty cache and the stranded copy was read by no version of the app
      // ever again.
      await expectLater(db.open(), throwsA(anything));
      expect(
        await db.objectNames(),
        isNot(contains('blog_cache_v6')),
        reason: '重命名必须在失败时一起回滚，不能留下无主的旧表',
      );
      expect(
        await db.hasObject('blog_cache'),
        isTrue,
        reason: '原表必须还在，否则下一次启动只是把空表建回去',
      );
      expect(await db.countRows('blog_cache'), 2);
      expect(await db.userVersion(), 6);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a replay from a stale version number leaves a migrated file alone',
    () async {
      // A file can carry a current schema under an old number - that is what
      // the crash window this round closes used to leave behind. `from` is then
      // a number the file has long outgrown, and only the steps above it run:
      // from v6 that is v7 onward. v7 renamed the migrated cache, rebuilt it
      // through the pre-v7 column list and dropped the source - backend
      // scoping, summary, accessed_at and the revision counter all go with it -
      // and v8 then failed the open outright with `table publish_queue already
      // exists`. That throw is what the concurrent-opener test in
      // `test/concurrency/` reported on CI, and the rollback behind it is the
      // only reason the rows survived: the data was saved by the accident, not
      // by design. A number stuck below v3 adds `table reading_history already
      // exists` to the same list, which is why the guards are not limited to
      // the two steps this particular file happens to reach.
      //
      // Two layers close this, and this case cannot tell them apart:
      // `_skipMigration` recognises the current shape and repairs the number,
      // while the per-step guards make the same replay a no-op on their own.
      // That redundancy is the point - the second layer is what a step nobody
      // thought about leans on - and the case below isolates it.
      final db = await LocalTestDatabase.create('stale-replay');
      final migrated = await db.openLikeTheApp();
      await migrated.customStatement(
        "INSERT INTO blog_cache(backend, id, content_locale, title, content, "
        "poster_id, image_url, tags, updated_at, accessed_at, summary, "
        "article_revision) VALUES ('https://api.example.test', 'k1', 'zh-CN', "
        "'标题', '正文', 'author', '', '[]', 1, 2, '摘要', '17')",
      );
      await migrated.customStatement(
        "INSERT INTO reading_history(backend, user_id, blog_id, title, "
        "poster_name, image_url, read_at, progress) VALUES "
        "('https://api.example.test', 'u1', 'p1', '标题', '', '', 1, 0.75)",
      );
      await db.closeAll();

      db.writeRaw((raw) => raw.execute('PRAGMA user_version = 6'));
      final replayed = await db.openLikeTheApp();

      final cache = await replayed
          .customSelect(
            "SELECT summary, backend, article_revision, accessed_at "
            "FROM blog_cache WHERE id = 'k1'",
          )
          .get();
      expect(
        cache.single.read<String>('summary'),
        '摘要',
        reason: '重放不能把 v20 才加的列写成空——那等于删掉离线摘要',
      );
      expect(
        cache.single.read<String>('backend'),
        'https://api.example.test',
        reason: 'backend 归属一旦被重建抹掉，缓存就落进无主命名空间',
      );
      expect(cache.single.read<String>('article_revision'), '17');
      expect(cache.single.read<int>('accessed_at'), 2);

      final history = await replayed
          .customSelect(
            "SELECT progress FROM reading_history WHERE blog_id = 'p1'",
          )
          .get();
      expect(history.single.read<double>('progress'), 0.75);

      expect(
        await db.objectNames(),
        isNot(anyOf(contains('blog_cache_v6'), contains('blog_cache_v16'))),
        reason: '没有真的重建，才不会留下中途的副本表',
      );
      expect(await db.userVersion(), 23);
    },
    timeout: const Timeout(Duration(seconds: 40)),
  );

  test(
    'a stale number below the target still replays safely',
    () async {
      // 上一条例子只把号码退回、形状仍是最新，`_skipMigration` 一眼就认得出来，
      // 于是它证明不了逐步守卫。这一条把形状做成"比号码新、但比目标旧"：探针帮不上忙
      // （`local_articles` 不在，目标形状不成立），v7..v23 必须自己走完而不炸——
      // v7 认列、v8 认表，一个都不能少。这是构造
      // 形态——真实世界里它来自手工改号或旧构建的崩溃窗口——但它钉住的是那条不变式：
      // 任何一步都必须能对着已经有东西的库重跑。
      final db = await LocalTestDatabase.create('mid-replay');
      final migrated = await db.openLikeTheApp();
      await migrated.customStatement(
        "INSERT INTO blog_cache(backend, id, content_locale, title, content, "
        "poster_id, image_url, tags, updated_at, accessed_at) VALUES "
        "('https://api.example.test', 'k2', 'zh-CN', '标题', '正文', "
        "'author', '', '[]', 1, 2)",
      );
      await migrated.customStatement('DROP TABLE local_articles');
      await db.closeAll();

      db.writeRaw((raw) => raw.execute('PRAGMA user_version = 6'));
      final replayed = await db.openLikeTheApp();

      final cache = await replayed
          .customSelect(
            "SELECT title, content_locale FROM blog_cache WHERE id = 'k2'",
          )
          .get();
      expect(cache.single.read<String>('title'), '标题');
      expect(
        await db.objectNames(),
        contains('local_articles'),
        reason: '该跑的还是要跑：v23 发现表不在，就得把它建回来',
      );
      expect(
        await db.objectNames(),
        isNot(anyOf(contains('blog_cache_v6'), contains('blog_cache_v16'))),
        reason: '重放已经到位的步骤不该留下半成品表',
      );
      expect(await db.userVersion(), 23);
    },
    timeout: const Timeout(Duration(seconds: 40)),
  );

  test(
    'a build killed between the rename and the drop recovers the stranded table',
    () async {
      final db = await LocalTestDatabase.create('stranded-cache');
      db.writeRaw((raw) {
        raw.execute('PRAGMA user_version = 6');
        raw.execute(
          'CREATE TABLE blog_cache_v6 (id TEXT PRIMARY KEY, '
          "article_id TEXT NOT NULL DEFAULT '', title TEXT NOT NULL, "
          'content TEXT NOT NULL, poster_id TEXT NOT NULL, '
          'image_url TEXT NOT NULL, tags TEXT NOT NULL, '
          'updated_at INTEGER NOT NULL, poster_name TEXT, poster_avatar TEXT, '
          'document_json TEXT)',
        );
        raw.execute(
          "INSERT INTO blog_cache_v6(id, article_id, title, content, "
          "poster_id, image_url, tags, updated_at) VALUES ('kept', 'a1', "
          "'被留下的缓存', '正文', 'author', '', '[]', 1700000000000000)",
        );
      });
      final migrated = await db.open();
      final recovered = await migrated
          .customSelect(
            'SELECT title FROM blog_cache WHERE id = ?',
            variables: [Variable<String>('kept')],
          )
          .get();
      final recoveredTitles = [
        for (final row in recovered) row.read<String>('title'),
      ];
      expect(recoveredTitles, ['被留下的缓存'], reason: '重命名后的副本必须被搬回去');
      expect(await db.hasObject('blog_cache_v6'), isFalse);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a stranded reading history is recovered, because nothing can re-fetch it',
    () async {
      final db = await LocalTestDatabase.create('stranded-history');
      db.writeRaw((raw) {
        raw.execute('PRAGMA user_version = 16');
        raw.execute(
          'CREATE TABLE reading_history_v16 (user_id TEXT NOT NULL, '
          'blog_id TEXT NOT NULL, title TEXT NOT NULL, '
          "poster_name TEXT NOT NULL DEFAULT '', "
          "image_url TEXT NOT NULL DEFAULT '', read_at INTEGER NOT NULL, "
          'PRIMARY KEY (user_id, blog_id))',
        );
        raw.execute(
          "INSERT INTO reading_history_v16(user_id, blog_id, title, read_at) "
          "VALUES('user-a', 'article-1', '读到一半', 1700000000000000)",
        );
      });
      final migrated = await db.open();
      final rows = await migrated
          .customSelect(
            'SELECT backend, user_id, blog_id, title FROM reading_history',
          )
          .get();
      expect(rows, hasLength(1));
      expect(rows.single.read<String>('title'), '读到一半');
      expect(
        rows.single.read<String>('backend'),
        '',
        reason: '旧行没有归属，只能留在未归属命名空间里（v17 的既有约定）',
      );
      expect(await db.hasObject('reading_history_v16'), isFalse);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'v1 migrates all the way to the current schema without losing a row',
    () async {
      final db = await LocalTestDatabase.create('from-v1');
      db.writeRaw((raw) {
        raw.execute('PRAGMA user_version = 1');
        raw.execute(
          'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        raw.execute(
          'CREATE TABLE theme (id INTEGER PRIMARY KEY CHECK (id = 0), '
          'mode TEXT NOT NULL)',
        );
        raw.execute(
          'CREATE TABLE drafts (id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'blog_id TEXT, title TEXT NOT NULL, content TEXT NOT NULL, '
          'tags TEXT NOT NULL, updated_at INTEGER NOT NULL)',
        );
        raw.execute(
          'CREATE TABLE blog_cache (id TEXT PRIMARY KEY, title TEXT NOT NULL, '
          'content TEXT NOT NULL, poster_id TEXT NOT NULL, '
          'image_url TEXT NOT NULL, tags TEXT NOT NULL, '
          'updated_at INTEGER NOT NULL, poster_name TEXT, poster_avatar TEXT)',
        );
        raw.execute(
          "INSERT INTO blog_cache(id, title, content, poster_id, image_url, "
          "tags, updated_at) VALUES ('old-id', '旧文', '正文', 'author', '', "
          '\'["诗歌"]\', 1700000000000000)',
        );
        raw.execute(
          "INSERT INTO drafts(blog_id, title, content, tags, updated_at) "
          "VALUES('b1', '草稿', '正文', '[]', 1700000000000000)",
        );
      });
      final migrated = await db.open();
      expect(await db.userVersion(), migrated.schemaVersion);
      expect(await db.countRows('blog_cache'), 1);
      expect(await db.countRows('drafts'), 1);
      expect(await db.hasObject('local_articles'), isTrue);
      expect(await db.hasObject('local_article_autosaves'), isTrue);
      expect(
        await db.hasObject('structured_body_drafts'),
        isFalse,
        reason: 'v22 删掉的表不能被后面的步骤重新建出来',
      );
      // The Local library is usable straight after a long upgrade chain, with
      // the defaults the Dart model reads: revision starts at 0, and summary
      // and tags are never null. A row the migration produced that the model
      // could not read would throw in `list()` and take the whole library down.
      await migrated.customStatement(
        'INSERT INTO local_articles(id, title, body, created_at, updated_at) '
        "VALUES('local:seed', '升级后写的', '正文', 1, 2)",
      );
      final inserted = await migrated
          .customSelect("SELECT * FROM local_articles WHERE id = 'local:seed'")
          .getSingle();
      expect(inserted.read<String>('summary'), '');
      expect(inserted.read<String>('tags'), '[]');
      expect(inserted.read<int>('revision'), 0);
      expect(inserted.read<String?>('folder'), isNull);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    're-opening a migrated file re-runs nothing and changes nothing',
    () async {
      final db = await LocalTestDatabase.create('repeated');
      var migrated = await db.open();
      await migrated.customStatement(
        'INSERT INTO local_articles(id, title, body, summary, tags, folder, '
        "created_at, updated_at, revision) VALUES('local:x', 'T', 'B', '', "
        "'[]', NULL, 10, 11, 4)",
      );
      await migrated.customStatement(
        'INSERT INTO local_article_autosaves(article_id, title, body, '
        "base_revision, saved_at) VALUES('local:x', 'T2', 'B2', 4, 12)",
      );
      await db.closeAll();
      // A `user_version` lagging behind the schema is the case that used to
      // bite: the steps must be re-runnable, so the guarded create cannot throw
      // "table already exists" and lock the file behind a startup failure, and
      // the retry must not disturb the rows it finds.
      db.writeRaw((raw) => raw.execute('PRAGMA user_version = 22'));
      migrated = await db.open();
      final kept = await migrated
          .customSelect(
            "SELECT revision, title FROM local_articles WHERE id = 'local:x'",
          )
          .getSingle();
      expect(kept.read<int>('revision'), 4);
      expect(kept.read<String>('title'), 'T');
      expect(await db.countRows('local_article_autosaves'), 1);
      expect(await db.userVersion(), migrated.schemaVersion);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'the Local tables carry the indexes and defaults the store relies on',
    () async {
      final db = await LocalTestDatabase.create('schema-shape');
      final migrated = await db.open();
      final indexes = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND tbl_name = 'local_articles' ORDER BY name",
          )
          .get();
      expect(
        indexes.map((row) => row.read<String>('name')),
        containsAll(<String>[
          'local_articles_updated',
          'local_articles_folder',
        ]),
        reason: '列表按 updated_at DESC, id ASC 取一页，缺索引就是全表扫描',
      );
      // The Local tables name no account, and that is the design: the library
      // is a property of the device, not of whoever is signed in. Naming the
      // absence here is what stops a future "make it consistent with
      // blog_cache" change from quietly adding a scope column that would
      // strand every article on the next sign-in.
      final articleColumns = await migrated
          .customSelect('PRAGMA table_info(local_articles)')
          .get();
      final articleNames = articleColumns
          .map((row) => row.read<String>('name'))
          .toSet();
      expect(articleNames, {
        'id',
        'title',
        'body',
        'summary',
        'tags',
        'folder',
        'created_at',
        'updated_at',
        'revision',
      });
      expect(
        articleNames.intersection({'backend', 'user_id', 'account'}),
        isEmpty,
      );
      final columns = await migrated
          .customSelect('PRAGMA table_info(local_article_autosaves)')
          .get();
      expect(columns.map((row) => row.read<String>('name')), [
        'article_id',
        'title',
        'body',
        'base_revision',
        'saved_at',
      ]);
      final notNull = {
        for (final row in columns)
          row.read<String>('name'): row.read<int>('notnull') == 1,
      };
      final primaryKey = {
        for (final row in columns)
          row.read<String>('name'): row.read<int>('pk'),
      };
      // SQLite 的历史包袱：只有 `INTEGER PRIMARY KEY` 顺带 NOT NULL，TEXT 主键列在
      // table_info 里 notnull 就是 0。因此这里断言「主键标记 + 唯一性本身」（下面那条
      // 重复插入必须失败）与其余列的 NOT NULL，不去断言一个 SQLite 本来就不给的约束。
      expect(primaryKey['article_id'], 1, reason: '一篇文章只能有一份缓冲区');
      expect(notNull['title'], isTrue);
      expect(notNull['body'], isTrue);
      expect(
        notNull['base_revision'],
        isTrue,
        reason: '缓冲区必须能说出它改自哪一版，否则无法判断是否新鲜',
      );
      expect(notNull['saved_at'], isTrue);
      // One buffer per article, enforced by the primary key: the editor writes
      // it on every save cycle, and two rows would make "restore the pending
      // text" a matter of which one SQLite happens to return.
      await migrated.customStatement(
        'INSERT INTO local_article_autosaves(article_id, title, body, '
        "base_revision, saved_at) VALUES('local:y', 'a', 'b', 0, 1)",
      );
      // 包一层 async：`customStatement` 若在建语句阶段就同步抛错，直接把它交给
      // expectLater 会让用例带着裸异常失败，而不是报「本该冲突却没有」。
      Future<void> duplicate() async => migrated.customStatement(
        'INSERT INTO local_article_autosaves(article_id, title, body, '
        "base_revision, saved_at) VALUES('local:y', 'c', 'd', 1, 2)",
      );
      await expectLater(duplicate(), throwsA(anything));
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
