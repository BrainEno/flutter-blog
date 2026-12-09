import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/di/container_rebuild.dart';
import 'package:flutter_test/flutter_test.dart';

/// ADR 0012's container rebuild, and the failure paths that decide whether a
/// failed switch leaves the app usable.
///
/// The rebuild replaces the *remote* layer - the disposable scope that holds
/// the session, the client and every module that talks to the backend - and
/// leaves the device half of the container alone. Five facts are checked
/// here:
///
/// * the scope goes before the new one is built, so a widget is never holding
///   a registration that is about to disappear;
/// * the `rebuilding` flag is cleared whatever happens - a rebuild that
///   leaves the flag set takes the app tree away for good;
/// * a rebuild that fails puts the *previous* origin back, so "the switch
///   did not happen" and "the app still talks to the old backend" are the
///   same fact;
/// * a rebuild that cannot be rolled back says so, instead of leaving the
///   root building a tree out of registrations that are not there;
/// * a scope that could not be released says so too - the app cannot claim a
///   container it does not have, and it must not build a second scope next
///   to the one that is stuck.
void main() {
  final primary = Uri.parse('https://api.example.com');
  final other = Uri.parse('https://api-staging.example.com');

  /// What the rebuild did, in order.
  ///
  /// One list for the drop and the build, because the order between them is
  /// the contract: the scope has to be gone before the new one exists.
  final events = <String>[];

  setUp(() {
    events.clear();
    containerStatus.value = const ContainerStatus(
      generation: 0,
      rebuilding: false,
    );
  });

  /// The frame the rebuild waits for, skipped: the test is about the
  /// teardown and the rollback, not about the tree.
  Future<void> noFrame() async {}

  /// The disposable scope the rebuild throws away.
  Future<void> drop() async => events.add('drop');

  test(
    'a successful rebuild raises the generation and clears the flag',
    () async {
      await rebuildContainerFor(
        other,
        drop: drop,
        build: (origin) async => events.add('build $origin'),
        awaitFrame: noFrame,
      );

      // The scope goes before the new one is built: a widget must never be
      // holding a registration that is about to disappear.
      expect(events, ['drop', 'build $other']);
      expect(containerStatus.value.generation, 1);
      expect(containerStatus.value.rebuilding, isFalse);
      expect(containerStatus.value.failure, isNull);
    },
  );

  test('a failed rebuild puts the previous origin back', () async {
    await expectLater(
      rebuildContainerFor(
        other,
        previousOrigin: primary,
        drop: drop,
        build: (origin) async {
          events.add('build $origin');
          if (origin == other) throw StateError('the new origin is unusable');
        },
        awaitFrame: noFrame,
      ),
      throwsA(
        isA<BackendSwitchFailure>().having(
          (failure) => failure.rolledBack,
          'rolledBack',
          isTrue,
        ),
      ),
    );

    // The failed attempt is dropped and the previous origin is built again.
    expect(events, ['drop', 'build $other', 'drop', 'build $primary']);
    // The app is exactly where it was: no failure to report, and the
    // generation did not move, because the container was not replaced.
    expect(containerStatus.value.failure, isNull);
    expect(containerStatus.value.generation, 0);
    expect(containerStatus.value.rebuilding, isFalse);
  });

  test('a rebuild that cannot be rolled back says so', () async {
    await expectLater(
      rebuildContainerFor(
        other,
        previousOrigin: primary,
        drop: drop,
        build: (origin) async => throw StateError('the origin is unusable'),
        awaitFrame: noFrame,
      ),
      throwsA(
        isA<BackendSwitchFailure>().having(
          (failure) => failure.rolledBack,
          'rolledBack',
          isFalse,
        ),
      ),
    );

    expect(containerStatus.value.failure, isNotNull);
    expect(containerStatus.value.rebuilding, isFalse);
  });

  test(
    'the flag is cleared even when the container cannot be dropped',
    () async {
      // A rebuild with no previous origin has nothing to fall back to, which
      // is the one case the rollback cannot answer.
      await expectLater(
        rebuildContainerFor(
          other,
          drop: drop,
          build: (origin) async => throw StateError('the origin is unusable'),
          awaitFrame: noFrame,
        ),
        throwsA(isA<BackendSwitchFailure>()),
      );

      expect(containerStatus.value.rebuilding, isFalse);
      expect(containerStatus.value.failure, isNotNull);
    },
  );

  test(
    'a container that could not be released says so, and builds nothing',
    () async {
      // The old scope's registrations are disposed one by one. A disposal
      // that failed leaves the scope half-alive: what is left of it is
      // unknown, so the app cannot claim a container - and a second scope
      // built on top of it would leave two origins live at once.
      var drops = 0;
      await expectLater(
        rebuildContainerFor(
          other,
          previousOrigin: primary,
          drop: () async {
            drops += 1;
            throw StateError('the scope could not be released');
          },
          build: (origin) async => events.add('build $origin'),
          awaitFrame: noFrame,
        ),
        throwsA(
          isA<BackendSwitchFailure>().having(
            (failure) => failure.rolledBack,
            'rolledBack',
            isFalse,
          ),
        ),
      );

      expect(drops, 1, reason: 'the new scope is not built on a stuck scope');
      expect(events, isEmpty);
      expect(containerStatus.value.failure, isNotNull);
      expect(containerStatus.value.rebuilding, isFalse);
      // The container was not replaced, so the generation did not move.
      expect(containerStatus.value.generation, 0);
    },
  );

  test(
    'a half-built scope that could not be released still rolls back',
    () async {
      // The failed attempt's scope could not be released, so it may still be
      // registered. The rollback still runs - the previous origin is what the
      // app needs - but the app cannot be said to be back, because two
      // scopes would be alive at once.
      var drops = 0;
      await expectLater(
        rebuildContainerFor(
          other,
          previousOrigin: primary,
          drop: () async {
            drops += 1;
            if (drops == 2) throw StateError('the half-built scope stuck');
            events.add('drop');
          },
          build: (origin) async {
            events.add('build $origin');
            if (origin == other) throw StateError('the new origin is unusable');
          },
          awaitFrame: noFrame,
        ),
        throwsA(
          isA<BackendSwitchFailure>().having(
            (failure) => failure.stage,
            'stage',
            BackendSwitchStage.rollback,
          ),
        ),
      );

      expect(events, ['drop', 'build $other', 'build $primary']);
      expect(containerStatus.value.failure, isNotNull);
      expect(containerStatus.value.rebuilding, isFalse);
    },
  );
}
