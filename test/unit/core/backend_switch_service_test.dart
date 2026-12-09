import 'dart:async';

import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:flutter_test/flutter_test.dart';

/// ADR 0012's switch, in the order the ADR fixes it.
///
/// The order is the whole point: the allowlist, then the unsaved text, then
/// the session, then the new origin. Each step can stop the switch, and
/// every answer but "switched" means *nothing changed*.
///
/// The second half of the file is the part the first half could not check:
/// the switch has to hold for every caller, across the lifetime of the
/// remote scope it replaces. That is the coordinator's job, and these are
/// the facts it has to keep.
void main() {
  final primary = Uri.parse('https://api.example.com');
  final other = Uri.parse('https://api-staging.example.com');
  final foreign = Uri.parse('https://evil.example.com');

  ApiOriginAllowlist allowlist() => ApiOriginAllowlist.parse(
    raw: 'https://api.example.com,https://api-staging.example.com',
    defaultOrigin: primary,
  );

  BackendSwitchService service({
    required bool flushSucceeds,
    required bool signOutSucceeds,
    List<Uri>? applied,
    BackendSwitchCoordinator? coordinator,
  }) {
    return BackendSwitchService(
      allowlist: allowlist(),
      flushPendingBuffers: () async => flushSucceeds,
      signOut: () async => signOutSucceeds,
      applyOrigin: (origin) async => applied?.add(origin),
      coordinator: coordinator ?? BackendSwitchCoordinator(),
    );
  }

  test('an origin outside the allowlist changes nothing', () async {
    final applied = <Uri>[];
    final switcher = service(
      flushSucceeds: true,
      signOutSucceeds: true,
      applied: applied,
    );

    expect(await switcher.switchTo(foreign), BackendSwitchOutcome.notAllowed);
    expect(applied, isEmpty);
  });

  test('a text that could not be saved stops the switch', () async {
    final applied = <Uri>[];
    final switcher = service(
      flushSucceeds: false,
      signOutSucceeds: true,
      applied: applied,
    );

    expect(await switcher.switchTo(other), BackendSwitchOutcome.bufferNotSaved);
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
      allowlist: allowlist(),
      flushPendingBuffers: () async => true,
      signOut: () async => true,
      // The apply step replaces the container, so it is the one that can fail
      // half-way. It restores the previous container before it reports the
      // failure, which is what makes the outcome below honest.
      applyOrigin: (origin) async {
        applied.add(origin);
        throw StateError('the new origin is unusable');
      },
      coordinator: BackendSwitchCoordinator(),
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
      allowlist: allowlist(),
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
      coordinator: BackendSwitchCoordinator(),
    );

    expect(await switcher.switchTo(other), BackendSwitchOutcome.switched);
    expect(steps, ['flush', 'sign-out', 'apply']);
    expect(applied, [other]);
  });

  group('one switch at a time', () {
    test('a second switch while one is running is refused', () async {
      // The apply step waits: that is the window in which a second request
      // could start a second transaction.
      final gate = Completer<void>();
      final applied = <Uri>[];
      var signOuts = 0;
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async {
          signOuts += 1;
          return true;
        },
        applyOrigin: (origin) async {
          applied.add(origin);
          await gate.future;
        },
        coordinator: coordinator,
      );

      final first = switcher.switchTo(other);
      // The first switch is running: the coordinator is busy, and it says
      // where it is going.
      expect(coordinator.isSwitching, isTrue);
      expect(coordinator.switchingTo, other);

      final second = await switcher.switchTo(other);
      expect(second, BackendSwitchOutcome.switchInProgress);

      // The first switch is let finish before the counts are read: the
      // refusal is what is under test, and the counts are only final once
      // the switch that held the gate is done.
      gate.complete();
      expect(await first, BackendSwitchOutcome.switched);

      expect(signOuts, 1, reason: 'the reader is signed out once, not twice');
      expect(applied, [other], reason: 'the origin is applied once');
      expect(coordinator.isSwitching, isFalse);
    });

    test('a refused switch does not sign the reader out again', () async {
      final gate = Completer<void>();
      final signOuts = <String>[];
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async {
          signOuts.add('sign-out');
          return true;
        },
        applyOrigin: (origin) async => gate.future,
        coordinator: coordinator,
      );

      final first = switcher.switchTo(other);
      final second = await switcher.switchTo(other);
      expect(second, BackendSwitchOutcome.switchInProgress);

      gate.complete();
      await first;

      expect(signOuts, ['sign-out']);
    });

    test('the next switch runs once the first one is done', () async {
      final coordinator = BackendSwitchCoordinator();
      final applied = <Uri>[];
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => applied.add(origin),
        coordinator: coordinator,
      );

      expect(await switcher.switchTo(other), BackendSwitchOutcome.switched);
      expect(coordinator.isSwitching, isFalse);
      expect(await switcher.switchTo(primary), BackendSwitchOutcome.switched);
      expect(applied, [other, primary]);
    });
  });

  group('the record', () {
    test('it names the origin, the result and the generation', () async {
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async {},
        coordinator: coordinator,
      );
      coordinator.adoptOrigin(primary);

      expect(await switcher.switchTo(other), BackendSwitchOutcome.switched);

      final record = coordinator.lastRecord!;
      expect(record.from, primary);
      expect(record.to, other);
      expect(record.result, BackendSwitchOutcome.switched);
      expect(record.failureStage, isNull);
      expect(record.rolledBack, isFalse);
      expect(record.generation, 1);
    });

    test('it names the stage that stopped a failed switch', () async {
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => false,
        signOut: () async => true,
        applyOrigin: (origin) async {},
        coordinator: coordinator,
      );

      expect(
        await switcher.switchTo(other),
        BackendSwitchOutcome.bufferNotSaved,
      );

      final record = coordinator.lastRecord!;
      expect(record.failureStage, BackendSwitchStage.flush);
      expect(record.result, BackendSwitchOutcome.bufferNotSaved);
    });

    test('it says whether the old origin was put back', () async {
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => throw const BackendSwitchFailure(
          stage: BackendSwitchStage.apply,
          rolledBack: true,
        ),
        coordinator: coordinator,
      );

      expect(await switcher.switchTo(other), BackendSwitchOutcome.applyFailed);

      final record = coordinator.lastRecord!;
      expect(record.failureStage, BackendSwitchStage.apply);
      expect(record.rolledBack, isTrue);
    });

    test('it says when the old origin could not be put back', () async {
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => throw const BackendSwitchFailure(
          stage: BackendSwitchStage.rollback,
          rolledBack: false,
        ),
        coordinator: coordinator,
      );

      expect(await switcher.switchTo(other), BackendSwitchOutcome.applyFailed);

      final record = coordinator.lastRecord!;
      expect(record.failureStage, BackendSwitchStage.rollback);
      expect(record.rolledBack, isFalse);
    });

    test('the log line carries no error text', () async {
      // An error's own message can embed anything the app promised not to
      // write down, so the record names the stage and not the error.
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => throw StateError(
          'the token is super-secret-value and must not be logged',
        ),
        coordinator: coordinator,
      );

      await switcher.switchTo(other);

      final line = coordinator.lastRecord!.toLogLine();
      expect(line, contains('result=applyFailed'));
      expect(line, contains('failureStage=apply'));
      expect(line, isNot(contains('super-secret-value')));
      expect(line, isNot(contains('token')));
    });

    test('the log line writes the origin without its path', () async {
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async {},
        coordinator: coordinator,
      );
      coordinator.adoptOrigin(primary);

      await switcher.switchTo(other);

      final line = coordinator.lastRecord!.toLogLine();
      expect(line, contains('from=https://api.example.com'));
      expect(line, contains('to=https://api-staging.example.com'));
    });

    test('a refused request leaves a record of its own', () async {
      // The apply step waits: that is the window in which a second request
      // is turned away.
      final gate = Completer<void>();
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => gate.future,
        coordinator: coordinator,
      );
      coordinator.adoptOrigin(primary);

      final running = switcher.switchTo(other);
      expect(
        await switcher.switchTo(other),
        BackendSwitchOutcome.switchInProgress,
      );

      // The refusal is a request that was answered, so it is written down:
      // the reader who says "the app ignored my tap" gets an answer.
      final record = coordinator.lastRecord!;
      expect(record.result, BackendSwitchOutcome.switchInProgress);
      expect(record.failureStage, BackendSwitchStage.refused);
      expect(record.from, primary);
      expect(record.to, other);
      expect(record.rolledBack, isFalse);
      // Nothing was applied, so the container is on the generation it was
      // on, and the app is on the origin it was on.
      expect(record.generation, 0);
      expect(coordinator.currentOrigin, primary);

      gate.complete();
      expect(await running, BackendSwitchOutcome.switched);
      // The running switch finished last, so its record is the one that is
      // left behind.
      expect(coordinator.lastRecord!.result, BackendSwitchOutcome.switched);
    });

    test('a refused request reaches the diagnostics buffer', () async {
      AppLogger.clearDiagnostics();
      final gate = Completer<void>();
      final coordinator = BackendSwitchCoordinator();
      final switcher = BackendSwitchService(
        allowlist: allowlist(),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => gate.future,
        coordinator: coordinator,
      );
      coordinator.adoptOrigin(primary);

      final running = switcher.switchTo(other);
      // The refused origin carries a path and a query string: neither may
      // reach the buffer.
      final noisy = Uri.parse(
        'https://api-staging.example.com/v1?token=super-secret-value',
      );
      expect(
        await switcher.switchTo(noisy),
        BackendSwitchOutcome.switchInProgress,
      );

      // A switch that did not go through is the kind of thing a reader
      // reports, so the refusal is in the buffer as well.
      final report = AppLogger.diagnosticsReport();
      expect(report, contains('switchInProgress'));
      expect(report, contains('stage refused'));
      expect(report, contains('https://api-staging.example.com'));
      expect(report, isNot(contains('super-secret-value')));
      expect(report, isNot(contains('token')));

      gate.complete();
      await running;
    });
  });
}
