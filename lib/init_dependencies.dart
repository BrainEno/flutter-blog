import 'dart:io';

import 'package:belog/boot/boot_mode.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/network/api_origin_report.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/network/offline_connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/nowave/secure_nowave_session_store.dart';
import 'package:belog/core/nowave/session_store_migration.dart';
import 'package:belog/core/nowave/sqlite_nowave_session_store.dart';
import 'package:belog/core/secrets/app_secrets.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:belog/di/app_modules.dart';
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
/// It reads the compiled configuration once ([BootConfiguration], which decides
/// whether this boot has a backend at all), opens the database, and then wires
/// one of two shapes:
///
/// * **[BootMode.nowave]** - the validated origin, the session store, the one
///   HTTP client and session manager, the restored session, and every feature
///   module. This is what the app always did.
/// * **[BootMode.localOnly]** - the database, the documents folder and an
///   always-offline [ConnectionChecker], then the modules that do not need a
///   backend. An author with no `API_BASE_URL` can still open the app and
///   write: ADR-0003 makes the device a source in its own right.
///
/// A *malformed* origin still throws, from the same validation as before: a
/// typo in `env.json` must not be read as a request for local-only. So does
/// unreadable storage. The boot sequence renders those failures; nothing here
/// swallows an exception to keep going.
///
/// Every feature's registrations live in `lib/di/` (one file per feature,
/// listed in `appModules`) so a new feature does not edit this file (#304).
Future<void> initDependencies({BootConfiguration? configuration}) async {
  final boot =
      configuration ??
      BootConfiguration.fromCompiledValue(AppSecrets.apiBaseUrl);
  final uri = boot.origin;

  // Say which backend this build targets before anything else can fail. The
  // origin is compiled in, so "it cannot connect" is usually answered by this
  // one line: a CI QA build carries `https://example.invalid`, and a
  // release/profile build cannot use a plain-HTTP origin at all. The same line
  // reaches the diagnostics report header (about page) for installed builds.
  // In local-only mode the line says why there is no backend, which is the
  // same question asked from the other side.
  if (uri != null) {
    AppLogger.debug(describeApiOrigin(uri, debugBuild: kDebugMode));
  } else {
    AppLogger.debug(boot.localOnlyReason ?? 'booting without a backend');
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

  // The router asks the container which boot shape it got, so it can build a
  // tree that does not reference a client that was never made.
  serviceLocator.registerSingleton<BootConfiguration>(boot);

  if (uri == null) {
    const connectivity = OfflineConnectionChecker();
    serviceLocator.registerSingleton<ConnectionChecker>(connectivity);
    registerAppModules(
      serviceLocator,
      DependencyContext.localOnly(
        database: database,
        documentsDirectory: directory,
        connectionChecker: connectivity,
      ),
    );
    return;
  }

  // `uri` is promoted to non-null by the check above: everything below this
  // line is the no-wave shape.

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

  registerAppModules(
    serviceLocator,
    DependencyContext(
      database: database,
      apiBaseUrl: uri,
      apiClient: apiClient,
      sessionManager: sessionManager,
      documentsDirectory: directory,
      connectionChecker: connectivity,
    ),
  );
}
