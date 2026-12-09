import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:flutter/foundation.dart';

/// What a backend switch attempt did.
///
/// Every answer but [switched] means *nothing changed*: the app is still
/// talking to the origin it was talking to, with the session it had and the
/// text it had. A switch that half-happened would be the worst of the
/// outcomes - a new origin with the old origin's rows still on screen.
enum BackendSwitchOutcome {
  /// The origin is not in the compiled-in allowlist: nothing changed.
  notAllowed,

  /// Another switch is already running: nothing changed.
  ///
  /// One switch at a time (ADR 0012). Two switches at once would sign the
  /// reader out twice and race each other over the same container - and the
  /// loser of that race would be the origin the app ends up talking to.
  switchInProgress,

  /// The unsaved text could not be written to the disk: nothing changed.
  bufferNotSaved,

  /// The session could not be removed from storage: nothing changed, and the
  /// account may come back on the next launch.
  sessionNotCleared,

  /// The new origin could not be applied: nothing changed.
  ///
  /// The apply step is the one that replaces the container, so it is the one
  /// that can leave the app half-way. It puts the previous container back
  /// before it reports the failure, which is what makes "the switch did not
  /// happen" and "the app still talks to the origin it talked to" the same
  /// fact (ADR 0012).
  applyFailed,

  /// The switch happened.
  switched,
}

/// The outcome of the switch that was just attempted, for the tree that comes
/// after it.
///
/// A switch replaces the whole app tree: every singleton in it belongs to the
/// origin the app was talking to, so the screen that asked for the switch does
/// not survive to report what happened. The outcome is kept here instead, and
/// the tree that replaces the old one says it - "the switch did not happen
/// and you have been signed out of the backend you were using" is the answer
/// the reader most needs, and it cannot be said by a screen that is gone.
///
/// Null means there is nothing to report.
final ValueNotifier<BackendSwitchOutcome?> lastBackendSwitchOutcome =
    ValueNotifier<BackendSwitchOutcome?>(null);

/// The step a backend switch was in when it stopped (ADR 0012).
///
/// The stages are the steps of the contract, in the order the contract fixes
/// them: the allowlist, the unsaved buffers, the session, the new origin, and
/// - when the new origin could not be applied - the rollback that puts the
/// old one back.
///
/// [refused] is the one that is not a step: the request never started,
/// because another switch held the coordinator. It is named anyway, because
/// a record that says only "the result was switchInProgress" does not say
/// *why* - and "why" is what a reader who says "the app ignored my tap" is
/// asking for.
///
/// A stage names *where* a switch stopped. It never carries the error's own
/// text: an error message can embed a token, and a stage ends up in a log a
/// human reads.
enum BackendSwitchStage {
  /// Checking the target against the compiled-in allowlist.
  allowlist,

  /// Writing the unsaved buffers to their local slots.
  flush,

  /// Removing the session from storage.
  signOut,

  /// Replacing the remote layer with the new origin's.
  apply,

  /// Putting the previous origin back after a failed apply.
  rollback,

  /// The request was refused: another switch was already running.
  ///
  /// Nothing happened - the app is exactly where it was - but the reader who
  /// says "the app ignored my tap" deserves an answer, and this is it.
  refused,
}

/// Thrown when the container could not be rebuilt for a new origin.
///
/// The apply step is the only step that can leave the app half-way, so this
/// is the one error that says *where* the app ended up: [rolledBack] answers
/// whether the previous container is back.
///
/// The cause is kept for the log and never printed. An error's own text can
/// embed anything the app promised not to write down.
class BackendSwitchFailure implements Exception {
  const BackendSwitchFailure({
    required this.stage,
    required this.rolledBack,
    this.cause,
  });

  /// Which step could not be completed.
  final BackendSwitchStage stage;

  /// Whether the app is back on the origin it was on.
  ///
  /// True means the previous container is back: the app is exactly where it
  /// was, and the failure belongs to the switch the reader asked for. False
  /// means there is no container to render, and the root has to say so
  /// instead of building a tree out of registrations that are not there.
  final bool rolledBack;

  /// The error that started it.
  final Object? cause;

  @override
  String toString() =>
      'BackendSwitchFailure(stage: ${stage.name}, rolledBack: $rolledBack)';
}

