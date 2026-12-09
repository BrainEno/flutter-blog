import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/pending_buffer_writer.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

/// What the root has to know about the container.
///
/// [rebuilding] is the window in which the container is being replaced: the
/// tree below is taken away before the old registrations are dropped, so no
/// widget can ask a container that is half gone.
class ContainerStatus {
  const ContainerStatus({
    required this.generation,
    required this.rebuilding,
    this.failure,
  });

  /// How many times the container was rebuilt.
  final int generation;

  /// Whether a rebuild is in flight.
  final bool rebuilding;

  /// Why the last rebuild left the app without a container.
  ///
  /// Null is the ordinary case, including a rebuild that failed and was
  /// rolled back: the app is exactly where it was, and the switch screen
  /// reports the failed attempt itself. A message here means the previous
  /// container could not be put back, so there is nothing to render - the
  /// root shows the startup failure screen instead of building a tree out of
  /// registrations that are not there.
  final String? failure;
}

/// The container's status, as the root watches it.
final ValueNotifier<ContainerStatus> containerStatus =
    ValueNotifier<ContainerStatus>(
      const ContainerStatus(generation: 0, rebuilding: false),
    );

/// Builds the switch service for this container.
///
/// The three preconditions are the app's own, and each of them is a real
/// requirement rather than a formality:
///
/// * the unsaved text goes to the disk first, because a switch must not
///   throw away what the reader was writing;
/// * the session leaves the store, because a token that survived would be
///   sent to a server that never issued it;
/// * the container is rebuilt, because the storage namespace is derived from
///   the origin and every namespaced store is built with it.
///
/// The coordinator comes from the root container. The service itself lives in
/// the disposable remote scope, and a successful switch throws that scope
/// away - so a mutex kept on the service would have died with the scope it
/// was guarding, and the next switch would have started while the first was
/// still running.
///
/// [applyOrigin] is handed in rather than imported: rebuilding the container
/// means running the composition root again, and a module that imported the
/// composition root would close a cycle the import gate forbids.
BackendSwitchService backendSwitchServiceFor(
  GetIt locator, {
  required Future<void> Function(Uri origin) applyOrigin,
}) {
  final allowlist = locator<ApiOriginAllowlist>();
  final buffers = locator<PendingBufferWriters>();
  // Resolved from the root: the remote scope registers no coordinator of its
  // own, so this is the one instance the whole app shares - before a switch,
  // during it, and after the scope it replaced is gone.
  final coordinator = locator<BackendSwitchCoordinator>();
  return BackendSwitchService(
    allowlist: allowlist,
    flushPendingBuffers: buffers.flushAll,
    signOut: () async {
      final session = locator<NowaveSessionManager>();
      // A sign-out that could not remove the record from storage is not a
      // sign-out: the account would come back on the next launch. A
      // *disowned* record is residue rather than a session - the app cannot
      // restore it - so it does not block the switch.
      final result = await session.clearForSignOut();
      return result != SessionClearResult.failed;
    },
    applyOrigin: applyOrigin,
    coordinator: coordinator,
  );
}

/// Registers the switch service on [locator].
///
/// A launch without a remote source has no allowlist and nothing to switch
/// to, so the composition root registers this only for a launch that has an
/// origin. The service is a lazy singleton: it resolves the allowlist and
/// the session manager when it is first asked for, never while the container
/// is being assembled.
///
/// The coordinator is *not* registered here. It belongs to the root
/// container, because it has to outlive the scope this registration lives
/// in: a switch replaces the scope, and the next switch must still find the
/// first one finished.
void registerBackendSwitch(
  GetIt locator, {
  required Future<void> Function(Uri origin) applyOrigin,
}) {
  locator.registerLazySingleton<BackendSwitchService>(
    () => backendSwitchServiceFor(locator, applyOrigin: applyOrigin),
  );
}
