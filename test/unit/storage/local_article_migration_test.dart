import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as raw;
import 'package:flutter_test/flutter_test.dart';

/// The v22 → v23 step: the local library's table appears, and nothing else
/// moves.
///
/// A real database on a person's phone is what has to survive this, so the test
/// starts from a populated store and drops the table again to stand in for a
/// build that predates it - rather than asserting on DDL text.
void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-local-migrate-');
    file = File('${dir.path}/migrate.sqlite');
  });

  tearDown(() async {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<List<String>> names(AppDatabase db, String type) async {
    final rows = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = ? ORDER BY name",
          variables: [Variable<String>(type)],
        )
        .get();
    return rows.map((row) => row.read<String>('name')).toList();
  }

  Future<List<String>> columns(AppDatabase db) async {
    final rows = await db
        .customSelect('PRAGMA table_info(local_articles)')
        .get();
    return rows.map((row) => row.read<String>('name')).toList();
  }

  test('a v22 store gains local_articles and keeps every other row', () async {
    var db = AppDatabase(NativeDatabase(file));
    // Populate the neighbouring tables the way the app does, then pretend this
    // database predates the local library.
    await db.customStatement(
      "INSERT INTO blog_cache (backend, id, content_locale, article_id, title, "
      "content, poster_id, image_url, tags, updated_at) VALUES "
      "('https://api.example.invalid', 'cached', 'zh-CN', '', '缓存文章', '正文', "
      "'author', '', '[]', 1700000000000000)",
    );
    await db.customStatement(
      "INSERT INTO local_articles (id, title, content, tags, is_draft, "
      "created_at, updated_at, revision) VALUES "
      "('local-1', '我的文章', '写了一半', '[]', 1, 1700000000000000, "
      "1700000000000001, 2)",
    );
    await db.close();

    final legacy = raw.sqlite3.open(file.path);
    legacy.execute('DROP TABLE local_articles');
    legacy.execute('PRAGMA user_version = 22');
    legacy.close();

    db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    await db.customSelect('SELECT 1').get();

    expect(await names(db, 'table'), contains('local_articles'));
    expect(
      await names(db, 'index'),
      containsAll(<String>['local_articles_order', 'local_articles_drafts']),
    );
    expect(
      await db
          .customSelect('PRAGMA user_version')
          .get()
          .then((rows) => rows.single.read<int>('user_version')),
      23,
    );
    expect(
      await db
          .customSelect('SELECT COUNT(*) AS n FROM blog_cache')
          .getSingle()
          .read<int>('n'),
      1,
      reason: '迁移不得动别人的行',
    );
  });

  test('the v23 step is guarded: an existing table is never rebuilt', () async {
    var db = AppDatabase(NativeDatabase(file));
    await db.customStatement(
      "INSERT INTO local_articles (id, title, content, tags, is_draft, "
      "created_at, updated_at, revision) VALUES "
      "('keep-me', '重启前后都在', '正文', '[]', 1, 1, 1, 1)",
    );
    await db.close();

    // The version marker alone is behind (an interrupted upgrade): reopening
    // must not recreate - and so must not wipe - what is already stored.
    final legacy = raw.sqlite3.open(file.path);
    legacy.execute('PRAGMA user_version = 22');
    legacy.close();

    db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);

    final titles = await db
        .customSelect('SELECT title FROM local_articles WHERE id = ?')
        .get();
    expect(
      titles.map((row) => row.read<String>('title')),
      ['重启前后都在'],
      reason: '升级被打断时重建表会把人写过的东西清掉',
    );
    expect(
      await db
          .customSelect('SELECT COUNT(*) AS n FROM local_articles')
          .getSingle()
          .read<int>('n'),
      1,
    );
  });

  test('a local row is not a cache row: no backend or locale column', () async {
    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    await db.customSelect('SELECT 1').get();

    // docs/adr/0002: the table is the namespace. A `backend` column here would
    // repoint a device's own writing at whatever API origin it happens to be
    // configured with, which is the opposite of what the local source means.
    expect(
      await columns(db),
      [
        'id',
        'title',
        'content',
        'tags',
        'is_draft',
        'created_at',
        'updated_at',
        'revision',
      ],
    );
  });
}
