import 'package:belog/core/l10n/content_locale.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/storage/backend_key.dart';
import 'package:belog/features/blog/data/datasources/sqlite_blog_cache.dart';
import 'package:belog/features/blog/data/datasources/sqlite_reading_history_store.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 11, 29, 8);
const _articleId = 'local:0123456789abcdef';

void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore local;
  final apiBaseUrl = Uri.parse('https://api.example.invalid');
  final backend = backendKeyOf(apiBaseUrl);

  Future<int> countRows(String table) async {
    final row = await database
        .customSelect('SELECT COUNT(*) AS n FROM $table')
        .getSingle();
    return row.read<int>('n');
  }

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    local = SqliteLocalArticleStore(database);
    await local.create(
      LocalArticle(
        id: _articleId,
        title: 'Mine',
        body: 'Kept',
        createdAt: _t0,
        updatedAt: _t0,
      ),
    );
    await local.putAutosave(
      LocalAutosave(
        articleId: _articleId,
        title: 'Mine',
        body: 'typed',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    // One row per account-scoped table, owned by user-1 on this backend.
    await database.customStatement(
      'INSERT INTO reading_history (backend, user_id, blog_id, title, '
      'poster_name, image_url, read_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [backend, 'user-1', 'post', 'Post', '', '', 1],
    );
    await database.customStatement(
      'INSERT INTO blog_cache (backend, id, content_locale, article_id, '
      'title, content, poster_id, image_url, tags, updated_at, accessed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        backend,
        'post',
        ContentLocale.instance.tag,
        '',
        'Post',
        'c',
        'p',
        '',
        '[]',
        1,
        1,
      ],
    );
  });

  tearDown(() async {
    await database.close();
  });

  test('signing out clears the account cache but keeps local work', () async {
    await SqliteReadingHistoryStore(
      database,
      apiBaseUrl: apiBaseUrl,
    ).clear(userId: 'user-1');
    await SqliteBlogCache(
      database,
      apiBaseUrl: apiBaseUrl,
    ).clearOfflineLibrary();

    expect(await countRows('reading_history'), 0);
    expect(await countRows('blog_cache'), 0);

    final kept = await local.get(_articleId);
    expect(kept?.body, 'Kept');
    expect((await local.getAutosave(_articleId))?.body, 'typed');
  });

  test(
    'clearing one account leaves another account on the same backend',
    () async {
      await SqliteReadingHistoryStore(
        database,
        apiBaseUrl: apiBaseUrl,
      ).clear(userId: 'user-2');

      expect(await countRows('reading_history'), 1);
      expect(await local.get(_articleId), isNotNull);
    },
  );
}
