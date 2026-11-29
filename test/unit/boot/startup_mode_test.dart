import 'package:belog/boot/startup_mode.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('startupModeFor', () {
    test('no compiled API origin selects the local-only launch', () {
      expect(startupModeFor(null), StartupMode.localOnly);
      expect(startupModeFor(''), StartupMode.localOnly);
      expect(startupModeFor('   '), StartupMode.localOnly);
    });

    test('a configured origin selects the no-wave launch', () {
      expect(
        startupModeFor('https://api.example.invalid'),
        StartupMode.nowave,
      );
    });

    test('a malformed origin is NOT downgraded to local-only', () {
      // The mode is still no-wave, so the existing validation throws and the
      // startup failure screen explains the broken configuration.
      expect(startupModeFor('not a url'), StartupMode.nowave);
      expect(
        () => parseApiBaseUrlSetting('not a url'),
        throwsA(anything),
      );
    });
  });
}
