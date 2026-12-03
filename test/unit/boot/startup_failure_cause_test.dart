import 'package:belog/boot/startup_failure_cause.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:flutter_test/flutter_test.dart';

/// The classifier is the only thing standing between "retry, it will pass" and
/// "rebuild with a fixed origin", so it is worth pinning on its own: a widget
/// test can show the wrong advice for a cause that was classified correctly, and
/// vice versa, and the two bugs read the same on screen.
void main() {
  group('classifyStartupFailure', () {
    test('a store another connection holds is transient', () {
      for (final message in [
        'SqliteException(5): while executing, database is locked (code: 5)',
        'SqliteException(6): database table is locked (code: 6)',
        'SQFlite: SQLITE_BUSY',
      ]) {
        expect(
          classifyStartupFailure(StateError(message)),
          StartupFailureCause.storageBusy,
          // The launch retry already treats these as transient via the same
          // predicate; the screen must not offer *less* than the code does.
          reason: '$message',
        );
      }
    });

    test('a compiled-in origin that will not parse is the config cause', () {
      expect(
        classifyStartupFailure(
          ApiBaseUrlConfigError('Invalid API_BASE_URL: "ftp://x"'),
        ),
        StartupFailureCause.configInvalid,
      );
    });

    test('anything else stays unknown instead of borrowing config advice', () {
      // The pre-classifier bug in one line: an exception with nothing wrong
      // with env.json used to land in the block that tells you to copy it.
      for (final error in <Object>[
        StateError('unreadable storage'),
        Exception('PathProvider: no external files dir'),
        FormatException('bad prefs row'),
      ]) {
        expect(
          classifyStartupFailure(error),
          StartupFailureCause.unknown,
          reason: '$error',
        );
      }
    });

    test('busy wins when an error is both, because retrying is actionable', () {
      // Not a hypothetical shape: a store that fails to open *while* something
      // else is also wrong reports both. The order in the classifier is the
      // tie-break, so it is asserted rather than relied upon.
      expect(
        classifyStartupFailure(
          ApiBaseUrlConfigError('Invalid API_BASE_URL: locked (code: 5)'),
        ),
        StartupFailureCause.storageBusy,
      );
    });
  });
}
