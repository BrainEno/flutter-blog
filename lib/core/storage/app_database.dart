import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// The single SQLite store: tables, migrations and primitive row access.
///
/// Isar is gone since #107 retired the one-time importer; nothing in the app
/// depends on an unmaintained database engine any more.
class AppDatabase extends GeneratedDatabase {
  AppDatabase(super.executor);

  factory AppDatabase.open(File file) => AppDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (database) {
        // Per-connection busy timeout must be set before migrations begin.
        database.execute('PRAGMA busy_timeout = 5000');
        database.execute('PRAGMA journal_mode = WAL');
      },
    ),
  );

  @override
  int get schemaVersion => 23;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await customStatement(
        'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      await customStatement(
        'CREATE TABLE theme (id INTEGER PRIMARY KEY CHECK (id = 0), mode TEXT NOT NULL)',
      );
      await customStatement(
        'CREATE TABLE drafts (id INTEGER PRIMARY KEY AUTOINCREMENT, blog_id TEXT, title TEXT NOT NULL, content TEXT NOT NULL, tags TEXT NOT NULL, updated_at INTEGER NOT NULL)',
      );
      await customStatement('CREATE INDEX drafts_blog_id ON drafts(blog_id)');
      await _createAccountDrafts();
      await _createScopedBlogCache();
      await _createScopedBlogCacheIndexes();
      await _createScopedReadingHistory();
      await _createPublishQueue();
      await _createLocalArticles();
      await _createLocalArticleLinks();
      await _createContentSourceChoice();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // v2 adds the no-wave server article id. Existing rows keep their
        // Supabase-era identifiers (their `id` no longer resolves on the
        // new backend, but the rows stay readable as offline history).
        await customStatement(
          'ALTER TABLE blog_cache ADD COLUMN article_id TEXT NOT NULL DEFAULT \'\'',
        );
      }
      if (from < 3) {
        // v3 adds the device-local reading history (issue #22). Pure
        // addition: no existing table is touched.
        await _createReadingHistory();
      }
      if (from < 4) {
        // v4 added only an index. The v7 step below rebuilds the table and
        // recreates the index over the new (id, content_locale) key, and a
        // pre-v7 table has no `content_locale` column to index yet, so there
        // is nothing to do here.
      }
      if (from < 5) {
        // Earlier no-wave cache rows already flattened the document, so we
        // cannot know whether formatting or images were lost. Mark them as
        // potentially incomplete until refreshed, without changing content.
        // Pre-no-wave/Isar rows without a server article id remain Markdown.
        await customStatement(
          'ALTER TABLE blog_cache ADD COLUMN document_json TEXT',
        );
        await customStatement(
          '''UPDATE blog_cache SET document_json = '{"version":null,"blocks":[]}' WHERE length(article_id) > 0''',
        );
      }
      if (from < 6) {
        // Pre-v6 drafts have no provable owner. Keep the old table intact,
        // but never read or assign those rows as any signed-in user's drafts.
        await _createAccountDrafts();
      }
      if (from < 7) {
        // v7 makes the content language part of the cache identity (#108):
        // one slug can be cached in Chinese and in English, and a row written
        // for one language must never be served for the other. Every earlier
        // build requested zh-CN, so existing rows are Chinese.
        if (await _tableExists('blog_cache')) {
          await customStatement(
            'ALTER TABLE blog_cache RENAME TO blog_cache_v6',
          );
          await _createBlogCache();
          await customStatement(
            'INSERT INTO blog_cache (id, article_id, title, content, poster_id, '
            'image_url, tags, updated_at, poster_name, poster_avatar, '
            'document_json, content_locale) '
            'SELECT id, article_id, title, content, poster_id, image_url, tags, '
            'updated_at, poster_name, poster_avatar, document_json, \'zh-CN\' '
            'FROM blog_cache_v6',
          );
          await customStatement('DROP TABLE blog_cache_v6');
        } else {
          // A database that never held a cache still has to leave this step
          // with the v7 table: the app reads it unconditionally afterwards.
          await _createBlogCache();
        }
        await _createBlogCacheFeedIndex();
      }
      if (from < 8) {
        // v8 adds the publish queue (issue #23): the durable record of a
        // publish the server has not accepted yet. Pure addition - no existing
        // table is touched, and an empty queue behaves exactly like before.
        await _createPublishQueue();
      }
      if (from < 9) {
        // v9 remembers the cover a queued send already uploaded, so a retry
        // reuses that URL instead of sending the bytes again and leaving an
        // unreferenced asset behind. Existing rows get NULL, which reads as
        // "not uploaded yet" - exactly what v8 did on every attempt.
        //
        // Both checks matter: a database older than v8 got the table from the
        // step above, already in its v9 shape, and must not be altered again.
        if (!await _tableExists('publish_queue')) {
          await _createPublishQueue();
        } else if (!await _columnExists('publish_queue', 'cover_url')) {
          await customStatement(
            'ALTER TABLE publish_queue ADD COLUMN cover_url TEXT',
          );
        }
      }
      if (from < 10) {
        // v10 lets the queue carry edits of published articles, not just new
        // ones: `kind` says which, `target_id` is the article an edit updates.
        // Existing rows are creates, which is what they were.
        if (!await _tableExists('publish_queue')) {
          await _createPublishQueue();
        } else {
          if (!await _columnExists('publish_queue', 'kind')) {
            await customStatement(
              "ALTER TABLE publish_queue ADD COLUMN kind TEXT NOT NULL "
              "DEFAULT 'create'",
            );
          }
          if (!await _columnExists('publish_queue', 'target_id')) {
            await customStatement(
              'ALTER TABLE publish_queue ADD COLUMN target_id TEXT',
            );
          }
        }
      }
      if (from < 11) {
        // v11 records the language edition a queued edit writes. An article id
        // is a work, and `(id, locale)` is one translation of it, so a replay
        // without the edition would rewrite whichever language the app
        // displayed at retry time. Existing rows get NULL, which reads as
        // "use the content language in effect" - exactly what v10 did.
        if (!await _tableExists('publish_queue')) {
          await _createPublishQueue();
        } else if (!await _columnExists('publish_queue', 'locale')) {
          await customStatement(
            'ALTER TABLE publish_queue ADD COLUMN locale TEXT',
          );
        }
      }
      if (from < 12) {
        // v12 records the category an author picked in the editor. Categories
        // are editorial structure (ADR 0016), so the app can only choose among
        // existing ones - and it has to remember the choice across a draft, an
        // offline queue entry and a relaunch, or a queued publish arrives
        // without it. NULL means "the author never touched the picker", which
        // is not the same as "no category": the write omits the field and the
        // server keeps whatever the article already had.
        if (!await _tableExists('account_drafts')) {
          await _createAccountDrafts();
        } else if (!await _columnExists('account_drafts', 'category_ids')) {
          await customStatement(
            'ALTER TABLE account_drafts ADD COLUMN category_ids TEXT',
          );
        }
        if (!await _tableExists('publish_queue')) {
          await _createPublishQueue();
        } else if (!await _columnExists('publish_queue', 'category_ids')) {
          await customStatement(
            'ALTER TABLE publish_queue ADD COLUMN category_ids TEXT',
          );
        }
      }
      if (from < 13) {
        // v13 keeps the categories an article was filed under, with the names
        // the server rendered for this edition. They used to be dropped at the
        // cache boundary, so an offline article showed its tags and author but
        // not where it sits. NULL means the row predates this column: no chip
        // is drawn rather than an empty one that would claim "none".
        if (!await _tableExists('blog_cache')) {
          await _createBlogCache();
          await _createBlogCacheFeedIndex();
        } else if (!await _columnExists('blog_cache', 'categories_json')) {
          await customStatement(
            'ALTER TABLE blog_cache ADD COLUMN categories_json TEXT',
          );
        }
      }
      // v14-v16 created and extended `structured_body_drafts`, the recovery
      // store of the local block editor. That editor is gone and v22 drops
      // the table, so an older database skips those steps entirely.
      if (from < 17) {
        // Rebuild both tables atomically so a failed copy never strands data
        // in a temporary table with a partially upgraded schema.
        await transaction(_scopeUnattributedCacheAndHistory);
      }
      if (from < 18) {
        // no-wave's optimistic-concurrency counter is a decimal int64 string.
        // It must stay TEXT all the way through SQLite: a numeric affinity or
        // a Dart number conversion could round a valid server value. NULL is
        // intentionally an old/unknown source and causes authoring to fail
        // closed, never an unguarded PUT.
        if (!await _tableExists('blog_cache')) {
          await _createScopedBlogCache();
          await _createScopedBlogCacheIndexes();
        } else if (!await _columnExists('blog_cache', 'article_revision')) {
          await customStatement(
            'ALTER TABLE blog_cache ADD COLUMN article_revision TEXT',
          );
        }
        if (!await _tableExists('account_drafts')) {
          await _createAccountDrafts();
        } else if (!await _columnExists(
          'account_drafts',
          'expected_revision',
        )) {
          await customStatement(
            'ALTER TABLE account_drafts ADD COLUMN expected_revision TEXT',
          );
        }
        if (!await _tableExists('publish_queue')) {
          await _createPublishQueue();
        } else if (!await _columnExists('publish_queue', 'expected_revision')) {
          await customStatement(
            'ALTER TABLE publish_queue ADD COLUMN expected_revision TEXT',
          );
        }
      }
      if (from < 19) {
        // Where the reader left each article, as a share of its text. NULL
        // is "never measured" - an old row, or an article too short to
        // scroll - and the reader then simply opens at the top.
        if (!await _tableExists('reading_history')) {
          await _createScopedReadingHistory();
        } else if (!await _columnExists('reading_history', 'progress')) {
          await customStatement(
            'ALTER TABLE reading_history ADD COLUMN progress REAL',
          );
        }
      }
      if (from < 20) {
        // The summary the server sent, so an offline feed shows the same
        // excerpt under each title as the live one. NULL is a row cached
        // before this column: the list then cuts one from the body.
        if (!await _tableExists('blog_cache')) {
          await _createScopedBlogCache();
          await _createScopedBlogCacheIndexes();
        } else if (!await _columnExists('blog_cache', 'summary')) {
          await customStatement(
            'ALTER TABLE blog_cache ADD COLUMN summary TEXT',
          );
        }
      }
      if (from < 21) {
        // The author's own summary travels with a draft and a queued send,
        // and a queued send remembers whether it publishes or only stores a
        // private draft. NULL summary is "left as it was" (the server keeps
        // or writes one); NULL publish is a row queued before drafts could be
        // sent, and those always published.
        if (!await _tableExists('account_drafts')) {
          await _createAccountDrafts();
        } else if (!await _columnExists('account_drafts', 'summary')) {
          await customStatement(
            'ALTER TABLE account_drafts ADD COLUMN summary TEXT',
          );
        }
        if (!await _tableExists('publish_queue')) {
          await _createPublishQueue();
        } else {
          if (!await _columnExists('publish_queue', 'summary')) {
            await customStatement(
              'ALTER TABLE publish_queue ADD COLUMN summary TEXT',
            );
          }
          if (!await _columnExists('publish_queue', 'publish')) {
            await customStatement(
              'ALTER TABLE publish_queue ADD COLUMN publish INTEGER',
            );
          }
        }
      }
      if (from < 22) {
        // The local block editor and its recovery store were removed: the
        // app has had no screen that reads `structured_body_drafts` since the
        // traditional editor replaced it, so its rows are dropped rather than
        // kept unreadable. Plain drafts, account drafts and the publish queue
        // are separate tables and are untouched.
        await customStatement('DROP TABLE IF EXISTS structured_body_drafts');
      }
      if (from < 23) {
        // v23 makes the device a content source of its own (ADR 0017). Three
        // new tables, no existing row touched: `local_articles` holds the
        // articles written here, `local_article_links` remembers where a copy
        // of an article was published so a second publish updates that copy
        // instead of creating a duplicate, and `content_source_choice` keeps
        // the source the author last used. A database that never gets one of
        // them is created by the helper as well, so a fresh install and an
        // upgraded one end up identical.
        await _createLocalArticles();
        await _createLocalArticleLinks();
        await _createContentSourceChoice();
      }
    },
  );

  Future<bool> _tableExists(String table) async {
    final rows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      variables: [Variable.withString(table)],
    ).get();
    return rows.isNotEmpty;
  }

  Future<bool> _columnExists(String table, String column) async {
    final rows = await customSelect('PRAGMA table_info($table)').get();
    return rows.any((row) => row.read<String>('name') == column);
  }

  /// New drafts are separate from the unattributed legacy table. Partial
  /// unique indexes include the null new-article key as well as article ids.
  Future<void> _createAccountDrafts() async {
    await customStatement(
      'CREATE TABLE account_drafts ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, backend TEXT NOT NULL, '
      'user_id TEXT NOT NULL, blog_id TEXT, title TEXT NOT NULL, '
      'content TEXT NOT NULL, tags TEXT NOT NULL, category_ids TEXT, '
      'expected_revision TEXT, summary TEXT, updated_at INTEGER NOT NULL)',
    );
    await customStatement(
      'CREATE UNIQUE INDEX account_drafts_new '
      'ON account_drafts(backend, user_id) WHERE blog_id IS NULL',
    );
    await customStatement(
      'CREATE UNIQUE INDEX account_drafts_article '
      'ON account_drafts(backend, user_id, blog_id) WHERE blog_id IS NOT NULL',
    );
  }

  /// Publishes waiting for the server (issue #23).
  ///
  /// `backend` and `user_id` fence an entry to the API origin and the account
  /// that queued it; `idempotency_key` is sent on every attempt so a retry
  /// replays the article the server may already have created. `cover_file` is
  /// a file name inside the app's own `publish_queue/` directory, never the
  /// picker's temporary path; `cover_url` is where an earlier attempt uploaded
  /// those bytes, so a retry reuses the asset instead of uploading it again.
  /// `kind` separates a new article from an edit of an existing one, whose
  /// public id is `target_id`; `locale` is the language edition an edit
  /// writes, so a retry cannot rewrite a different translation.
  Future<void> _createPublishQueue() async {
    await customStatement(
      'CREATE TABLE publish_queue ('
      'id TEXT PRIMARY KEY, backend TEXT NOT NULL, user_id TEXT NOT NULL, '
      'idempotency_key TEXT NOT NULL, title TEXT NOT NULL, '
      'content TEXT NOT NULL, tags TEXT NOT NULL, cover_file TEXT, '
      'cover_mime TEXT, cover_url TEXT, '
      "kind TEXT NOT NULL DEFAULT 'create', target_id TEXT, locale TEXT, "
      'category_ids TEXT, expected_revision TEXT, summary TEXT, '
      'publish INTEGER, state TEXT NOT NULL, '
      'attempts INTEGER NOT NULL DEFAULT 0, next_attempt_at INTEGER, '
      'last_error_code TEXT, '
      'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)',
    );
    await customStatement(
      'CREATE INDEX publish_queue_due '
      'ON publish_queue(backend, user_id, state, created_at)',
    );
  }

  /// The offline blog cache. `id` is the article's public slug on the
  /// no-wave backend; `article_id` is the server UUID needed for writes;
  /// `content_locale` is the language the body was fetched in, and is part of
  /// the key so both languages can be cached side by side (#108).
  Future<void> _createBlogCache() => customStatement(
    'CREATE TABLE blog_cache (id TEXT NOT NULL, content_locale TEXT NOT NULL DEFAULT \'zh-CN\', article_id TEXT NOT NULL DEFAULT \'\', title TEXT NOT NULL, content TEXT NOT NULL, poster_id TEXT NOT NULL, image_url TEXT NOT NULL, tags TEXT NOT NULL, updated_at INTEGER NOT NULL, poster_name TEXT, poster_avatar TEXT, document_json TEXT, categories_json TEXT, PRIMARY KEY (id, content_locale))',
  );

  /// Supports stable, per-language feed pagination without sorting all cached
  /// article bodies.
  Future<void> _createBlogCacheFeedIndex() => customStatement(
    'CREATE INDEX blog_cache_feed_order ON blog_cache(content_locale, updated_at DESC, id ASC)',
  );

  /// Device-local reading history (issue #22), scoped per signed-in
  /// account. `blog_id` is the article's public slug; the display fields
  /// are snapshots taken at read time so the list stays presentable even
  /// after the article is no longer present in the local blog cache.
  Future<void> _createReadingHistory() async {
    await customStatement(
      'CREATE TABLE reading_history ('
      'user_id TEXT NOT NULL, blog_id TEXT NOT NULL, title TEXT NOT NULL, '
      'poster_name TEXT NOT NULL DEFAULT \'\', image_url TEXT NOT NULL DEFAULT \'\', '
      'read_at INTEGER NOT NULL, PRIMARY KEY (user_id, blog_id))',
    );
    await customStatement(
      'CREATE INDEX reading_history_by_user ON reading_history(user_id, read_at DESC)',
    );
  }

  /// v17 keeps old rows in an unattributed namespace, never guessing which
  /// backend produced them. They remain on disk, but normal adapters require
  /// a nonempty origin and cannot read or evict them. A later version may
  /// offer an explicit recovery flow without silently assigning ownership.
  Future<void> _scopeUnattributedCacheAndHistory() async {
    if (!await _tableExists('blog_cache')) {
      await _createScopedBlogCache();
      await _createScopedBlogCacheIndexes();
    } else if (!await _columnExists('blog_cache', 'backend')) {
      await customStatement('DROP INDEX IF EXISTS blog_cache_feed_order');
      await customStatement('ALTER TABLE blog_cache RENAME TO blog_cache_v16');
      await _createScopedBlogCache();
      await customStatement(
        "INSERT INTO blog_cache (backend, id, content_locale, article_id, title, content, "
        "poster_id, image_url, tags, updated_at, poster_name, poster_avatar, "
        "document_json, categories_json, accessed_at) "
        "SELECT '', id, content_locale, article_id, title, content, poster_id, "
        "image_url, tags, updated_at, poster_name, poster_avatar, document_json, "
        "categories_json, updated_at FROM blog_cache_v16",
      );
      await customStatement('DROP TABLE blog_cache_v16');
      await _createScopedBlogCacheIndexes();
    }
    if (!await _tableExists('reading_history')) {
      await _createScopedReadingHistory();
    } else if (!await _columnExists('reading_history', 'backend')) {
      await customStatement('DROP INDEX IF EXISTS reading_history_by_user');
      await customStatement(
        'ALTER TABLE reading_history RENAME TO reading_history_v16',
      );
      await _createScopedReadingHistory();
      await customStatement(
        "INSERT INTO reading_history(backend,user_id,blog_id,title,poster_name,image_url,read_at) "
        "SELECT '',user_id,blog_id,title,poster_name,image_url,read_at FROM reading_history_v16",
      );
      await customStatement('DROP TABLE reading_history_v16');
    }
  }

  Future<void> _createScopedBlogCache() => customStatement(
    "CREATE TABLE blog_cache (backend TEXT NOT NULL DEFAULT '', "
    "id TEXT NOT NULL, content_locale TEXT NOT NULL DEFAULT 'zh-CN', "
    "article_id TEXT NOT NULL DEFAULT '', title TEXT NOT NULL, content TEXT NOT NULL, "
    "poster_id TEXT NOT NULL, image_url TEXT NOT NULL, tags TEXT NOT NULL, "
    "updated_at INTEGER NOT NULL, poster_name TEXT, poster_avatar TEXT, "
    "document_json TEXT, categories_json TEXT, article_revision TEXT, "
    "summary TEXT, accessed_at INTEGER NOT NULL DEFAULT 0, "
    "PRIMARY KEY (backend, id, content_locale))",
  );

  Future<void> _createScopedBlogCacheIndexes() async {
    await customStatement(
      'CREATE INDEX blog_cache_feed_order ON blog_cache(backend, content_locale, updated_at DESC, id ASC)',
    );
    await customStatement(
      'CREATE INDEX blog_cache_eviction ON blog_cache(backend, content_locale, accessed_at DESC, id ASC)',
    );
  }

  Future<void> _createScopedReadingHistory() async {
    await customStatement(
      "CREATE TABLE reading_history (backend TEXT NOT NULL DEFAULT '', "
      "user_id TEXT NOT NULL, blog_id TEXT NOT NULL, title TEXT NOT NULL, "
      "poster_name TEXT NOT NULL DEFAULT '', image_url TEXT NOT NULL DEFAULT '', "
      "read_at INTEGER NOT NULL, progress REAL, "
      "PRIMARY KEY(backend, user_id, blog_id))",
    );
    await customStatement(
      'CREATE INDEX reading_history_by_user ON reading_history(backend, user_id, read_at DESC, blog_id ASC)',
    );
  }

  /// The device's own articles (ADR 0017).
  ///
  /// Deliberately not scoped to a backend or an account: an article written
  /// here belongs to this device, survives signing out, and must still be
  /// readable when no backend is configured at all. `id` is generated by the
  /// app (a UUID); `source_article` is empty for an article that exists only
  /// here, and names the remote copy (as `source:id`) once one was published.
  /// `content_format` and `content_loss` keep a conversion's provenance: the
  /// store never re-labels a body as Markdown after importing plain text or a
  /// DOCX without saying so.
  Future<void> _createLocalArticles() => customStatement(
    'CREATE TABLE local_articles ('
    'id TEXT PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL, '
    "summary TEXT NOT NULL DEFAULT '', tags TEXT NOT NULL DEFAULT '[]', "
    "folder TEXT NOT NULL DEFAULT '', is_draft INTEGER NOT NULL DEFAULT 1, "
    "content_format TEXT NOT NULL DEFAULT 'markdown', "
    "content_loss TEXT NOT NULL DEFAULT '{}', "
    'source_article TEXT, '
    'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, '
    'published_at INTEGER)',
  );

  /// Where a local article was published (ADR 0017).
  ///
  /// One row per (article, target source). The pair is unique so a repeated
  /// publish finds the earlier copy - the idempotency the acceptance criteria
  /// ask for - and `remote_revision` is the token the target answered with, so
  /// a later publish can tell "unchanged since I wrote it" from "somebody
  /// edited it in Notion".
  Future<void> _createLocalArticleLinks() async {
    await customStatement(
      'CREATE TABLE local_article_links ('
      'local_id TEXT NOT NULL, target_source TEXT NOT NULL, '
      'remote_id TEXT NOT NULL, remote_url TEXT, remote_revision TEXT, '
      'sync_state TEXT NOT NULL, content_loss TEXT, '
      'last_published_at INTEGER NOT NULL, '
      'PRIMARY KEY (local_id, target_source))',
    );
    await customStatement(
      'CREATE INDEX local_article_links_remote '
      'ON local_article_links(target_source, remote_id)',
    );
  }

  /// The source the author last used. One row, like `theme`.
  ///
  /// A preference, never a credential: reading it decides a tab, and an
  /// unknown value reads as "no choice" so a downgrade or a hand-edited file
  /// cannot point the app at a source it cannot build.
  Future<void> _createContentSourceChoice() => customStatement(
    'CREATE TABLE content_source_choice ('
    'id INTEGER PRIMARY KEY CHECK (id = 0), source TEXT NOT NULL)',
  );

  /// Warns once that a retired `default.isar` file exists.
  ///
  /// The Isar reader was removed (#107): the file cannot be imported any more,
  /// and the app never touches or deletes it. Returns true the first time such
  /// a file is seen so the caller can log it; the marker keeps later launches
  /// quiet. Cache rows rebuild from the network, so only drafts and the theme
  /// choice are affected - see docs/sqlite-storage.md.
  Future<bool> takeRetiredIsarNotice(Directory directory) async {
    final marker = await customSelect(
      "SELECT value FROM metadata WHERE key = 'legacy_isar_removed'",
    ).getSingleOrNull();
    if (marker != null) return false;
    if (!await File('${directory.path}/default.isar').exists()) return false;
    await customStatement(
      "INSERT INTO metadata(key, value) VALUES ('legacy_isar_removed', 'notified')",
    );
    return true;
  }

  /// Stores the theme by name. The preference model is the theme layer's
  /// business; storage only keeps the string (#107).
  Future<void> setTheme(String mode) => customStatement(
    'INSERT INTO theme(id, mode) VALUES (0, ?) ON CONFLICT(id) DO UPDATE SET mode = excluded.mode',
    [mode],
  );

  /// Reads a `metadata` value, or null when the key is absent.
  Future<String?> readMetadata(String key) async {
    final rows = await customSelect(
      'SELECT value FROM metadata WHERE key = ? LIMIT 1',
      variables: [Variable<String>(key)],
    ).get();
    return rows.isEmpty ? null : rows.single.read<String>('value');
  }

  Future<void> writeMetadata(String key, String value) => customStatement(
    'INSERT INTO metadata(key, value) VALUES (?, ?) '
    'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
    [key, value],
  );

  Future<void> deleteMetadata(String key) =>
      customStatement('DELETE FROM metadata WHERE key = ?', [key]);

  /// Drops every cached language of one article.
  ///
  /// The article itself is gone on the server, so no language may keep a copy
  /// (a deleted article must not reappear offline in the other language).
  Future<void> deleteBlogCacheRow(String id, {required String backend}) =>
      customStatement('DELETE FROM blog_cache WHERE backend = ? AND id = ?', [
        backend,
        id,
      ]);

  /// Writes one cached article row from primitives.
  ///
  /// The mapping to and from the feature's article model lives with the cache
  /// adapter in that feature, so storage never imports it (#107).
  Future<void> upsertBlogRow({
    required String id,
    required String contentLocale,
    String backend = '',
    int accessedAt = 0,
    required String title,
    required String content,
    required String posterId,
    required String imageUrl,
    required List<String> tags,
    required DateTime updatedAt,
    String articleId = '',
    String? posterName,
    String? posterAvatar,
    String? documentJson,
    String? categoriesJson,
    String? articleRevision,
    String? summary,
  }) => customStatement(
    '''
    INSERT INTO blog_cache(backend, accessed_at, id, content_locale, article_id, title, content, poster_id, image_url, tags, updated_at, poster_name, poster_avatar, document_json, categories_json, article_revision, summary)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(backend, id, content_locale) DO UPDATE SET article_id = excluded.article_id, title = excluded.title, content = excluded.content,
      poster_id = excluded.poster_id, image_url = excluded.image_url, tags = excluded.tags,
      updated_at = excluded.updated_at, poster_name = excluded.poster_name, poster_avatar = excluded.poster_avatar,
      document_json = excluded.document_json, categories_json = excluded.categories_json,
      article_revision = excluded.article_revision, summary = excluded.summary,
      accessed_at = excluded.accessed_at
    ''',
    [
      backend,
      accessedAt,
      id,
      contentLocale,
      articleId,
      title,
      content,
      posterId,
      imageUrl,
      jsonEncode(tags),
      updatedAt.microsecondsSinceEpoch,
      posterName,
      posterAvatar,
      documentJson,
      categoriesJson,
      articleRevision,
      summary,
    ],
  );

  // --- Local articles (ADR 0017) -------------------------------------------
  //
  // The adapter that maps these rows to the feature's models lives with the
  // feature (`lib/features/blog/data/local/sqlite_local_article_store.dart`),
  // exactly like the cache adapter; storage keeps primitives only.

  /// Inserts or replaces one local article row.
  Future<void> upsertLocalArticle({
    required String id,
    required String title,
    required String body,
    required String summary,
    required String tagsJson,
    required String folder,
    required bool isDraft,
    required String contentFormat,
    required String contentLossJson,
    String? sourceArticle,
    required int createdAt,
    required int updatedAt,
    int? publishedAt,
  }) => customStatement(
    '''
    INSERT INTO local_articles(id, title, body, summary, tags, folder, is_draft,
      content_format, content_loss, source_article, created_at, updated_at, published_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET title = excluded.title, body = excluded.body,
      summary = excluded.summary, tags = excluded.tags, folder = excluded.folder,
      is_draft = excluded.is_draft, content_format = excluded.content_format,
      content_loss = excluded.content_loss, source_article = excluded.source_article,
      updated_at = excluded.updated_at, published_at = excluded.published_at
    ''',
    [
      id,
      title,
      body,
      summary,
      tagsJson,
      folder,
      isDraft ? 1 : 0,
      contentFormat,
      contentLossJson,
      sourceArticle,
      createdAt,
      updatedAt,
      publishedAt,
    ],
  );

  /// One local article row, or null.
  Future<QueryRow?> readLocalArticle(String id) async {
    final rows = await customSelect(
      'SELECT * FROM local_articles WHERE id = ? LIMIT 1',
      variables: [Variable<String>(id)],
    ).get();
    return rows.isEmpty ? null : rows.single;
  }

  /// Local article rows, newest update first. [search] is a bounded substring
  /// match on title, body, summary and tags; [folder] and [draftOnly] narrow
  /// the list; [limit] caps it so a large library cannot load unbounded.
  Future<List<QueryRow>> readLocalArticles({
    String search = '',
    String? folder,
    bool draftOnly = false,
    required int limit,
  }) {
    final where = <String>[];
    final variables = <Variable<Object>>[];
    if (search.trim().isNotEmpty) {
      where.add(
        '(title LIKE ? COLLATE NOCASE OR body LIKE ? COLLATE NOCASE '
        'OR summary LIKE ? COLLATE NOCASE OR tags LIKE ? COLLATE NOCASE)',
      );
      final needle = '%${search.trim()}%';
      for (var i = 0; i < 4; i++) {
        variables.add(Variable<String>(needle));
      }
    }
    if (folder != null) {
      where.add('folder = ?');
      variables.add(Variable<String>(folder));
    }
    if (draftOnly) {
      where.add('is_draft = 1');
    }
    variables.add(Variable<int>(limit));
    return customSelect(
      'SELECT * FROM local_articles '
      '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')} '}'
      'ORDER BY updated_at DESC, id ASC LIMIT ?',
      variables: variables,
    ).get();
  }

  /// The distinct folders this device's articles use, for the folder filter.
  Future<List<String>> readLocalFolders() async {
    final rows = await customSelect(
      "SELECT DISTINCT folder FROM local_articles WHERE folder <> '' "
      'ORDER BY folder COLLATE NOCASE ASC',
    ).get();
    return [for (final row in rows) row.read<String>('folder')];
  }

  Future<int> countLocalArticles() async {
    final row = await customSelect(
      'SELECT COUNT(*) AS c FROM local_articles',
    ).getSingle();
    return row.read<int>('c');
  }

  /// Deletes one article and every link that pointed at a copy of it. The
  /// link rows must go with it: a future article that reuses the id (an
  /// import of the same backup) must not inherit somebody else's publication.
  Future<void> deleteLocalArticle(String id) async {
    await transaction(() async {
      await customStatement(
        'DELETE FROM local_article_links WHERE local_id = ?',
        [id],
      );
      await customStatement('DELETE FROM local_articles WHERE id = ?', [id]);
    });
  }

  /// Records (or replaces) where one local article was published.
  Future<void> upsertLocalArticleLink({
    required String localId,
    required String targetSource,
    required String remoteId,
    String? remoteUrl,
    String? remoteRevision,
    required String syncState,
    String? contentLossJson,
    required int lastPublishedAt,
  }) => customStatement(
    '''
    INSERT INTO local_article_links(local_id, target_source, remote_id, remote_url,
      remote_revision, sync_state, content_loss, last_published_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(local_id, target_source) DO UPDATE SET
      remote_id = excluded.remote_id, remote_url = excluded.remote_url,
      remote_revision = excluded.remote_revision, sync_state = excluded.sync_state,
      content_loss = excluded.content_loss,
      last_published_at = excluded.last_published_at
    ''',
    [
      localId,
      targetSource,
      remoteId,
      remoteUrl,
      remoteRevision,
      syncState,
      contentLossJson,
      lastPublishedAt,
    ],
  );

  /// Every publication of one local article, newest first.
  Future<List<QueryRow>> readLocalArticleLinks(String localId) =>
      customSelect(
        'SELECT * FROM local_article_links WHERE local_id = ? '
        'ORDER BY target_source ASC',
        variables: [Variable<String>(localId)],
      ).get();

  /// One publication of [localId] in [targetSource], or null.
  Future<QueryRow?> readLocalArticleLink(
    String localId,
    String targetSource,
  ) async {
    final rows = await customSelect(
      'SELECT * FROM local_article_links '
      'WHERE local_id = ? AND target_source = ? LIMIT 1',
      variables: [
        Variable<String>(localId),
        Variable<String>(targetSource),
      ],
    ).get();
    return rows.isEmpty ? null : rows.single;
  }

  /// The local article a remote copy was published from, or null - the
  /// reverse lookup a "copy to this device" import uses to find the original
  /// instead of duplicating it.
  Future<QueryRow?> findLocalArticleByRemote(
    String targetSource,
    String remoteId,
  ) async {
    final rows = await customSelect(
      'SELECT a.* FROM local_articles a '
      'JOIN local_article_links l ON l.local_id = a.id '
      'WHERE l.target_source = ? AND l.remote_id = ? LIMIT 1',
      variables: [
        Variable<String>(targetSource),
        Variable<String>(remoteId),
      ],
    ).get();
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> deleteLocalArticleLink(
    String localId,
    String targetSource,
  ) => customStatement(
    'DELETE FROM local_article_links WHERE local_id = ? AND target_source = ?',
    [localId, targetSource],
  );

  // --- Active content source (ADR 0017) ------------------------------------

  /// The remembered source, or null when nobody has chosen yet.
  Future<String?> readContentSourceChoice() async {
    final rows = await customSelect(
      'SELECT source FROM content_source_choice WHERE id = 0 LIMIT 1',
    ).get();
    return rows.isEmpty ? null : rows.single.read<String>('source');
  }

  Future<void> writeContentSourceChoice(String source) => customStatement(
    'INSERT INTO content_source_choice(id, source) VALUES (0, ?) '
    'ON CONFLICT(id) DO UPDATE SET source = excluded.source',
    [source],
  );
}
