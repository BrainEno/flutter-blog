import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

/// Tables as release 16 left them, copied from the v6-v16 steps in
/// `app_database.dart`. They are written out here, not generated from the
/// current `onCreate`, so the fixture cannot drift into the new shape.
const _schemaV16 = [
  'CREATE TABLE blog_cache (id TEXT NOT NULL, content_locale TEXT NOT NULL '
      "DEFAULT 'zh-CN', article_id TEXT NOT NULL DEFAULT '', title TEXT NOT NULL, "
      'content TEXT NOT NULL, poster_id TEXT NOT NULL, image_url TEXT NOT NULL, '
      'tags TEXT NOT NULL, updated_at INTEGER NOT NULL, poster_name TEXT, '
      'poster_avatar TEXT, document_json TEXT, categories_json TEXT, '
      'PRIMARY KEY (id, content_locale))',
  'CREATE INDEX blog_cache_feed_order ON blog_cache(content_locale, '
      'updated_at DESC, id ASC)',
  'CREATE TABLE reading_history (user_id TEXT NOT NULL, blog_id TEXT NOT NULL, '
      "title TEXT NOT NULL, poster_name TEXT NOT NULL DEFAULT '', "
      "image_url TEXT NOT NULL DEFAULT '', read_at INTEGER NOT NULL, "
      'PRIMARY KEY (user_id, blog_id))',
  'CREATE INDEX reading_history_by_user ON reading_history(user_id, read_at DESC)',
  'CREATE TABLE account_drafts (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'backend TEXT NOT NULL, user_id TEXT NOT NULL, blog_id TEXT, '
      'title TEXT NOT NULL, content TEXT NOT NULL, tags TEXT NOT NULL, '
      'category_ids TEXT, updated_at INTEGER NOT NULL)',
  'CREATE UNIQUE INDEX account_drafts_new ON account_drafts(backend, user_id) '
      'WHERE blog_id IS NULL',
  'CREATE UNIQUE INDEX account_drafts_article ON account_drafts(backend, '
      'user_id, blog_id) WHERE blog_id IS NOT NULL',
  'CREATE TABLE publish_queue (id TEXT PRIMARY KEY, backend TEXT NOT NULL, '
      'user_id TEXT NOT NULL, idempotency_key TEXT NOT NULL, title TEXT NOT NULL, '
      'content TEXT NOT NULL, tags TEXT NOT NULL, cover_file TEXT, '
      'cover_mime TEXT, cover_url TEXT, '
      "kind TEXT NOT NULL DEFAULT 'create', target_id TEXT, locale TEXT, "
      'category_ids TEXT, state TEXT NOT NULL, '
      'attempts INTEGER NOT NULL DEFAULT 0, next_attempt_at INTEGER, '
      'last_error_code TEXT, created_at INTEGER NOT NULL, '
      'updated_at INTEGER NOT NULL)',
  'CREATE INDEX publish_queue_due ON publish_queue(backend, user_id, state, '
      'created_at)',
];

const _rowsV16 = [
  "INSERT INTO blog_cache (id, content_locale, article_id, title, content, "
      "poster_id, image_url, tags, updated_at, poster_name, categories_json) "
      "VALUES ('hello-world', 'en', 'uuid-1', 'Hello', 'Body text', 'p1', '', "
      "'[]', 1000, 'Ann', 'c1')",
  "INSERT INTO reading_history (user_id, blog_id, title, poster_name, "
      "image_url, read_at) VALUES ('user-1', 'hello-world', 'Hello', 'Ann', "
      "'', 2000)",
  "INSERT INTO account_drafts (backend, user_id, blog_id, title, content, "
      "tags, category_ids, updated_at) VALUES ('https://api.example', 'user-1', "
      "NULL, 'Draft', 'Draft body', '[]', NULL, 3000)",
  "INSERT INTO publish_queue (id, backend, user_id, idempotency_key, title, "
      "content, tags, kind, state, created_at, updated_at) VALUES ('q1', "
      "'https://api.example', 'user-1', 'key-1', 'Queued', 'Queued body', "
      "'[]', 'create', 'pending', 4000, 4000)",
];

/// A file as release 16 wrote it. Drift runs `setup` when it opens the file,
/// before it compares `user_version` with the schema and runs any upgrade.
AppDatabase _legacyDatabase(File file) => AppDatabase(
  NativeDatabase(
    file,
    setup: (db) {
      for (final sql in [..._schemaV16, ..._rowsV16]) {
        db.execute(sql);
      }
      db.execute('PRAGMA user_version = 16');
    },
  ),
);

int _onDiskVersion(File file) {
  final db = raw.sqlite3.open(file.path);
  try {
    return db.select('PRAGMA user_version').single['user_version'] as int;
  } finally {
    db.dispose();
  }
}

