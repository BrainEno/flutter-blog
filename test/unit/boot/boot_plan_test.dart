import 'package:belog/boot/boot_plan.dart';
import 'package:flutter_test/flutter_test.dart';

/// The startup mode: what a build may reach for, decided once, from one value.
///
/// This is the whole of "a missing backend configuration must not block local
/// writing" - and the whole of "a typo must still be reported".
void main() {
  test('an absent or blank origin is local-only, not a failure', () {
    for (final value in [null, '', '   ']) {
      final plan = BootPlan.resolve(apiBaseUrl: value);
      expect(plan.mode, BootContentMode.localOnly);
      expect(plan.hasRemoteApi, isFalse);
      expect(plan.apiBaseUrl, isNull);
    }
  });

  test('a valid origin selects the no-wave source and stays validated', () {
    final plan = BootPlan.resolve(apiBaseUrl: 'https://api.example.com/v1');

    expect(plan.mode, BootContentMode.noWave);
    expect(plan.hasRemoteApi, isTrue);
    expect(plan.requireApiBaseUrl().origin, 'https://api.example.com');
  });

  test(
    'a malformed origin still fails loudly with the command that fixes it',
    () {
      // Deliberately not "fall back to local": a build that meant to talk to a
      // backend and quietly does not is worse for whoever deployed it than a
      // startup screen naming the mistake.
      expect(
        () => BootPlan.resolve(apiBaseUrl: 'not-a-url'),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            startsWith('Invalid API_BASE_URL: "not-a-url".'),
          ),
        ),
      );
      expect(
        () => BootPlan.resolve(apiBaseUrl: 'ftp://api.example.com'),
        throwsA(isA<StateError>()),
      );
      expect(
        () => BootPlan.resolve(apiBaseUrl: 'https://api.example.com?next=/x'),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('a local-only plan refuses an origin instead of inventing one', () {
    // The failure mode this guards against is a null check downstream quietly
    // becoming "no base URL", which reads like an offline bug.
    expect(
      () => const BootPlan.localOnly().requireApiBaseUrl(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('no configured API origin'),
        ),
      ),
    );
  });
}
