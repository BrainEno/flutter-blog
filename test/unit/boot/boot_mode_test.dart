import 'package:belog/boot/boot_mode.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:flutter_test/flutter_test.dart';

/// The boot gate: what counts as "no backend" (local-only) and what counts as
/// a broken configuration (still fatal).
///
/// The distinction is the whole point of this file. The multi-source program
/// listed "cannot start without API_BASE_URL" as P0; the fix must not turn a
/// typo in `env.json` into a silent local-only build, because the property the
/// old gate protected - a release build cannot quietly talk to the wrong
/// backend - depends on a present-but-wrong origin failing loudly.
void main() {
  group('local-only is selected only by a missing value', () {
    for (final value in <String?>[null, '']) {
      test(value == null ? 'null' : 'empty string', () {
        final config = BootConfiguration.fromCompiledValue(value);
        expect(config.mode, BootMode.localOnly);
        expect(config.origin, isNull);
        expect(config.isNowaveEnabled, isFalse);
        expect(config.localOnlyReason, isNotNull);
        expect(config.localOnlyReason, contains('API_BASE_URL'));
      });
    }
  });

  group('a valid origin selects no-wave exactly as before', () {
    for (final value in [
      'https://api.example.com',
      'https://api.example.com/',
      'http://10.0.2.2:4000',
      'http://localhost:3000',
      'https://example.com/nowave',
    ]) {
      test(value, () {
        final config = BootConfiguration.fromCompiledValue(value);
        expect(config.mode, BootMode.nowave);
        expect(config.isNowaveEnabled, isTrue);
        expect(config.origin, parseApiBaseUrlSetting(value));
        expect(config.localOnlyReason, isNull);
      });
    }
  });

  group('a malformed origin is still fatal', () {
    for (final value in [
      'not a url',
      'ftp://api.example.com',
      'https://api.example.com?x=1',
      'https://api.example.com#frag',
      '/relative/path',
    ]) {
      test(value, () {
        expect(
          () => BootConfiguration.fromCompiledValue(value),
          throwsA(isA<StateError>()),
          reason: 'a present but invalid origin must not become local-only',
        );
      });
    }

    test('the failure message is the one the startup screen prints', () {
      try {
        BootConfiguration.fromCompiledValue('not a url');
        fail('expected a StateError');
      } on StateError catch (error) {
        expect(error.message, startsWith('Invalid API_BASE_URL: '));
      }
    });
  });
}
