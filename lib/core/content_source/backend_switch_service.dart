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

/// Switches the app from one backend origin to another (ADR 0012).
///
/// The order is the contract, and it is the reverse of what is convenient:
///
/// 1. The target must be in the compiled-in allowlist. A released build may
///    only be pointed at an origin its publisher named.
/// 2. Every unsaved buffer must reach the disk. A switch that throws away the
///    text the reader was typing is worse than a switch that does not happen.
/// 3. The current origin's session must be gone from storage. The local clear
///    is a hard requirement - a token that survives would be sent to a server
///    that never issued it. The server-side revocation is best-effort and
///    happens elsewhere; it is not what this step waits for.
/// 4. Only then is the new origin applied.
///
/// The steps are separate callbacks so the service can be tested without a
/// container, and so the composition root can decide what "apply" means for
/// the launch it built.
class BackendSwitchService {
  const BackendSwitchService({
    required this.allowlist,
    required this.flushPendingBuffers,
    required this.signOut,
    required this.applyOrigin,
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

  /// Switches to [origin], or explains why it did not happen.
  Future<BackendSwitchOutcome> switchTo(Uri origin) async {
    if (!allowlist.allows(origin)) {
      return BackendSwitchOutcome.notAllowed;
    }
    if (!await flushPendingBuffers()) {
      return BackendSwitchOutcome.bufferNotSaved;
    }
    if (!await signOut()) {
      return BackendSwitchOutcome.sessionNotCleared;
    }
    try {
      await applyOrigin(origin);
    } catch (error, stackTrace) {
      // The apply step is the only one that can leave the app half-way: it
      // replaces the container. It restores the previous one before it
      // reports the failure, so the outcome below is honest: the app is
      // still on the origin it was on.
      AppLogger.error(
        'applying the new backend origin failed',
        error: error,
        stackTrace: stackTrace,
      );
      return BackendSwitchOutcome.applyFailed;
    }
    return BackendSwitchOutcome.switched;
  }
}
