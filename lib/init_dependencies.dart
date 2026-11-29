import 'dart:io';

import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/network/api_origin_report.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/nowave/secure_nowave_session_store.dart';
import 'package:belog/core/nowave/session_store_migration.dart';
import 'package:belog/core/nowave/sqlite_nowave_session_store.dart';
import 'package:belog/core/secrets/app_secrets.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/boot/boot_plan.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/local_library_module.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// The app's one container. Pages resolve from it; tests build their own.
final serviceLocator = GetIt.instance;

/// The composition root: everything that must exist *before* the feature
/// modules can be registered.
///
/// It validates the compiled-in API origin, opens the database, opens the
/// session store, builds the one HTTP client and session manager, and
/// restores the session. Every feature's registrations live in `lib/di/`
/// (one file per feature, listed in `appModules`) so a new feature does not
/// edit this file (#304).
///
/// A missing or blank `API_BASE_URL` is a configuration, not a defect: it means
/// this install has no remote, so the no-wave half of the container is not built
/// at all and only the local article library is registered (see
/// `docs/local-library.md`). A *malformed* origin still fails, with the same
/// message as before, because a typo is exactly what the startup screen exists to
/// report. An unreadable storage fails in either mode.
///
/// [plan] overrides the compiled-in resolution; tests use it to build a
/// container in one mode or the other without rebuilding the binary.
Future<void> initDependencies({BootPlan? plan}) async {
  final resolved = plan ?? BootPlan.resolve(apiBaseUrl: AppSecrets.apiBaseUrl);
  final uri = resolved.hasRemoteApi ? resolved.requireApiBaseUrl() : null;

  // Say which backend this build targets before anything else can fail. The
  // origin is compiled in, so "it cannot connect" is usually answered by this
  // one line: a CI QA build carries `https://example.invalid`, and a
  // release/profile build cannot use a plain-HTTP origin at all. The same line
  // reaches the diagnostics report header (about page) for installed builds.
  if (uri != null) {
    AppLogger.debug(describeApiOrigin(uri, debugBuild: kDebugMode));
  }

  final directory = await getApplicationDocumentsDirectory();
  final database = AppDatabase.open(File('${directory.path}/belog.sqlite'));
  // Isar is no longer supported (#107). A leftover `default.isar` is left in
  // place untouched; tell the log once so a developer knows why local drafts
  // from a pre-SQLite build did not show up.
  if (await database.takeRetiredIsarNotice(directory)) {
    AppLogger.debug(
      'found default.isar but the Isar importer was removed; '
      'local drafts from that build are not imported',
    );
  }

  // The local-only container: the device's own storage, appearance and
  // language, and the library. There is deliberately no HTTP client, no session
  // store and no connection checker to construct, so nothing registered here
  // can reach the network - and no token can be missing from a path that does
  // not need one.
  if (uri == null) {
    AppLogger.debug(
      'no API origin compiled in; starting local-only (local article library, '
      'no network stack)',
    );
    serviceLocator.registerSingleton<BootPlan>(resolved);
    registerDeviceLocalState(serviceLocator, database);
    registerLocalLibraryStorage(serviceLocator, database);
    return;
  }

  // The no-wave session. Tokens live in the platform secure storage
  // (issue #46); the SQLite-backed store remains as the migration source
  // and the fallback when the secure store is unavailable. A small marker in
  // the SQLite metadata table says which of the two copies is current, so a
  // failed clear cannot resurrect an account and a broken keychain cannot
  // silently lose one (#102).
  final sessionStore = await openSessionStore(
    legacy: SqliteNowaveSessionStore(database),
    secure: const SecureNowaveSessionStore(),
    canary: const SecureNowaveSessionStore(
      key: SecureNowaveSessionStore.canaryKey,
    ),
    authority: SqliteSessionAuthorityStore(database),
  );
  final connectivity = ApiConnectionChecker(uri);
  final httpClient = http.Client();
  final sessionManager = NowaveSessionManager(
    client: NowaveApiClient(
      baseUrl: uri,
      httpClient: httpClient,
      connectivityEvidence: connectivity,
    ),
    store: sessionStore,
  );
  final apiClient = NowaveApiClient(
    baseUrl: uri,
    authenticator: sessionManager,
    httpClient: httpClient,
    connectivityEvidence: connectivity,
  );
  // The only eager registration: it owns the shared HTTP client, so it is
  // made before the modules and closes the client when the container resets.
  serviceLocator.registerSingleton<ConnectionChecker>(
    connectivity,
    dispose: (_) {
      connectivity.close();
      httpClient.close();
    },
  );
  await sessionManager.restore();

  serviceLocator.registerSingleton<BootPlan>(resolved);
  registerAppModules(
    serviceLocator,
    DependencyContext(
      database: database,
      apiBaseUrl: uri,
      apiClient: apiClient,
      sessionManager: sessionManager,
      documentsDirectory: directory,
    ),
  );
}

/// The startup mode the running container was built for.
///
/// A container wired by hand in a test may have no plan registered; resolving
/// from the compiled-in value then gives the same answer production would,
/// instead of inventing a remote that does not exist.
BootPlan get activeBootPlan {
  if (serviceLocator.isRegistered<BootPlan>()) {
    return serviceLocator<BootPlan>();
  }
  return BootPlan.resolve(apiBaseUrl: AppSecrets.apiBaseUrl);
}