/// One backend switch, as a structured record.
///
/// The fields are the ones a support question needs and nothing else: the
/// two origins, when the switch started, how long it took, what it ended as,
/// which step stopped it, whether the old origin was put back, and the
/// generation the container was on.
///
/// There is no error text in it, on purpose. An error's own message can carry
/// a token, a password or a URL with a query string, and this record is
/// written where a human reads it.
class BackendSwitchRecord {
  const BackendSwitchRecord({
    required this.from,
    required this.to,
    required this.startedAt,
    required this.elapsedMs,
    required this.result,
    required this.generation,
    this.failureStage,
    this.rolledBack = false,
  });

  /// The origin the app was talking to, when the switch knew one.
  final Uri? from;

  /// The origin the switch was heading for.
  final Uri to;

  /// When the switch started.
  final DateTime startedAt;

  /// How long the switch took.
  final int elapsedMs;

  /// What the switch ended as.
  final BackendSwitchOutcome result;

  /// Which step stopped it; null when the switch went through.
  ///
  /// A refused request never started, so it has no step of the contract to
  /// name: [BackendSwitchStage.refused] says the request was turned away.
  final BackendSwitchStage? failureStage;

  /// Whether the previous container was put back.
  final bool rolledBack;

  /// The generation the container is on after the switch.
  final int generation;

  /// The record as one line of key=value pairs.
  ///
  /// The origins are written as scheme, host and port only, so a path, a
  /// query string, a fragment or a credential cannot reach the log whatever
  /// the caller handed in.
  String toLogLine() {
    final parts = <String>[
      'backend switch',
      'from=${_safeOrigin(from)}',
      'to=${_safeOrigin(to)}',
      'started=${startedAt.toIso8601String()}',
      'elapsed=${elapsedMs}ms',
      'result=${result.name}',
      'failureStage=${failureStage?.name ?? 'none'}',
      'rolledBack=$rolledBack',
      'generation=$generation',
    ];
    return parts.join(' ');
  }
}

/// The origin as it is safe to write down.
///
/// Only the scheme, the host and the port. A path, a query string, a fragment
/// or a credential in the URI cannot reach the log this way, even if a caller
/// hands one in.
String _safeOrigin(Uri? uri) {
  if (uri == null) return '-';
  try {
    return uri.origin;
  } on Object {
    // An origin that cannot be written down safely is written down as
    // nothing: a missing origin in a log beats an origin with a token in
    // it.
    return '-';
  }
}

