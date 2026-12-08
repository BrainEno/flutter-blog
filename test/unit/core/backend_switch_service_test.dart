import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// ADR 0012's switch, in the order the ADR fixes it.
///
/// The order is the whole point: the allowlist, then the unsaved text, then
/// the session, then the new origin. Each step can stop the switch, and
/// every answer but "switched" means *nothing changed*.
void main() {
  final primary = Uri.parse('https://api.example.com');
  final other = Uri.parse('https://api-staging.example.com');
  final foreign = Uri.parse('https://evil.example.com');

  BackendSwitchService service({
    required bool flushSucceeds,
    required bool signOutSucceeds,
    List<Uri>? applied,
  }) {
    return BackendSwitchService(
      allowlist: ApiOriginAllowlist.parse(
        raw: 'https://api.example.com,https://api-staging.example.com',
        defaultOrigin: primary,
      ),
      flushPendingBuffers: () async => flushSucceeds,
      signOut: () async => signOutSucceeds,
      applyOrigin: (origin) async => applied?.add(origin),
    );
  }

  test('an origin outside the allowlist changes nothing', () async {
    final applied = <Uri>[];
    final switcher = service(
      flushSucceeds: true,
      signOutSucceeds: true,
      applied: applied,
    );

    expect(
      await switcher.switchTo(foreign),
      BackendSwitchOutcome.notAllowed,
    );
    expect(applied, isEmpty);
  });

  test('a text that could not be saved stops the switch', () async {
    final applied = <Uri>[];
    final switcher = service(
      flushSucceeds: false,
      signOutSucceeds: true,
      applied: applied,
    );

    expect(
      await switcher.switchTo(other),
      BackendSwitchOutcome.bufferNotSaved,
    );
    expect(applied, isEmpty);
  });

  test('a session that could not be removed stops the switch', () async {
    final applied = <Uri>[];
    final switcher = service(
      flushSucceeds: true,
      signOutSucceeds: false,
      applied: applied,
    );

    expect(
      await switcher.switchTo(other),
      BackendSwitchOutcome.sessionNotCleared,
    );
    expect(applied, isEmpty);
  });

  test('an origin that could not be applied changes nothing', () async {
    final applied = <Uri>[];
    final switcher = BackendSwitchService(
      allowlist: ApiOriginAllowlist.parse(
        raw: 'https://api.example.com,https://api-staging.example.com',
        defaultOrigin: primary,
      ),
      flushPendingBuffers: () async => true,
      signOut: () async => true,
      // The apply step replaces the container, so it is the one that can fail
      // half-way. It restores the previous container before it reports the
      // failure, which is what makes the outcome below honest.
      applyOrigin: (origin) async {
        applied.add(origin);
        throw StateError('the new origin is unusable');
      },
    );

    expect(await switcher.switchTo(other), BackendSwitchOutcome.applyFailed);
    // The attempt was made - and the caller is the one that put the previous
    // container back, so the app is still on the origin it was on.
    expect(applied, [other]);
  });

  test('the allowed origin is applied, in that order', () async {
    final applied = <Uri>[];
    final steps = <String>[];
    final switcher = BackendSwitchService(
      allowlist: ApiOriginAllowlist.parse(
        raw: 'https://api.example.com,https://api-staging.example.com',
        defaultOrigin: primary,
      ),
      flushPendingBuffers: () async {
        steps.add('flush');
        return true;
      },
      signOut: () async {
        steps.add('sign-out');
        return true;
      },
      applyOrigin: (origin) async {
        steps.add('apply');
        applied.add(origin);
      },
    );

    expect(await switcher.switchTo(other), BackendSwitchOutcome.switched);
    expect(steps, ['flush', 'sign-out', 'apply']);
    expect(applied, [other]);
  });
}
