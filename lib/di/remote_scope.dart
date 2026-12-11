import 'dart:io';

import 'package:belog/core/content_source/backend_switch_service.dart';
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
import 'package:belog/di/safe_dispose.dart';
import 'package:belog/di/scope_names.dart';
import 'package:get_it/get_it.dart';

import 'notion_scope.dart';

export 'scope_names.dart' show kRemoteScopeName;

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
  try {
    await registerRemoteScope(
      locator: locator,
      remote: remote,
      apiOrigin: apiOrigin,
      database: database,
      documentsDirectory: documentsDirectory,
      registry: registry,
      webBaseUrl: webBaseUrl,
    );
  } catch (_) {
    // The scope was never opened, so nothing else will release this layer:
    // its client, its probe and its session manager would stay alive for a
    // backend the app is not talking to.
    remote.dispose();
    rethrow;
  }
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
///
/// A scope that is already open is refused. Two remote scopes at once would
/// mean two origins live at the same time - two sessions, two clients, two
/// namespaces - and ADR 0012 allows exactly one. GetIt only guards the
/// duplicate name with an assertion, which a release build does not run, so
/// the rule is enforced here where it can be.
Future<void> registerRemoteScope({
  required GetIt locator,
  required RemoteLayer remote,
  required Uri apiOrigin,
  required AppDatabase database,
  required Directory documentsDirectory,
  required ContentSourceRegistry registry,
  required Uri? webBaseUrl,
}) async {
  if (locator.hasScope(kRemoteScopeName)) {
    throw StateError(
      'the remote scope is already open: only one origin may be live at a '
      'time (ADR 0012)',
    );
  }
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
        dispose: (_) => disposeSafely('the origin layer', remote.dispose),
      );
      registerRemoteModules(
        scoped,
        context,
        modules: remoteModulesFor(registry),
      );
      // The switch itself lives in the scope it replaces: the service holds
      // the allowlist and the session of the origin this scope was built
      // for. The origin it falls back to is not held here - it is read from
      // the registry when the switch is applied, because that is the only
      // answer that is true at that moment.
      registerBackendSwitch(
        scoped,
        applyOrigin: (origin) => rebuildContainerFor(
          origin,
          // The origin to fall back to is the one the app is on *now*, not
          // the one this scope was built for. A request made before an
          // earlier switch finished must roll back to where the app is, not
          // to where it was when the request was made - otherwise a stale
          // request would drag the app back to an origin the reader has
          // already left.
          previousOrigin: registry.source(ContentSourceId.nowave)?.origin,
          drop: () => dropRemoteScope(locator),
          build: (next) async {
            await openRemoteScope(
              locator: locator,
              apiOrigin: next,
              database: database,
              documentsDirectory: documentsDirectory,
              registry: registry,
              webBaseUrl: webBaseUrl,
            );
            // The workspace scope went with the old remote scope, because it
            // sits on top of it. It is opened again here, on top of the new
            // one, so the container agrees with the registry about which
            // source the app is reading.
            await restoreWorkspaceScope(locator);
          },
        ),
      );
    },
  );
  // The scope exists, so the app is on this origin now. The coordinator is
  // told, so the record of the next switch can name the origin it came
  // from - and a switch that was rolled back leaves the app on the previous
  // origin, which the rollback's own rebuild tells it about.
  locator<BackendSwitchCoordinator>().adoptOrigin(apiOrigin);
}

/// Throws the remote scope away.
///
/// Only the remote scope: the launch's own storage, the device features and
/// the content-source registry stay, because they do not belong to an origin
/// (ADR 0012). The database in particular stays open - the rows inside it
/// are filed under the namespace of the origin that wrote them, so the file
/// does not have to be reopened to change which rows are visible.
///
/// The workspace scope goes **first**, and that is not tidiness. GetIt keeps
/// its scopes in a stack and resolves a type from the innermost one
/// outwards, so the scope pushed last wins. A workspace scope left
/// underneath a rebuilt remote scope would be shadowed by the backend's own
/// registrations: the app would read the backend while the registry still
/// said it was reading a workspace. Dropping it together with the scope it
/// sits on keeps the order the two of them need.
///
/// A scope that is not there is not an error: a launch without a backend has
/// no remote scope, and a rollback that has already dropped it must not
/// fail on the second drop.
Future<void> dropRemoteScope(GetIt locator) async {
  await dropNotionScope(locator);
  if (!locator.hasScope(kRemoteScopeName)) return;
  await locator.dropScope(kRemoteScopeName);
}
