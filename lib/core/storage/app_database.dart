import 'dart:convert';
import 'dart:io';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/storage/database_busy_retry.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// The single SQLite store: tables, migrations and primitive row access.
///
/// Isar is gone since #107 retired the one-time importer; nothing in the app
/// depends on an unmaintained database engine any more.
class AppDatabase extends GeneratedDatabase {
  AppDatabase(super.executor);

  factory AppDatabase.open(
    File file, {
    Duration busyTimeout = AppDurations.storageBusyTimeout,
  }) => AppDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (database) {
        // Per-connection busy timeout must be set before migrations begin.
        // A duration's millisecond count is an int, so nothing but a number can
        // reach the statement.
        database.execute('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
        database.execute('PRAGMA journal_mode = WAL');
      },
    ),
  );

  /// Opens the store the way the app does at launch, and returns only once it
  /// answers.
  ///
  /// Two things separate this from [AppDatabase.open]:
  ///
  /// * it *probes*. `createInBackground` defers everything - the isolate, the
  ///   open, the migration - to the first statement, so `open` "succeeds" even
  ///   when the file cannot be opened at all, and the failure lands on whichever
  ///   feature happens to query first. [ensureReady] moves the bad news back to
  ///   the one place that can still explain it: the boot screen.
  /// * it waits for a competing connection instead of reporting it. A second
  ///   window opening the file while a migration runs is transient - the
  ///   migration is one commit - and used to end the launch with "copy
  ///   env.example.json", advice for a different problem entirely. See
  ///   [retryWhileDatabaseBusy] for the budget and [isDatabaseBusy] for what
  ///   counts as transient.
  ///
  /// The three knobs exist for the tests in `test/concurrency/`, which need a
  /// probe short enough to lose deterministically. Production calls this with no
  /// arguments; [AppDurations] owns every number a launch actually waits on.
  static Future<AppDatabase> openForLaunch(
    File file, {
    Duration busyTimeout = AppDurations.storageLaunchProbeTimeout,
    int maxRetries = 4,
    Duration initialDelay = AppDurations.databaseBusyRetryInitialDelay,
  }) => retryWhileDatabaseBusy(
    () async {
      final db = AppDatabase.open(file, busyTimeout: busyTimeout);
      try {
        await db.ensureReady();
        await db.useRuntimeBusyTimeout();
        return db;
      } on Object {
        // A handle owns the locks it took, and a handle whose migration failed
        // still holds the file: leaving it open would make the next attempt wait
        // on this one. Closed even though boot is the only path that reaches
        // here, so no retry inherits a wedged store.
        try {
          await db.close();
        } on Object catch (closeError) {
          AppLogger.debug(
            'the failed storage handle did not close cleanly; the launch error '
            'below is the one that matters ($closeError)',
          );
        }
        rethrow;
      }
    },
    maxRetries: maxRetries,
    initialDelay: initialDelay,
  );

  /// Raises this connection's busy timeout to what a running app waits with.
  ///
  /// [openForLaunch] probes with a deliberately short timeout, and the handle it
  /// returns is the one the whole session then runs on - so leaving the probe's
  /// value in place would make every later write give up after 750 ms instead of
  /// [AppDurations.storageBusyTimeout]. `busy_timeout` is per connection, and
  /// writing it again is how a connection changes it. This is not a retry knob:
  /// it is the reason the launch may use a short probe at all.
  Future<void> useRuntimeBusyTimeout() => customStatement(
    'PRAGMA busy_timeout = ${AppDurations.storageBusyTimeout.inMilliseconds}',
  );

  /// Runs the first statement, which is where the open and the migration
  /// actually happen. Returns nothing worth reading: completing it is what
  /// "the store is usable" means.
  Future<void> ensureReady() async {
    await customSelect('SELECT 1').get();
  }

  @override
  int get schemaVersion => 26;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  /// Every schema change runs inside one transaction, and that transaction now
  /// carries the new `user_version` with it.
  ///
  /// The steps below rename tables, copy rows and drop the old ones. SQLite
  /// applies each statement on its own, so a device killed - or a disk that
  /// fills - halfway through used to leave the file in a state no version of
  /// the app recognises: the old table gone under a temporary name, the new one
  /// empty. `user_version` is only written after the callback returns, so the
  /// next launch re-ran the same steps against the wreckage. Inside a
  /// transaction the whole migration is a single commit point: it either
  /// happened or it did not, and a retry starts from the database the user had.
  ///
  /// Two facts about drift 2.35 decide how far that protection reaches, and
  /// both were read out of the package source rather than assumed:
  ///
  /// - The transaction is real and it takes the write lock early. The sqlite3
  ///   executor overrides `transactionDelegate` with
  ///   `NoTransactionDelegate(start: 'BEGIN IMMEDIATE')`
  ///   (`drift/lib/src/sqlite3/database.dart`), so a second connection opening
  ///   the same file while a migration runs blocks rather than walking into a
  ///   half-built schema; `AppDatabase.open` gives it
  ///   `PRAGMA busy_timeout = 5000` to wait on. What it does not get is a
  ///   queue: after five seconds SQLite reports SQLITE_BUSY and that open
  ///   fails. `test/concurrency/local_migration_contention_test.dart` pins
  ///   both outcomes, because "fails" and "half-migrated" are different
  ///   promises and only one of them is acceptable.
  /// - drift reads `user_version` *before* it takes that lock and stamps it
  ///   only *after* `beforeOpen` returns (`_runMigrations` in
  ///   `drift/lib/src/runtime/executor/helpers/engines.dart`). That leaves two
  ///   things to fix, and they are not the same thing:
  ///   * the connection that queued behind a migration resumes with a `from`
  ///     that is no longer true and replays every step above it against the
  ///     file the winner just finished. `_skipMigration` re-reads the number
  ///     inside the transaction, which is the only moment it cannot change
  ///     underneath us.
  ///   * a kill between the migration's commit and drift's stamp leaves a file
  ///     with the new schema and the old number. `_stampUserVersion` moves the
  ///     write inside the transaction, so that window closes for this and
  ///     every later version; drift then writes the same number again, a
  ///     no-op.
  ///
  /// Note what is *not* claimed: the steps are not "idempotent, so a replay is
  /// harmless". v5 would flatten cached documents and v7 would rebuild the
  /// cache table through its pre-v7 column list, discarding every column added
  /// since. A file whose number is wrong fails its next open loudly at the
  /// first such step and rolls back - which is inherited behaviour, kept on
  /// purpose: teaching twenty steps to tolerate a lying version number changes
  /// what a genuine old file gets, and `test/unit/storage/sqlite_feed_paging_test.dart`
  /// depends on that (ADR 0006 records both rejected repairs).
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => transaction(() async {
      if (await _skipMigration(schemaVersion)) return;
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
      await _createArticleProvenance();
      await _stampUserVersion();
    }),
    onUpgrade: (m, from, to) => transaction(() async {
      // Re-read rather than trust `from`: see the second bullet above.
      if (await _skipMigration(to)) return;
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
        if (await _tableExists('blog_cache_v6')) {
          // A build that died between the rename and the drop left the cache
          // under its old name with nothing reading it. Recover it instead of
          // starting from an empty table: those rows are someone's offline
          // library, and re-fetching them needs the network this cache exists
          // to survive without. Rows that cannot fit the new table are skipped
          // rather than fatal: one bad cached row must not fail the whole upgrade.
          if (!await _tableExists('blog_cache')) await _createBlogCache();
          await customStatement(
            'INSERT OR IGNORE INTO blog_cache (id, article_id, title, content, '
            'poster_id, image_url, tags, updated_at, poster_name, '
            'poster_avatar, document_json, content_locale) '
            'SELECT id, article_id, title, content, poster_id, image_url, '
            "tags, updated_at, poster_name, poster_avatar, document_json, 'zh-CN' "
            'FROM blog_cache_v6',
          );
          await customStatement('DROP TABLE blog_cache_v6');
        } else if (await _tableExists('blog_cache')) {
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
        // v23 adds the Local article library (ADR 0001 D3): device-only
        // articles that need no account. Additive only; no existing table
        // is touched.
        await _createLocalArticles();
      }
      if (from < 24) {
        // v24 makes the reading history source-aware: a row names the source
        // its article came from, so a device article and a remote article can
        // never be one entry (ADR 0012's identity work). The table is
        // rebuilt because the column has to be part of the key, and the rows
        // are copied rather than dropped - the history is the one table here
        // that cannot be re-fetched.
        if (await _tableExists('reading_history')) {
          await customStatement('DROP INDEX IF EXISTS reading_history_by_user');
          await customStatement(
            'ALTER TABLE reading_history RENAME TO reading_history_v23',
          );
          await _createScopedReadingHistory();
          await customStatement(
            "INSERT OR IGNORE INTO reading_history(backend, source, user_id, "
            "blog_id, title, poster_name, image_url, read_at, progress) "
            "SELECT backend, 'nowave', user_id, blog_id, title, poster_name, "
            "image_url, read_at, progress FROM reading_history_v23",
          );
          await customStatement('DROP TABLE reading_history_v23');
        } else {
          // A file that claims v23 but carries no history table at all: there
          // is nothing to make source-aware, so the current shape is created -
          // the same move the v19 step makes when the table is missing. A
          // rename would have thrown "no such table" here and taken the whole
          // open down with it.
          await _createScopedReadingHistory();
        }
      }
      if (from < 25) {
        // v25 adds the records of cross-source copies (ADR 0014): which device
        // row came from which article in which source. Pure addition - no
        // existing table is touched, and no existing row needs a value, because
        // nothing on the device was copied from anywhere before this existed.
        await _createArticleProvenance();
      }
      if (from < 26) {
        // v26 gives a Local article a date of its own (`authored_at`), instead
        // of leaving the only date a row has the one the device stamped while
        // writing it. Nullable and additive: no existing row gains a claim it
        // never made, which is the whole point - every article already on the
        // device was authored in this app, where nobody was asked for a date,
        // so every existing row keeps answering "no date".
        //
        // The table is created outright when it is missing, the same way the
        // v24 step handles a history table that is not there: a file that
        // claims a version whose shape it does not carry is repaired to the
        // current shape rather than taken down by "no such table".
        if (await _tableExists('local_articles')) {
          if (!await _columnExists('local_articles', 'authored_at')) {
            await customStatement(
              'ALTER TABLE local_articles ADD COLUMN authored_at INTEGER',
            );
          }
        } else {
          await _createLocalArticles();
        }
      }
      await _stampUserVersion();
    }),
  );

  /// Publishes the schema number as part of the migration transaction.
  ///
  /// SQLite keeps `user_version` in the database header page, so this write
  /// commits or rolls back with the DDL next to it - which is what removes the
  /// "new schema, old number" kill window drift otherwise leaves open.
  /// `schemaVersion` is a compile-time int here, so the interpolation cannot
  /// carry anything but a literal.
  Future<void> _stampUserVersion() =>
      customStatement('PRAGMA user_version = $schemaVersion');

  /// Whether the ladder must not run because the file is already at [target].
  ///
  /// drift reads `user_version` before it takes the write lock, so a connection
  /// that queued behind another one's migration holds a `from` that is no
  /// longer true. Reading again here is sound because the write lock is held:
  /// nothing can commit between this read and the first statement.
  ///
  /// It also covers a downgrade, where the stored number is newer than this
  /// build's - skipping is what stops an older APK from writing its lower
  /// number over a schema it does not understand.
  ///
  /// Deliberately *not* here: recognising a current shape from a sample of
  /// tables and columns to forgive a stale number. Two versions of that were
  /// tried and both broke real behaviour - see ADR 0006.
  Future<bool> _skipMigration(int target) async {
    final stamped = await customSelect('PRAGMA user_version').getSingle();
    return stamped.read<int>('user_version') >= target;
  }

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

  /// Device-only articles for the Local source, in tables of their own: no
  /// account column and no backend, so nothing a sign-out or an account switch
  /// can clear or strand (ADR 0002 and ADR 0004). `revision` is the optimistic
  /// concurrency token the store compares on every write (see
  /// `LocalArticle.revision`).
  ///
  /// `local_article_autosaves` keeps one unsaved buffer per article: an autosave
  /// is written there first and cleared only once the article row is saved, so a
  /// crash between the two cannot lose the text. A delete removes the buffer and
  /// the row in the same transaction, which is what stops a deleted article from
  /// growing back out of its own buffer.
  /// The records of articles copied out of another source (ADR 0014).
  ///
  /// `local_article_id` is the primary key and the origin triple is a unique
  /// index, so the relation is one-to-one in both directions: a device row came
  /// from at most one article, and an article in a given workspace has at most
  /// one copy on this device. The second half of that is what makes "copy this"
  /// idempotent - a second tap finds this row instead of making another one.
  ///
  /// No body text lives here. The copy is a row in `local_articles` like any
  /// other; this table only says where it came from and what the source had
  /// said at the time, which is everything a later copy needs to decide whether
  /// refreshing could destroy an edit.
  ///
  /// `origin_namespace` is part of both keys because two Notion workspaces are
  /// two sources sharing one API origin (ADR 0013): without it, a page id that
  /// happened to appear in both would claim to be the same article.
  Future<void> _createArticleProvenance() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS article_provenance ('
      'local_article_id TEXT PRIMARY KEY, origin_source TEXT NOT NULL, '
      'origin_id TEXT NOT NULL, origin_namespace TEXT NOT NULL, '
      'origin_title TEXT NOT NULL DEFAULT \'\', copied_at INTEGER NOT NULL, '
      'origin_updated_at INTEGER NOT NULL, local_revision INTEGER NOT NULL '
      'DEFAULT 0)',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS article_provenance_origin '
      'ON article_provenance(origin_namespace, origin_source, origin_id)',
    );
  }

  Future<void> _createLocalArticles() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS local_articles ('
      'id TEXT PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL, '
      'summary TEXT NOT NULL DEFAULT \'\', tags TEXT NOT NULL DEFAULT \'[]\', '
      'folder TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, '
      'authored_at INTEGER, revision INTEGER NOT NULL DEFAULT 0)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS local_articles_updated '
      'ON local_articles(updated_at DESC, id ASC)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS local_articles_folder '
      'ON local_articles(folder)',
    );
    await customStatement(
      'CREATE TABLE IF NOT EXISTS local_article_autosaves ('
      'article_id TEXT PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL, '
      'base_revision INTEGER NOT NULL, saved_at INTEGER NOT NULL)',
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
    'CREATE INDEX IF NOT EXISTS blog_cache_feed_order ON blog_cache(content_locale, updated_at DESC, id ASC)',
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
    if (await _tableExists('blog_cache_v16')) {
      // Same wreckage, same recovery: an interrupted v17 rebuild leaves the
      // unscoped cache behind a name nothing reads.
      if (!await _tableExists('blog_cache')) await _createScopedBlogCache();
      await customStatement(
        "INSERT OR IGNORE INTO blog_cache (backend, id, content_locale, "
        "article_id, title, content, poster_id, image_url, tags, updated_at, "
        "poster_name, poster_avatar, document_json, categories_json, "
        "accessed_at) SELECT '', id, content_locale, article_id, title, "
        "content, poster_id, image_url, tags, updated_at, poster_name, "
        "poster_avatar, document_json, categories_json, updated_at "
        "FROM blog_cache_v16",
      );
      await customStatement('DROP TABLE blog_cache_v16');
      await _createScopedBlogCacheIndexes();
    } else if (!await _tableExists('blog_cache')) {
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
    if (await _tableExists('reading_history_v16')) {
      // Reading history is not re-fetchable: it is the one table here whose
      // stranded copy would be a permanent loss rather than a cold cache.
      if (!await _tableExists('reading_history')) {
        await _createScopedReadingHistory();
      }
      await customStatement(
        "INSERT OR IGNORE INTO reading_history(backend, user_id, blog_id, "
        "title, poster_name, image_url, read_at) SELECT '', user_id, blog_id, "
        "title, poster_name, image_url, read_at FROM reading_history_v16",
      );
      await customStatement('DROP TABLE reading_history_v16');
    } else if (!await _tableExists('reading_history')) {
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
      'CREATE INDEX IF NOT EXISTS blog_cache_feed_order ON blog_cache(backend, content_locale, updated_at DESC, id ASC)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS blog_cache_eviction ON blog_cache(backend, content_locale, accessed_at DESC, id ASC)',
    );
  }

  Future<void> _createScopedReadingHistory() async {
    await customStatement(
      "CREATE TABLE reading_history (backend TEXT NOT NULL DEFAULT '', "
      "source TEXT NOT NULL DEFAULT 'nowave', "
      "user_id TEXT NOT NULL, blog_id TEXT NOT NULL, title TEXT NOT NULL, "
      "poster_name TEXT NOT NULL DEFAULT '', image_url TEXT NOT NULL DEFAULT '', "
      "read_at INTEGER NOT NULL, progress REAL, "
      "PRIMARY KEY(backend, source, user_id, blog_id))",
    );
    await customStatement(
      'CREATE INDEX reading_history_by_user ON reading_history(backend, source, user_id, read_at DESC, blog_id ASC)',
    );
  }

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
}
