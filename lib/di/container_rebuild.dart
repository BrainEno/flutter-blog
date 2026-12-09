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
    await drop();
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
      await drop();
      failure = await _restore(previousOrigin, build);
      rethrow;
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
