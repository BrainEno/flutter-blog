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
/// The boundary this cannot cross: the app cannot be killed from a test, so a
/// lost write is simulated by dropping a handle without closing it, leaving the
/// file in whatever state the last committed transaction put it in. That is the
/// same recovery point a process death gives the real database - it is not a
/// substitute for testing power loss, signal handling, or a disk that fails
/// mid-write.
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
    onTimeout: () => throw StateError(
      'LocalTestDatabase: $why (gave up after 30 s)',
    ),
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

  Future<int> _scalar(String sql) async {
    final db = raw.sqlite3.open(file.path);
    try {
      return db.select(sql).single.values.first as int;
    } finally {
      db.close();
    }
  }
}
