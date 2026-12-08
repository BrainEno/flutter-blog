import 'package:belog/di/backend_switch.dart';
import 'package:belog/di/container_rebuild.dart';
import 'package:flutter_test/flutter_test.dart';

/// ADR 0012's container rebuild, and the failure paths that decide whether a
/// failed switch leaves the app usable.
///
/// The rebuild replaces the *remote* layer - the disposable scope that holds
/// the session, the client and every module that talks to the backend - and
/// leaves the device half of the container alone. Four facts are checked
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
///   root building a tree out of registrations that are not there.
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
      throwsStateError,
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
      throwsStateError,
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
        throwsStateError,
      );

      expect(containerStatus.value.rebuilding, isFalse);
      expect(containerStatus.value.failure, isNotNull);
    },
  );
}
