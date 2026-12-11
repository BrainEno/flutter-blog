import 'dart:async';

import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// The switch between two content sources.
///
/// The rules it holds, and why each one is a rule rather than a detail:
///
/// * a switch that did not happen changes nothing - the app is still reading
///   the source it was reading, with the rows it had;
/// * a target that is not configured is a *refusal*, not a failure: the
///   reader is told which piece is missing;
/// * one switch at a time: two at once would leave the app on whichever
///   finished last;
/// * a source switch is not a sign-out: the other source's session is not
///   touched, and the reader is still signed in to the backend afterwards.
void main() {
  late ContentSourceRegistry registry;

  final workspace = ContentSourceTarget.notion('ds-1');
  final otherWorkspace = ContentSourceTarget.notion('ds-2');

  setUp(() {
    registry = ContentSourceRegistry.forLaunch(
      apiOrigin: Uri.parse('https://api.example.com'),
    );
  });

  /// The service, with the wiring's own work done for it.
  ///
  /// Opening a workspace's scope is what adds the source to the registry,
  /// and the wiring activates the target once the scope is open - before the
  /// tree is rebuilt, so the rebuilt router captures the new capabilities.
  /// The fake does the same, so the service's own contract - the target is
  /// live when the wiring is done - is exercised the way the app exercises
  /// it.
  SourceSwitchService service({
    Future<void> Function(ContentSourceTarget target)? apply,
    Future<void> Function(ContentSourceTarget target)? persist,
  }) {
    Future<void> openThen(ContentSourceTarget target) async {
      if (target.sourceId == ContentSourceId.notion) {
        registry.addSource(notionContentSource(dataSourceId: target.identity));
      }
      if (apply != null) await apply(target);
      registry.activate(target);
    }

    return SourceSwitchService(
      registry: registry,
      applyTarget: openThen,
      persistTarget: persist ?? (target) async {},
    );
  }

  group('switchTo', () {
    test('a switch that works activates the target and says so', () async {
      final applied = <ContentSourceTarget>[];
      final switcher = service(apply: (target) async => applied.add(target));

      final outcome = await switcher.switchTo(workspace);

      expect(outcome, SourceSwitchOutcome.switched);
      expect(applied, [workspace]);
      expect(registry.activeTarget, workspace);
      expect(registry.activeSource.id, ContentSourceId.notion);
    });

    test('the target is written down for the next launch', () async {
      final persisted = <ContentSourceTarget>[];
      final switcher = service(
        persist: (target) async => persisted.add(target),
      );

      await switcher.switchTo(workspace);

      expect(persisted, [workspace]);
    });

    test(
      'a target that cannot be read is a refusal, and nothing changed',
      () async {
        final switcher = service(
          apply: (target) async => throw const SourceSwitchRefusal(
            SourceSwitchRefusal.codeTokenMissing,
          ),
        );

        final outcome = await switcher.switchTo(workspace);

        expect(outcome, SourceSwitchOutcome.notConfigured);
        // The app is still reading the backend: a refusal is not a switch.
        expect(registry.activeTarget, isNot(workspace));
        expect(registry.activeSource.id, ContentSourceId.nowave);
      },
    );

    test('a switch that breaks is a failure, and nothing changed', () async {
      final switcher = service(
        apply: (target) async => throw StateError('the scope would not open'),
      );

      final outcome = await switcher.switchTo(workspace);

      expect(outcome, SourceSwitchOutcome.failed);
      expect(registry.activeSource.id, ContentSourceId.nowave);
    });

    test(
      'a switch that did not become live is a failure, and nothing changed',
      () async {
        // The wiring owns the activation, and it happens inside the switch:
        // the registry has to name the target before the tree comes back.
        // A wiring that forgot to do it leaves the app reading the source
        // it was reading - so the switch did not happen, and the service
        // says so rather than reporting a switch that did not take.
        final switcher = SourceSwitchService(
          registry: registry,
          applyTarget: (target) async {
            if (target.sourceId == ContentSourceId.notion) {
              registry.addSource(
                notionContentSource(dataSourceId: target.identity),
              );
            }
          },
          persistTarget: (target) async {},
        );

        final outcome = await switcher.switchTo(workspace);

        expect(outcome, SourceSwitchOutcome.failed);
        expect(registry.activeSource.id, ContentSourceId.nowave);
      },
    );

    test(
      'a target that was applied but could not be filed is still switched',
      () async {
        // The reader asked for this source, and the app is reading it now.
        // The next launch falling back to the backend is a smaller harm than
        // the switch not happening at all.
        final switcher = service(
          persist: (target) async => throw StateError('the disk is full'),
        );

        final outcome = await switcher.switchTo(workspace);

        expect(outcome, SourceSwitchOutcome.switched);
        expect(registry.activeTarget, workspace);
      },
    );

    test('a second switch while one is running is refused', () async {
      final gate = Completer<void>();
      final applied = <ContentSourceTarget>[];
      final switcher = service(
        apply: (target) async {
          applied.add(target);
          await gate.future;
        },
      );

      final first = switcher.switchTo(workspace);
      await Future<void>.delayed(Duration.zero);
      final second = await switcher.switchTo(otherWorkspace);

      expect(second, SourceSwitchOutcome.switchInProgress);
      expect(switcher.isSwitching, isTrue);

      gate.complete();
      expect(await first, SourceSwitchOutcome.switched);
      // The second request never ran: the app is on the first target.
      expect(applied, [workspace]);
      expect(registry.activeTarget, workspace);
    });

    test('a switch is allowed again once the first one finished', () async {
      final switcher = service();

      expect(await switcher.switchTo(workspace), SourceSwitchOutcome.switched);
      expect(
        await switcher.switchTo(otherWorkspace),
        SourceSwitchOutcome.switched,
      );
      expect(registry.activeTarget, otherWorkspace);
      expect(switcher.isSwitching, isFalse);
    });

    test(
      'switching back to the backend leaves the workspace in place',
      () async {
        // The backend's own source is still there, and still signed in: a
        // source switch is not a sign-out, and the reader comes back to the
        // workspace without setting it up again.
        final switcher = service();
        await switcher.switchTo(workspace);

        final backend = registry.source(ContentSourceId.nowave)!;
        expect(
          await switcher.switchTo(backend.target),
          SourceSwitchOutcome.switched,
        );

        expect(registry.activeSource.id, ContentSourceId.nowave);
        // The workspace is still a source this launch holds.
        expect(registry.source(ContentSourceId.notion), isNotNull);
      },
    );
  });

  group('SourceSwitchRefusal', () {
    test('the reasons are codes, not sentences', () {
      // The sentence that reaches the reader is localized, and a sentence
      // written here would be a Chinese string in the English build.
      expect(
        const SourceSwitchRefusal(SourceSwitchRefusal.codeTokenMissing).code,
        'notion.tokenMissing',
      );
      expect(
        const SourceSwitchRefusal(
          SourceSwitchRefusal.codeDataSourceMissing,
        ).code,
        'notion.dataSourceMissing',
      );
      expect(
        const SourceSwitchRefusal(
          SourceSwitchRefusal.codeSourceUnavailable,
        ).code,
        'source.unavailable',
      );
    });
  });
}
