import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

/// A Local-library database backed by a real file, for tests that cross a
/// process boundary.
///
/// The in-memory harness cannot answer "what does the next launch see?": an
/// in-memory database dies with the handle that created it, so a crash looks
/// exactly like a clean close. This harness hands out one fresh handle per
/// [open] - which is the closest thing the suite has to launching the app again
/// - and reads the file through plain sqlite3 so an assertion can inspect what
/// a *killed* process left behind, not just what a polite one flushed.
///
/// What it can and cannot stand in for, since the round that added
/// [openLikeTheApp] moved the boundary:
///
/// - Contention between two openers is reproducible for real. SQLite tracks
///   file locks per open handle, so two handles in this isolate block each
///   other the way two processes would, and [openLikeTheApp] adds a second
///   isolate with its own production `setup`. `test/concurrency/` relies on
///   exactly that.
/// - A *death* is not. Dropping a handle without closing it leaves the
///   connection alive inside the test process: its locks stay held and its
///   transaction stays open, which is nothing like a killed process (the
///   operating system releases both and SQLite rolls back on the next open).
///   So a lost write is still simulated the old way - read what the last
///   committed transaction left in the file - and power loss, signal handling
///   and a disk failing mid-write remain outside this suite.
class LocalTestDatabase {
  LocalTestDatabase._(this.file, this._directory);

  final File file;
  final Directory _directory;
  final List<AppDatabase> _open = [];

  static Future<LocalTestDatabase> create(String name) async {
    final directory = await Directory.systemTemp.createTemp('belog-$name-');
    final database = LocalTestDatabase._(
      File('${directory.path}/$name.sqlite'),
      directory,
    );
    addTearDown(database.dispose);
    return database;
  }

  /// Opens a new handle and forces the migration to run, which is what the
  /// first query does at startup.
  Future<AppDatabase> open() async {
    final db = AppDatabase(NativeDatabase(file));
    _open.add(db);
    await _bounded(
      db.customSelect('SELECT 1').get(),
      'the migration on this handle did not reach a queryable state',
    );
    return db;
  }

  /// Opens the way the app does, on purpose: `AppDatabase.open` runs the real
  /// factory, so this handle gets the production `setup` - WAL and
  /// `PRAGMA busy_timeout = 5000` - and its executor lives in its own isolate.
  ///
  /// `open()` above cannot stand in for those tests. It has no busy timeout, so
  /// a blocked statement waits forever instead of failing the way a second
  /// connection would on a device; and without WAL two writers on one file
  /// contend on a `database is locked` that production never shows. Anything
  /// that claims to describe two openers has to use this one.
  /// Opens through [AppDatabase.openForLaunch] - the launch path, with its
  /// probe and its bounded retries - and registers the handle so teardown owns
  /// the close. [openLikeTheApp] is the plain handle; this is the one a real
  /// cold start uses, which is the only way to test what a launch does when the
  /// lock is taken.
  ///
  /// The short [busyTimeout] is what makes the failure half of that testable:
  /// with production's 5 s wait the test would just wait, and an assertion that
  /// passes because nothing failed fast enough is not an assertion.
  Future<AppDatabase> launchLikeTheApp({
    Duration busyTimeout = const Duration(milliseconds: 60),
    int maxRetries = 6,
    Duration initialDelay = Duration.zero,
  }) async {
    final db = await _bounded(
      AppDatabase.openForLaunch(
        file,
        busyTimeout: busyTimeout,
        maxRetries: maxRetries,
        initialDelay: initialDelay,
      ),
      'a production launch did not settle (is it still waiting on a lock?)',
    );
    _open.add(db);
    return db;
  }

  /// [AppDatabase.openForLaunch] on a path the test must not await: used where
  /// the *failure* is the subject, so the helper's own handle closing is what is
  /// being proved and a registered handle would hide it.
  Future<Object> launchFailure() async {
    try {
      final db = await AppDatabase.openForLaunch(
        file,
        busyTimeout: const Duration(milliseconds: 60),
        maxRetries: 1,
        initialDelay: Duration.zero,
      );
      await db.close();
      return 'opened';
    } on Object catch (error) {
      return error;
    }
  }

  Future<AppDatabase> openLikeTheApp() async {
    final db = AppDatabase.open(file);
    _open.add(db);
    await _bounded(
      db.customSelect('SELECT 1').get(),
      'a production-shaped open did not reach a queryable state',
    );
    return db;
  }

  Future<void> closeAll() async {
    // Last opened, first closed: a case that reopened the file leaves the
    // newer handle in front, and closing an older handle underneath it is the
    // one thing that can block on the newer one's lock.
    for (final db in _open.reversed.toList()) {
      await _bounded(
        db.close(),
        'a statement was still pending on this handle, so drift never released it',
      );
    }
    _open.clear();
  }

  /// Why a bound instead of a plain await: every case in the suite carries its
  /// own timeout, but a teardown that waits on a handle does not - and CI runs
  /// these files with `--concurrency=1`, so one stuck close would take the
  /// whole suite down with it and report nothing but a cancelled job. Failing
  /// loudly here costs one test and names the handle that is stuck.
  Future<T> _bounded<T>(Future<T> work, String why) => work.timeout(
    const Duration(seconds: 30),
    onTimeout: () => throw StateError('LocalTestDatabase: $why (after 30 s)'),
  );

  Future<void> dispose() async {
    await closeAll();
    if (_directory.existsSync()) {
      _directory.deleteSync(recursive: true);
    }
  }

  /// Runs statements against the file with no app code involved - how a test
  /// builds an old database, or one a killed process left behind.
  void writeRaw(void Function(raw.Database db) build) {
    final db = raw.sqlite3.open(file.path);
    try {
      build(db);
    } finally {
      db.close();
    }
  }

  Future<int> userVersion() => _scalar('PRAGMA user_version');

  Future<int> countRows(String table) => _scalar('SELECT COUNT(*) FROM $table');

  Future<List<String>> objectNames() async {
    final db = raw.sqlite3.open(file.path);
    try {
      return db
          .select(
            "SELECT name FROM sqlite_master WHERE type IN ('table','view') "
            'ORDER BY name',
          )
          .map((row) => row.values.first as String)
          .toList();
    } finally {
      db.close();
    }
  }

  Future<bool> hasObject(String name) async =>
      (await objectNames()).contains(name);

  /// The names of [table]'s unique indexes.
  ///
  /// Listing objects is not enough to check a "one row per origin" rule: an
  /// index that was created without `UNIQUE` has the same name and shows up the
  /// same way, while enforcing nothing. This reads the flag SQLite records.
  Future<List<String>> uniqueIndexNames(String table) async {
    final db = raw.sqlite3.open(file.path);
    try {
      return db
          .select('PRAGMA index_list($table)')
          .where((row) => row['unique'] == 1)
          .map((row) => row['name'] as String)
          .toList();
    } finally {
      db.close();
    }
  }

  /// Column names of [table], read from the file rather than through a drift
  /// handle: after a migration that failed, the handle is exactly the thing
  /// that cannot be trusted to answer.
  Future<List<String>> columnNames(String table) async {
    final db = raw.sqlite3.open(file.path);
    try {
      return db
          .select('PRAGMA table_info($table)')
          .map((row) => row['name'] as String)
          .toList();
    } finally {
      db.close();
    }
  }

  Future<int> _scalar(String sql) async {
    final db = raw.sqlite3.open(file.path);
    try {
      return db.select(sql).single.values.first as int;
    } finally {
      db.close();
    }
  }
}
