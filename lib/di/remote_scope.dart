import 'dart:io';

import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/di/container_rebuild.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:get_it/get_it.dart';

/// The name of the disposable scope that holds one origin's remote layer.
const String kRemoteScopeName = 'remote';

/// Opens the remote scope for [apiOrigin]: the layer, and the scope around it.
///
/// This is ADR 0012's "only the no-wave layer is rebuilt". The scope holds
/// the session, the HTTP client, the connection checker and every module that
/// talks to the backend, and a runtime backend switch throws the whole scope
/// away and builds it again for the new origin. The device half - the
/// database, the theme, the language, the Local library, the reader's own
/// choices - stays in the root container, because none of it belongs to an
/// origin.
///
/// Two things follow from the scope being disposable, and both are the point:
///
/// * the namespaced stores are built inside it, so they are rebuilt with the
///   new origin's namespace and the app cannot read the old backend's rows
///   under the new backend's name (ADR 0002);
/// * the session, the client and the signed-in user go with it, so nothing
///   that belonged to the old origin survives the switch.
Future<void> openRemoteScope({
  required GetIt locator,
  required Uri apiOrigin,
  required AppDatabase database,
  required Directory documentsDirectory,
  required ContentSourceRegistry registry,
  required Uri? webBaseUrl,
}) async {
  final remote = await openRemoteLayer(
    apiOrigin: apiOrigin,
    database: database,
    // The probe's path belongs to the source, not to the origin, so it is the
    // same for every backend this build may talk to.
    probePath: registry.source(ContentSourceId.nowave)?.probePath ?? '',
  );
  await registerRemoteScope(
    locator: locator,
    remote: remote,
    apiOrigin: apiOrigin,
    database: database,
    documentsDirectory: documentsDirectory,
    registry: registry,
    webBaseUrl: webBaseUrl,
  );
}

/// Registers [remote] and everything that belongs to it in the disposable
/// scope.
///
/// The layer is handed in rather than opened here, so the scope's own
/// behaviour can be exercised without the platform's secure storage - the
/// layer is the part that needs a device, the scope is the part that needs
/// a container.
///
/// The registry's remote entry moves first, so the namespace the source line
/// prints is the namespace the stores are about to be filed under.
Future<void> registerRemoteScope({
  required GetIt locator,
  required RemoteLayer remote,
  required Uri apiOrigin,
  required AppDatabase database,
  required Directory documentsDirectory,
  required ContentSourceRegistry registry,
  required Uri? webBaseUrl,
}) async {
  registry.replaceRemoteOrigin(apiOrigin: apiOrigin, webBaseUrl: webBaseUrl);
  final context = DependencyContext(
    database: database,
    apiBaseUrl: apiOrigin,
    apiClient: remote.apiClient,
    sessionManager: remote.sessionManager,
    documentsDirectory: documentsDirectory,
  );
  locator.pushNewScope(
    scopeName: kRemoteScopeName,
    init: (scoped) {
      // The eager registration: it owns the shared HTTP client, so it is
      // made before the modules and closes the client when the scope goes.
      scoped.registerSingleton<ConnectionChecker>(
        remote.connectivity,
        dispose: (_) => remote.dispose(),
      );
      registerRemoteModules(
        scoped,
        context,
        modules: remoteModulesFor(registry),
      );
      // The switch itself lives in the scope it replaces, so the origin it
      // can fall back to is the origin this scope was built for.
      registerBackendSwitch(
        scoped,
        applyOrigin: (origin) => rebuildContainerFor(
          origin,
          previousOrigin: apiOrigin,
          drop: () => dropRemoteScope(locator),
          build: (next) => openRemoteScope(
            locator: locator,
            apiOrigin: next,
            database: database,
            documentsDirectory: documentsDirectory,
            registry: registry,
            webBaseUrl: webBaseUrl,
          ),
        ),
      );
    },
  );
}

/// Throws the remote scope away.
///
/// Only the remote scope: the launch's own storage, the device features and
/// the content-source registry stay, because they do not belong to an origin
/// (ADR 0012). The database in particular stays open - the rows inside it
/// are filed under the namespace of the origin that wrote them, so the file
/// does not have to be reopened to change which rows are visible.
///
/// A scope that is not there is not an error: a launch without a backend has
/// no remote scope, and a rollback that has already dropped it must not
/// fail on the second drop.
Future<void> dropRemoteScope(GetIt locator) async {
  if (!locator.hasScope(kRemoteScopeName)) return;
  await locator.dropScope(kRemoteScopeName);
}
