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
      expect(startupModeFor('https://api.example.invalid'), StartupMode.nowave);
    });

    test('the gate is consulted first, and that order is the product', () {
      // `API_BASE_URL=" "` reads as "no origin" through this function, so the
      // build starts local-only and works. Fed straight to the validator the
      // same string is a malformed origin, i.e. a red screen. Same input, two
      // answers, and only one ordering is right: choose the mode from the
      // trimmed value, then validate what is left (ADR 0004). Flip it and a
      // developer who leaves the field blank loses the offline app.
      expect(startupModeFor('   '), StartupMode.localOnly);
      expect(
        () => parseApiBaseUrlSetting('   '),
        throwsA(isA<ApiBaseUrlConfigError>()),
      );
    });

    test('a launch with no origin never becomes a startup failure', () {
      // The invariant the failure screen's advice is written against: this
      // branch has to stay a mode, so nothing downstream may describe an absent
      // origin as something to fix. `parseApiBaseUrlSetting` used to throw a
      // "not configured" error here, which is where that language came from.
      expect(startupModeFor(null), StartupMode.localOnly);
      expect(startupModeFor(''), StartupMode.localOnly);
    });

    test('a malformed origin is NOT downgraded to local-only', () {
      // The mode is still no-wave, so the existing validation throws and the
      // startup failure screen explains the broken configuration.
      expect(startupModeFor('not a url'), StartupMode.nowave);
      expect(() => parseApiBaseUrlSetting('not a url'), throwsA(anything));
    });
  });
}