/// The one backend switch that may run at a time (ADR 0012).
///
/// The switch service lives in the disposable remote scope, so a mutex on the
/// service instance would last exactly as long as the scope it is registered
/// in - and a successful switch throws that scope away. This coordinator
/// belongs to the *root* container instead, so "one switch at a time" is a
/// fact about the app and not about one scope.
///
/// What it holds:
///
/// * one switch at a time, so two switches cannot sign the reader out twice
///   or race each other over the same container;
/// * the origin the app is talking to and the generation it is on, so the
///   record can say which backend the app was on when the switch started;
/// * the structured record of the last switch, which is what the log line
///   and the diagnostics entry are written from.
///
/// The order of the steps is the contract, and it is the reverse of what is
/// convenient:
///
/// 1. The target must be in the compiled-in allowlist. A released build may
///    only be pointed at an origin its publisher named.
/// 2. Every unsaved buffer must reach the disk. A switch that throws away
///    the text the reader was typing is worse than a switch that does not
///    happen.
/// 3. The current origin's session must be gone from storage. The local
///    clear is a hard requirement - a token that survived would be sent to a
///    server that never issued it. The server-side revocation is
///    best-effort and happens elsewhere; it is not what this step waits for.
/// 4. Only then is the new origin applied.
///
/// The steps are separate callbacks so the sequence can be tested without a
/// container, and so the composition root can decide what "apply" means for
/// the launch it built.
class BackendSwitchCoordinator {
  BackendSwitchCoordinator({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// The wall clock, injectable so a test can pin a record's timings.
  final DateTime Function() _clock;

  /// Whether a switch is running.
  ///
  /// Set before the switch starts and cleared when it ends, so a request
  /// that arrives in between is refused rather than run beside it.
  bool _busy = false;

  /// The origin the running switch is heading for.
  Uri? _runningTo;

  /// The origin the app was talking to the last time a switch was applied.
  Uri? _current;

  /// The origin the app is talking to, as this coordinator last saw it.
  Uri? get currentOrigin => _current;

  /// Records the origin the app is talking to.
  ///
  /// The launch tells the coordinator which origin it started on, so the
  /// record of the first switch can name the origin it came from; a rebuild
  /// tells it again, because a switch that was rolled back leaves the app on
  /// the previous origin - and a record that names the wrong origin is worse
  /// than one that names none.
  void adoptOrigin(Uri origin) => _current = origin;

  /// How many switches have been applied to the container.
  int _generation = 0;

  /// The generation of the container.
  ///
  /// It moves only when a switch has been *applied*: a switch that failed
  /// and was rolled back left the container exactly where it was.
  int get generation => _generation;

  /// The last switch, as a record.
  BackendSwitchRecord? _lastRecord;

  /// The last switch, as a record.
  BackendSwitchRecord? get lastRecord => _lastRecord;

  /// Whether a switch is running right now.
  bool get isSwitching => _busy;

  /// The origin the running switch is heading for.
  Uri? get switchingTo => _runningTo;

  /// Switches the app to [origin], or explains why it did not happen.
  ///
  /// A second request while a switch is running is refused rather than
  /// queued: the reader asked for one thing, and running two switches would
  /// sign them out twice and leave the app on whichever origin happened to
  /// finish last.
  ///
  /// A refused request changes nothing and still leaves a record: it is a
  /// request that was answered, and a reader who says "the app ignored my
  /// tap" deserves an answer.
  Future<BackendSwitchOutcome> switchTo({
    required Uri origin,
    required ApiOriginAllowlist allowlist,
    required Future<bool> Function() flushPendingBuffers,
    required Future<bool> Function() signOut,
    required Future<void> Function(Uri origin) applyOrigin,
  }) {
    if (_busy) {
      AppLogger.debug(
        'a backend switch is already running; refusing the second one',
      );
      // The request is refused, but it is still a request, so it gets its
      // own record. Nothing else happens here: the running switch keeps
      // the coordinator to itself, and the unsaved text, the session and
      // the container are not touched.
      _write(_refusedRecord(origin));
      return Future.value(BackendSwitchOutcome.switchInProgress);
    }
    _busy = true;
    _runningTo = origin;
    final startedAt = _clock();
    return _switch(
      origin: origin,
      allowlist: allowlist,
      flushPendingBuffers: flushPendingBuffers,
      signOut: signOut,
      applyOrigin: applyOrigin,
      startedAt: startedAt,
    ).whenComplete(() {
      _busy = false;
      _runningTo = null;
    });
  }

  /// The record of a request that was refused because another switch was
  /// running.
  ///
  /// The switch never started, so there is no step it stopped at, nothing
  /// was put back and it took no time: [BackendSwitchStage.refused] says
  /// the request was turned away, and the generation stays where it was
  /// because no container was replaced.
  BackendSwitchRecord _refusedRecord(Uri origin) {
    return BackendSwitchRecord(
      from: _current,
      to: origin,
      startedAt: _clock(),
      elapsedMs: 0,
      result: BackendSwitchOutcome.switchInProgress,
      failureStage: BackendSwitchStage.refused,
      rolledBack: false,
      generation: _generation,
    );
  }

  /// The switch itself, with the record written when it ends.
  Future<BackendSwitchOutcome> _switch({
    required Uri origin,
    required ApiOriginAllowlist allowlist,
    required Future<bool> Function() flushPendingBuffers,
    required Future<bool> Function() signOut,
    required Future<void> Function(Uri origin) applyOrigin,
    required DateTime startedAt,
  }) async {
    var stage = BackendSwitchStage.allowlist;
    var rolledBack = false;
    // The origin the app is on *now*: the record names where the switch
    // came from, and a successful switch moves the app before the record
    // is written.
    final from = _current;

    /// Runs one step and remembers which step it was.
    ///
    /// A step that throws counts as a step that failed: the switch stops
    /// there, and the reason goes to the log rather than to the reader.
    Future<bool> step(
      BackendSwitchStage which,
      Future<bool> Function() body,
    ) async {
      stage = which;
      try {
        return await body();
      } catch (error, stackTrace) {
        AppLogger.error(
          'the ${which.name} step of the backend switch failed',
          error: error,
          stackTrace: stackTrace,
        );
        return false;
      }
    }

    // The default is only ever seen if something unforeseen throws: the
    // switch then did not happen, which is what `applyFailed` says.
    var result = BackendSwitchOutcome.applyFailed;
    try {
      if (!allowlist.allows(origin)) {
        result = BackendSwitchOutcome.notAllowed;
      } else if (!await step(BackendSwitchStage.flush, flushPendingBuffers)) {
        result = BackendSwitchOutcome.bufferNotSaved;
      } else if (!await step(BackendSwitchStage.signOut, signOut)) {
        result = BackendSwitchOutcome.sessionNotCleared;
      } else {
        stage = BackendSwitchStage.apply;
        try {
          await applyOrigin(origin);
          _current = origin;
          _generation += 1;
          result = BackendSwitchOutcome.switched;
        } on BackendSwitchFailure catch (failure) {
          // The apply step is the only one that can leave the app half-way,
          // and it says so: whether the previous origin is back is the one
          // fact the reader's next screen depends on.
          stage = failure.stage;
          rolledBack = failure.rolledBack;
          result = BackendSwitchOutcome.applyFailed;
        } catch (error, stackTrace) {
          AppLogger.error(
            'applying the new backend origin failed',
            error: error,
            stackTrace: stackTrace,
          );
          result = BackendSwitchOutcome.applyFailed;
        }
      }
    } catch (error, stackTrace) {
      // Nothing is expected to escape the steps above - each one catches its
      // own failure - but a switch that threw must not take the screen that
      // asked for it down with it.
      AppLogger.error(
        'the backend switch failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _write(
        BackendSwitchRecord(
          from: from,
          to: origin,
          startedAt: startedAt,
          elapsedMs: _clock().difference(startedAt).inMilliseconds,
          result: result,
          failureStage: result == BackendSwitchOutcome.switched ? null : stage,
          rolledBack: rolledBack,
          generation: _generation,
        ),
      );
    }
    return result;
  }

  /// Writes the record: to the log always, and to the diagnostics buffer
  /// when the switch did not go through.
  ///
  /// The diagnostics buffer is a buffer of *failures*, and a switch that
  /// failed is the failure a reader is most likely to report.
  void _write(BackendSwitchRecord record) {
    _lastRecord = record;
    AppLogger.debug(record.toLogLine());
    if (record.result == BackendSwitchOutcome.switched) return;
    AppLogger.backendSwitch(
      from: _safeOrigin(record.from),
      to: _safeOrigin(record.to),
      result: record.result.name,
      stage: record.failureStage?.name ?? 'none',
      rolledBack: record.rolledBack,
      elapsedMs: record.elapsedMs,
      generation: record.generation,
    );
  }
}

/// Switches the app from one backend origin to another (ADR 0012).
///
/// The service is the *caller's* half of the switch: it holds the four
/// things a switch needs - the allowlist, the unsaved buffers, the session
/// and the way this launch applies an origin - and hands them to the
/// [coordinator], which is where the order and the "one at a time" rule
/// live.
///
/// The split is not bookkeeping. The service is registered in the disposable
/// remote scope, and the scope it can fall back to is the origin that scope
/// was built for; the coordinator is registered in the root container, so it
/// outlives the scope a switch replaces. A mutex kept on the service would
/// have died with the scope it was guarding.
class BackendSwitchService {
  BackendSwitchService({
    required this.allowlist,
    required this.flushPendingBuffers,
    required this.signOut,
    required this.applyOrigin,
    required this.coordinator,
  });

  /// The origins this build may switch to.
  final ApiOriginAllowlist allowlist;

  /// Writes every unsaved buffer to its local slot; answers false when the
  /// write failed.
  final Future<bool> Function() flushPendingBuffers;

  /// Removes the current origin's session from storage; answers whether a
  /// restart could bring it back.
  final Future<bool> Function() signOut;

  /// Rebuilds the app's remote layer for [origin].
  ///
  /// Throwing means the origin was not applied. The contract is that a
  /// throwing apply leaves the app on the origin it was on: the caller
  /// restores the previous container before the error comes back here.
  final Future<void> Function(Uri origin) applyOrigin;

  /// The one switch that may run at a time.
  final BackendSwitchCoordinator coordinator;

  /// Switches to [origin], or explains why it did not happen.
  Future<BackendSwitchOutcome> switchTo(Uri origin) => coordinator.switchTo(
    origin: origin,
    allowlist: allowlist,
    flushPendingBuffers: flushPendingBuffers,
    signOut: signOut,
    applyOrigin: applyOrigin,
  );
}
