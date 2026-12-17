import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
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
    'a number that lies about the shape fails the open and changes nothing',
    () async {
      // 号码比形状落后（v23 的形状、user_version 还写着 6）是本轮之前那个崩溃窗口
      // 能留下的状态。这里的期望值不是"能修好"，而是"响，且不带走任何东西"：
      // 重放到 v7 会照 main 的语义重建缓存表，紧接着 v8 的裸
      // `CREATE TABLE publish_queue` 抛 `already exists`，整条事务回滚——那一步
      // 的抛错正是 rows 与 v17..v21 的列值还能留下的原因。
      //
      // 为什么不把每一步都改成认形状：那样这个文件能悄悄打开，代价是真·老文件的
      // 迁移语义也一起变了（`test/unit/storage/sqlite_feed_paging_test.dart` 就
      // 依赖 v7/v17 重建把行归到无主命名空间），而"号码撒谎"这件事没有任何版本
      // 检查能*识别*——它只发生在旧构建留下的文件上，本轮已经把这个窗口关掉。
      // 两个被否决的修法记在 ADR 0006。
      final db = await LocalTestDatabase.create('stale-stamp');
      final migrated = await db.openLikeTheApp();
      await migrated.customStatement(
        "INSERT INTO blog_cache(backend, id, content_locale, title, content, "
        "poster_id, image_url, tags, updated_at, accessed_at, summary, "
        "article_revision) VALUES ('https://api.example.test', 'k1', 'zh-CN', "
        "'标题', '正文', 'author', '', '[]', 1, 2, '摘要', '17')",
      );
      await db.closeAll();
      db.writeRaw((raw) => raw.execute('PRAGMA user_version = 6'));

      Object? failure;
      try {
        await db.openLikeTheApp();
      } on Object catch (error) {
        failure = error;
      }
      expect(failure, isNotNull, reason: '对着已经迁移好的库重放必须响，不能当成成功');
      expect(
        failure.toString(),
        contains('already exists'),
        reason: '要看见的是"这一步做不下去"，实际：$failure',
      );
      // 回滚把一切都留在原处：号码没被改写，列没被抹掉，中途的副本表不存在。
      expect(await db.userVersion(), 6, reason: '失败的迁移不许把版本号推上去');
      final survivors = await db.columnNames('blog_cache');
      for (final column in [
        'backend',
        'summary',
        'accessed_at',
        'article_revision',
      ]) {
        expect(
          survivors,
          contains(column),
          reason: 'v7 的改名-重建-删源必须整体回滚，$column 不能不见',
        );
      }
      expect(
        await db.objectNames(),
        isNot(anyOf(contains('blog_cache_v6'), contains('blog_cache_v16'))),
        reason: '回滚不能留下任何一份改名后的残骸',
      );
      expect(await db.countRows('blog_cache'), 1);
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
    'a row written before the authored date keeps its text and gains no date',
    () async {
      // v26 adds `authored_at`, and the claim being tested is the one that
      // matters to an author: an article that was written before the app kept a
      // date of its own must come back with **no** date, not with the day of the
      // upgrade. Filling it in would put a publication date in a Notion table
      // that nobody authored, which is the exact failure the field split exists
      // to prevent (`local_article.dart` on why `updated_at` may not stand in).
      final db = await LocalTestDatabase.create('authored-at');
      var migrated = await db.open();
      await migrated.customStatement(
        'INSERT INTO local_articles(id, title, body, summary, tags, folder, '
        "created_at, updated_at, revision) VALUES('local:v25', '升级前的文章', "
        "'正文', '', '[]', NULL, 10, 11, 3)",
      );
      await db.closeAll();
      // A file at v25: the column is added to a row that never had one.
      db.writeRaw((raw) => raw.execute('PRAGMA user_version = 25'));
      migrated = await db.open();
      final kept = await migrated
          .customSelect(
            "SELECT * FROM local_articles WHERE id = 'local:v25'",
          )
          .getSingle();
      expect(kept.read<String>('title'), '升级前的文章');
      expect(kept.read<int>('revision'), 3);
      expect(
        kept.data['authored_at'],
        isNull,
        reason: '可空列必须为空，不能是 0（那是 1970 年，会被读成一个日期）',
      );
      // And the store that reads it agrees: no date, not a guessed one.
      final article = await SqliteLocalArticleStore(migrated).get('local:v25');
      expect(article, isNotNull);
      expect(article!.authoredAt, isNull);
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
        'authored_at',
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