List<Map<String, Object?>> _rows(String sql, File file) {
  final db = raw.sqlite3.open(file.path);
  try {
    return [for (final row in db.select(sql)) Map.of(row)];
  } finally {
    db.dispose();
  }
}

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('belog_upgrade_');
    file = File('${dir.path}/belog.sqlite');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('a release-16 file upgrades to v23 with every row kept', () async {
    final db = _legacyDatabase(file);

    // Any query opens the file, and opening it runs the upgrade.
    final version = await db
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(version.read<int>('user_version'), 23);
    await db.close();

    // The cache keeps its values. Rows from before v17 are unattributed:
    // backend is '' and they are never read by a normal adapter. accessed_at
    // starts at updated_at, so eviction order is not invented.
    expect(
      _rows(
        'SELECT backend, id, content_locale, title, categories_json, '
        'accessed_at FROM blog_cache',
        file,
      ),
      [
        {
          'backend': '',
          'id': 'hello-world',
          'content_locale': 'en',
          'title': 'Hello',
          'categories_json': 'c1',
          'accessed_at': 1000,
        },
      ],
    );
    expect(
      _rows(
        'SELECT backend, user_id, blog_id, title, read_at, progress '
        'FROM reading_history',
        file,
      ),
      [
        {
          'backend': '',
          'user_id': 'user-1',
          'blog_id': 'hello-world',
          'title': 'Hello',
          'read_at': 2000,
          'progress': null,
        },
      ],
    );
    expect(
      _rows(
        'SELECT backend, title, content, expected_revision, summary '
        'FROM account_drafts',
        file,
      ),
      [
        {
          'backend': 'https://api.example',
          'title': 'Draft',
          'content': 'Draft body',
          'expected_revision': null,
          'summary': null,
        },
      ],
    );
    expect(
      _rows(
        'SELECT id, title, state, expected_revision, summary, publish '
        'FROM publish_queue',
        file,
      ),
      [
        {
          'id': 'q1',
          'title': 'Queued',
          'state': 'pending',
          'expected_revision': null,
          'summary': null,
          'publish': null,
        },
      ],
    );

    // The v23 tables and the indexes the code depends on.
    expect(
      _rows(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN "
        "('local_articles', 'local_article_autosaves') ORDER BY name",
        file,
      ).map((r) => r['name']),
      ['local_article_autosaves', 'local_articles'],
    );
    expect(
      _rows(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name IN "
        "('blog_cache_eviction', 'blog_cache_feed_order', "
        "'local_articles_updated', 'reading_history_by_user') ORDER BY name",
        file,
      ).map((r) => r['name']),
      [
        'blog_cache_eviction',
        'blog_cache_feed_order',
        'local_articles_updated',
        'reading_history_by_user',
      ],
    );
    expect(
      _rows('PRAGMA integrity_check', file).single['integrity_check'],
      'ok',
    );
  });

  test('reopening an upgraded file does not change it again', () async {
    final first = _legacyDatabase(file);
    await first.customSelect('SELECT 1').get();
    await first.close();
    expect(_onDiskVersion(file), 23);

    final again = AppDatabase(NativeDatabase(file));
    expect(await again.customSelect('SELECT 1').get(), isNotEmpty);
    await again.close();

    expect(_onDiskVersion(file), 23);
    expect(
      _rows('SELECT title FROM account_drafts', file).single['title'],
      'Draft',
    );
  });

  test('a v22 file gains the local tables and keeps its drafts', () async {
    // v23 only adds tables, so a v22 file is a v23 file without them.
    final seed = AppDatabase(NativeDatabase(file));
    await seed.customSelect('SELECT 1').get();
    await seed.close();
    final db = raw.sqlite3.open(file.path)
      ..execute('DROP TABLE local_article_autosaves')
      ..execute('DROP TABLE local_articles')
      ..execute(
        "INSERT INTO account_drafts (backend, user_id, blog_id, title, content, "
        "tags, updated_at) VALUES ('https://api.example', 'user-1', NULL, "
        "'Kept', 'Kept body', '[]', 5000)",
      )
      ..execute('PRAGMA user_version = 22');
    db.dispose();

    final upgraded = AppDatabase(NativeDatabase(file));
    await upgraded.customSelect('SELECT 1').get();
    await upgraded.close();

    expect(_onDiskVersion(file), 23);
    expect(
      _rows(
        "SELECT name FROM sqlite_master WHERE name = 'local_articles'",
        file,
      ),
      hasLength(1),
    );
    expect(
      _rows('SELECT title FROM account_drafts', file).map((r) => r['title']),
      ['Kept'],
    );
  });

  test(
    'a failed upgrade step rolls back: version and rows stay at release 16',
    () async {
      // Step 17 renames blog_cache to blog_cache_v16. That name is taken
      // here, so the rename fails after the feed index has been dropped.
      final db = AppDatabase(
        NativeDatabase(
          file,
          setup: (sqlite) {
            for (final sql in [
              ..._schemaV16,
              ..._rowsV16,
              'CREATE TABLE blog_cache_v16 (x INTEGER)',
            ]) {
              sqlite.execute(sql);
            }
            sqlite.execute('PRAGMA user_version = 16');
          },
        ),
      );

      await expectLater(db.customSelect('SELECT 1').get(), throwsA(anything));
      await db.close();

      expect(_onDiskVersion(file), 16);
      expect(
        _rows('SELECT title FROM blog_cache', file).single['title'],
        'Hello',
      );
      expect(
        _rows(
          "SELECT name FROM sqlite_master WHERE name = 'blog_cache_feed_order'",
          file,
        ),
        hasLength(1),
      );
      expect(
        _rows('SELECT title FROM account_drafts', file).single['title'],
        'Draft',
      );
    },
  );
}
