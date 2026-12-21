import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:flutter/foundation.dart';

/// What a source switch attempt did.
///
/// Every answer but [switched] means *nothing changed*: the app is still
/// reading from the source it was reading from, with the rows it had. A
/// switch that half-happened would be the worst of the outcomes - a new
/// source's rows on screen while the registry still names the old one.
enum SourceSwitchOutcome {
  /// The app now reads from the target.
  switched,

  /// The target is not configured on this device: nothing changed.
  ///
  /// A Notion source with no token, or with no data source id, cannot be
  /// read from at all - and the reader is told which of the two is missing
  /// rather than being shown a source that answers every request with
  /// "no credential".
  notConfigured,

  /// Another switch is already running: nothing changed.
  ///
  /// One switch at a time, for the same reason the backend switch has one
  /// at a time (ADR 0012): two switches at once would race over the same
  /// container, and the loser of that race would be the source the app ends
  /// up reading from.
  switchInProgress,

  /// The switch could not be applied: nothing changed.
  failed,
}

/// Thrown when the target cannot be made live because it is not configured.
///
/// A separate exception rather than a `false`, because "this source is not
/// set up on this device" and "the switch broke" are different answers and
/// the reader needs to be told which one happened.
///
/// The reason is a **code**, not a sentence: the sentence that reaches the
/// reader is localized, and a sentence written here would be a Chinese
/// string in the English build.
class SourceSwitchRefusal implements Exception {
  const SourceSwitchRefusal(this.code);

  /// The Notion source has no integration token on this device.
  static const String codeTokenMissing = 'notion.tokenMissing';

  /// The Notion source has no data source id on this device.
  static const String codeDataSourceMissing = 'notion.dataSourceMissing';

  /// This launch cannot hold the source at all.
  static const String codeSourceUnavailable = 'source.unavailable';

  /// Which of the reasons above it is.
  final String code;

  @override
  String toString() => 'SourceSwitchRefusal($code)';
}

/// Switches the app from one content source to another.
///
/// The difference from [BackendSwitchService] is the whole point of this
/// class. A *backend* switch (ADR 0012) changes which origin of the **same**
/// source the app talks to, and it has to sign the reader out of the old
/// one: a token that survived would be sent to a server that never issued
/// it.
///
/// A *source* switch changes which source the app reads from, and it must
/// not touch the other source's session. The reader is signed in to the
/// no-wave backend, points the app at a Notion workspace, and is still
/// signed in to the backend afterwards - because the two are separate
/// servers with separate credentials, and a source switch is not a sign-out.
///
/// The service owns the order and the one-at-a-time rule; the wiring owns
/// what "make this target live" means, because that is a question about the
/// container and not about the sources.
///
/// **The wiring names the target; the coordinator checks.** The registry
/// has to name the target before the tree is rebuilt, because the rebuilt
/// router has to capture the *new* source's capabilities - so that is the
/// wiring's job, and it happens inside the switch. The coordinator does not
/// activate anything itself: it checks that the wiring did, and reports a
/// switch that did not happen as a failure. Two owners would mean two
/// announcements of one switch, and the readers that follow the active
/// source - the reading marks - would clear themselves twice for one switch.
class SourceSwitchService {
  SourceSwitchService({
    required this.registry,
    required this.applyTarget,
    required this.persistTarget,
  });

  /// The sources this launch holds, and which one is active.
  final ContentSourceRegistry registry;

  /// Makes [target] the live source: opens the scope that belongs to it and
  /// closes the one that belonged to the source it replaces.
  ///
  /// Throwing means the target was not applied, and the app stays where it
  /// was. A [SourceSwitchRefusal] is a refusal rather than a failure: the
  /// target is not configured, so nothing was attempted.
  ///
  /// **When it returns without throwing, the target is the active source.**
  /// That is the wiring's part of the job, and it happens inside the switch:
  /// the registry has to name the target before the tree comes back, or the
  /// tree is built around the source that was just left.
  final Future<void> Function(ContentSourceTarget target) applyTarget;

  /// Files [target] as the active one, so the next launch comes up there.
  ///
  /// Best effort: a target that could not be written down is still applied
  /// now - the reader asked for this source, and the next launch falling back
  /// to the backend is a smaller harm than the switch not happening at all.
  final Future<void> Function(ContentSourceTarget target) persistTarget;

  bool _busy = false;

  /// Whether a switch is running right now.
  bool get isSwitching => _busy;

  /// Switches the app to [target], or explains why it did not happen.
  ///
  /// A second request while a switch is running is refused rather than
  /// queued: the reader asked for one thing, and running two switches would
  /// leave the app on whichever happened to finish last.
  Future<SourceSwitchOutcome> switchTo(ContentSourceTarget target) async {
    if (_busy) {
      AppLogger.debug('a source switch is already running; refusing it');
      return SourceSwitchOutcome.switchInProgress;
    }
    _busy = true;
    try {
      await applyTarget(target);
      // The wiring activated the target before the tree came back. If it did
      // not, the app is still reading the source it was reading - whatever
      // the scope work says - so the switch did not happen, and saying so is
      // the honest answer.
      if (registry.activeTarget != target) {
        AppLogger.error(
          'the content source switch did not activate ${target.wireName}',
        );
        return SourceSwitchOutcome.failed;
      }
      try {
        await persistTarget(target);
      } on Object catch (error, stackTrace) {
        AppLogger.error(
          'filing the active content source failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
      return SourceSwitchOutcome.switched;
    } on SourceSwitchRefusal catch (refusal) {
      AppLogger.debug('the source switch was refused: ${refusal.code}');
      return SourceSwitchOutcome.notConfigured;
    } on Object catch (error, stackTrace) {
      AppLogger.error(
        'switching the content source failed',
        error: error,
        stackTrace: stackTrace,
      );
      return SourceSwitchOutcome.failed;
    } finally {
      _busy = false;
    }
  }
}

/// The outcome of the source switch that was just attempted, for the tree that
/// comes after it.
///
/// Same reason [lastBackendSwitchOutcome] exists, and it applies harder here: a
/// source switch drops and rebuilds the scope that holds the screen which asked
/// (the workspace's own client, stores and token live in it), so the sheet that
/// offered the choice is gone by the time the answer is known. Filing the
/// outcome outside the widget is what lets "the switch did not happen, and this
/// is what was missing" be said at all.
///
/// Null means there is nothing to report. Whoever says it consumes it, so the
/// sentence is heard once rather than by every tree that comes next.
final ValueNotifier<SourceSwitchOutcome?> lastSourceSwitchOutcome =
    ValueNotifier<SourceSwitchOutcome?>(null);
