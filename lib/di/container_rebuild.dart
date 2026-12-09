import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:flutter/widgets.dart';

/// Rebuilds the remote layer for [origin], using [build] to assemble the new
/// one.
///
/// The *remote* layer, not the whole container: the launch's own storage, the
/// device features and the content-source registry do not belong to an origin
/// and survive the switch (ADR 0012). What is replaced is the disposable scope
/// that holds the session, the client and every module that talks to the
/// backend - and with it the stores that are filed under the origin's
/// namespace, which is why the origin has to be applied to the whole layer
/// rather than to the client alone.
///
/// The tree is taken away first and the scope is replaced afterwards, so no
/// widget is left holding a registration that is about to disappear.
///
/// A rebuild that fails leaves the app where it was. The half-built scope is
/// dropped and the scope is built again for [previousOrigin], so "the switch
/// did not happen" and "the app still talks to the origin it talked to" are
/// the same fact (ADR 0012). The `rebuilding` flag is cleared either way - a
/// rebuild that leaves the flag set takes the app tree away for good - and
/// the failure is published only when the previous scope could not be put
/// back, because that is the one state the app cannot recover from.
///
/// The one thing this function must never do is claim a container the app
/// does not have. There are three ways to end up without one, and each of
/// them says so:
///
/// * the old scope could not be released. Its registrations are disposed one
///   by one, and a disposal that failed leaves the scope half-alive: what is
///   left of it is unknown, so the app cannot be said to have a container,
///   and a second scope must not be built on top of it.
/// * the new scope could not be built *and* the half-built one could not be
///   released. The scope may still be registered, so the app would have two
///   origins live at once - which ADR 0012 forbids.
/// * the new scope could not be built and the previous one could not be put
///   back. There is nothing to render.
///
/// In every other case the previous origin is back, the failure belongs to
/// the switch the reader asked for, and the container's `failure` stays null.
///
/// [build] is handed in rather than imported: assembling a container is the
/// composition root's job, and a module that imported the composition root
/// would close a cycle the import gate forbids. [drop] is handed in for the
/// same reason: what a rebuild throws away is the caller's decision, and the
/// rebuild itself only owns the order.
///
/// [awaitFrame] is the seam the tests use to skip the frame the tree needs;
/// the production path waits for a real one.
Future<void> rebuildContainerFor(
  Uri origin, {
  required Future<void> Function() drop,
  required Future<void> Function(Uri origin) build,
  Uri? previousOrigin,
  Future<void> Function()? awaitFrame,
}) async {
  final start = containerStatus.value;
  containerStatus.value = ContainerStatus(
    generation: start.generation,
    rebuilding: true,
  );
  var generation = start.generation;
  String? failure;
  try {
    // One frame, so the tree below is really gone before the registrations it
    // holds are dropped.
    await (awaitFrame ?? _endOfFrame)();
    try {
      await drop();
    } catch (error, stackTrace) {
      AppLogger.error(
        'dropping the remote scope failed',
        error: error,
        stackTrace: stackTrace,
      );
      // The old scope is half-released: what is left of it is unknown, and a
      // second scope built on top of it would leave two origins live at
      // once. The app cannot be said to have a container.
      failure = 'the container could not be released';
      throw BackendSwitchFailure(
        stage: BackendSwitchStage.apply,
        rolledBack: false,
        cause: error,
      );
    }
    try {
      await build(origin);
    } catch (error, stackTrace) {
      AppLogger.error(
        'rebuilding the container for the new origin failed',
        error: error,
        stackTrace: stackTrace,
      );
      // The half-built scope is not a scope. It is dropped before the
      // rollback, or the rollback would find the failed attempt's
      // registrations already in place.
      var halfBuiltReleased = true;
      try {
        await drop();
      } catch (dropError, dropStackTrace) {
        AppLogger.error(
          'dropping the half-built scope failed',
          error: dropError,
          stackTrace: dropStackTrace,
        );
        halfBuiltReleased = false;
      }
      final restored = await _restore(previousOrigin, build);
      // The old origin is back only when the half-built scope is gone *and*
      // the previous one was built again: a scope that could not be
      // released may still be registered, and the app would then have two.
      final rolledBack = halfBuiltReleased && restored == null;
      if (!rolledBack) {
        failure = restored ?? 'the failed container could not be released';
      }
      throw BackendSwitchFailure(
        stage: rolledBack
            ? BackendSwitchStage.apply
            : BackendSwitchStage.rollback,
        rolledBack: rolledBack,
        cause: error,
      );
    }
    generation = start.generation + 1;
  } finally {
    containerStatus.value = ContainerStatus(
      generation: generation,
      rebuilding: false,
      failure: failure,
    );
  }
}

/// The frame the rebuild waits for.
///
/// It is a function rather than an inline `await` so a test can replace it:
/// the failure paths below are the ones that matter, and a test that has to
/// drive a real frame to reach them is a test that never reaches them.
Future<void> _endOfFrame() => WidgetsBinding.instance.endOfFrame;

/// Puts the previous scope back and reports why it could not be.
///
/// Null means the previous scope is back: the app is exactly where it
/// was, and the failure belongs to the switch the reader asked for, not to
/// the app. A message means there is no container to render, and the root
/// has to say so instead of building a tree out of missing registrations.
Future<String?> _restore(
  Uri? previousOrigin,
  Future<void> Function(Uri origin) build,
) async {
  if (previousOrigin == null) {
    return 'the container could not be rebuilt';
  }
  try {
    await build(previousOrigin);
    return null;
  } catch (error, stackTrace) {
    AppLogger.error(
      'restoring the previous container failed',
      error: error,
      stackTrace: stackTrace,
    );
    return 'the container could not be restored';
  }
}
