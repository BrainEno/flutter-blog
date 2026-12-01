import 'dart:math' as math;

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/utils/app_logger.dart';

/// SQLite saying "the write lock is taken by someone else right now".
///
/// The one case this exists for is a second opener on the same file: a
/// migration holds `BEGIN IMMEDIATE` (drift's own transaction delegate) and any
/// other connection that needs the write lock waits `busy_timeout` and then
/// fails. That is transient by construction - the migration is one commit - so
/// it must not be reported as a broken installation.
///
/// Matched on text, not on type, for two reasons. Through
/// `NativeDatabase.createInBackground` the error crosses an isolate boundary
/// and drift re-wraps it, so `is SqliteException` is not dependable; and
/// matching the class would mean importing `package:sqlite3` into `lib/`, which
/// the storage layer does not otherwise need. The two codes in the text are
/// SQLITE_BUSY (5) and SQLITE_LOCKED (6), plus the message SQLite itself
/// prints, which is what the fixture in `test/concurrency/` also asserts on.
bool isDatabaseBusy(Object error) {
  final text = error.toString();
  return text.contains('database is locked') ||
      text.contains('database table is locked') ||
      text.contains('SQLITE_BUSY') ||
      text.contains('code: 5)') ||
      text.contains('code: 6)');
}

/// Runs [attempt] again while it fails with a lock timeout, then gives up.
///
/// Deliberately *narrow*: unlike `retryOnConnectionClosed` in
/// `core/utils/` (same backoff shape), this one retries only the busy
/// signature. A disk that is full, a file that is not writable and a schema
/// that cannot be opened are all permanent, and re-running them five times
/// would only delay the message the user needs. Sharing the helper instead
/// would put an HTTP-shaped predicate in the storage layer and a
/// package:http dependency in the wrong place; what the two files have in
/// common is four lines of backoff arithmetic, and duplicating that is cheaper
/// than coupling it.
///
/// [maxRetries] bounds the retry attempts; the initial try is not counted.
/// The budget is set so that the whole sequence waits *less* than the single
/// five-second `busy_timeout` it replaces (see
/// [AppDurations.storageLaunchProbeTimeout]): retries must not make a cold
/// start slower than today for the same contention, only likelier to get
/// through it. Every retry is logged with the attempt number and the error
/// class, never with file paths or row contents.
Future<T> retryWhileDatabaseBusy<T>(
  Future<T> Function() attempt, {
  int maxRetries = 4,
  Duration initialDelay = AppDurations.databaseBusyRetryInitialDelay,
}) async {
  var retries = 0;
  while (true) {
    try {
      return await attempt();
    } catch (error) {
      if (!isDatabaseBusy(error) || retries >= maxRetries) rethrow;
      retries++;
      final backoff = initialDelay * math.pow(2, math.min(retries - 1, 3));
      final delay = Duration(
        milliseconds:
            backoff.inMilliseconds +
            math.Random().nextInt(initialDelay.inMilliseconds + 1),
      );
      AppLogger.debug(
        'local storage busy; retrying the launch open '
        '($retries/$maxRetries) after ${delay.inMilliseconds}ms '
        '(${error.runtimeType})',
      );
      await Future<void>.delayed(delay);
    }
  }
}
