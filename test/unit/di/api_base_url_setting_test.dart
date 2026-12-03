import 'package:belog/di/api_base_url_setting.dart';
import 'package:flutter_test/flutter_test.dart';

/// `API_BASE_URL` is compiled in, so a bad value can only be fixed by a new
/// build. The composition root refuses it up front with a message the startup
/// failure screen shows verbatim (`test/widget/startup_failure_app_test.dart`
/// pins the wording the screen matches on) - and the screen tells that failure
/// apart from every other one by the *type* thrown here, which is why
/// [ApiBaseUrlConfigError] is part of this file's contract.
///
/// Whether an origin exists at all is not this function's business: ADR 0004
/// makes an absent one a local-only launch. `test/unit/boot/startup_mode_test.dart`
/// owns that half.
void main() {
  group('parseApiBaseUrlSetting accepts', () {
    for (final value in [
      'https://api.example.com',
      'https://api.example.com/',
      'http://10.0.2.2:4000',
      'http://localhost:3000',
      'https://example.com/nowave',
      'HTTPS://API.EXAMPLE.COM',
    ]) {
      test(value, () {
        final uri = parseApiBaseUrlSetting(value);
        expect(uri.hasAuthority, isTrue);
        expect(uri.scheme, anyOf('http', 'https'));
      });
    }

    test('and keeps the configured path for the client to extend', () {
      final uri = parseApiBaseUrlSetting('https://example.com/nowave');
      expect(uri.host, 'example.com');
      expect(uri.path, '/nowave');
    });
  });

  group('a present-but-empty value is refused, not accepted', () {
    // The app cannot reach this: `startupModeFor` takes `''` and `'   '` as a
    // local-only launch before the value is ever handed here, and the parameter
    // is a plain `String` so a `null` cannot be passed at all. What this group
    // guards is the *other* direction - that the missingness check this function
    // used to carry was not its only defence against an empty origin, so a
    // future caller that skips the gate still cannot build a client pointed at
    // nothing.
    for (final value in ['', '   ', '\t']) {
      test('refuses "$value" as malformed', () {
        expect(
          () => parseApiBaseUrlSetting(value),
          throwsA(
            isA<ApiBaseUrlConfigError>().having(
              (error) => error.message,
              'message',
              startsWith('Invalid API_BASE_URL: "$value".'),
            ),
          ),
        );
      });
    }

    test('the error stays a StateError, as every caller assumed', () {
      expect(
        () => parseApiBaseUrlSetting('nope'),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('parseApiBaseUrlSetting refuses a malformed origin', () {
    for (final value in [
      'api.example.com',
      'ftp://api.example.com',
      'file:///etc/hosts',
      'https://api.example.com?debug=1',
      'https://api.example.com#top',
      'mailto:owner@example.com',
      '::not a url::',
    ]) {
      test(value, () {
        expect(
          () => parseApiBaseUrlSetting(value),
          throwsA(
            isA<ApiBaseUrlConfigError>().having(
              (error) => error.message,
              'message',
              allOf(
                startsWith('Invalid API_BASE_URL: "$value".'),
                contains('without a query or fragment'),
              ),
            ),
          ),
        );
      });
    }
  });
}
