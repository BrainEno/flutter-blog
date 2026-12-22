import 'package:belog/boot/startup_mode.dart';
import 'package:belog/core/content_source/public_article_link.dart';
import 'package:belog/core/network/api_origin_report.dart';
import 'package:belog/core/secrets/app_secrets.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/app_preferences_module.dart';
import 'package:belog/di/content_source_module.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/local_only_modules.dart';
import 'package:belog/di/remote_scope.dart';
import 'package:belog/di/source_switch.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:get_it/get_it.dart';

/// The app's one container. Pages resolve from it; tests build their own.
final serviceLocator = GetIt.instance;

/// The composition root: everything that must exist *before* the feature
/// modules can be registered.
///
/// It validates the compiled-in API origin, opens the database, records the
/// launch's mode and its content sources, and hands the launch's storage to
/// the two halves of the container: the device half, which lives in the root
/// container, and the remote half, which lives in a disposable child scope
/// (ADR 0012). Every feature's registrations live in `lib/di/` so a new
/// feature does not edit this file (#304).
///
/// A missing API origin selects the local-only launch (see [StartupMode]); an
/// invalid one, or local storage that cannot be opened, throws and the boot
/// sequence renders that failure.
///
/// [apiOriginOverride] is the origin the app talks to for this launch. It
/// replaces the compiled-in origin; the compiled one stays the default a
/// later launch starts from.
Future<void> initDependencies({Uri? apiOriginOverride}) async {
  final configured = AppSecrets.apiBaseUrl;
  final mode = startupModeFor(configured);
  // Absent origin = local-only launch (no no-wave wiring at all). Present but
  // invalid origin still throws here: a broken config is never downgraded.
  // The `!` is the mode check doing its job - `startupModeFor` returns `nowave`
  // only for a value that is present - so "missing" cannot be decided twice.
  final uri =
      apiOriginOverride ??
      (mode == StartupMode.nowave ? parseApiBaseUrlSetting(configured!) : null);

  // Say which backend this build targets before anything else can fail. The
  // origin is compiled in, so "it cannot connect" is usually answered by this
  // one line: a CI QA build carries `https://example.invalid`, and a
  // release/profile build cannot use a plain-HTTP origin at all.
  if (uri == null) {
    AppLogger.debug('no API_BASE_URL: starting in local-only mode');
  } else {
    AppLogger.debug(describeApiOrigin(uri, debugBuild: kDebugMode));
  }

  final storage = await openLaunchStorage();
  try {
    await _wireLaunch(storage, uri);
  } catch (_) {
    // A container that was never finished must not keep the database file
    // open: the rollback of a failed switch, and the next launch, would find
    // it locked and fail for the wrong reason. A handle that does not close
    // cleanly is logged, not raised in place of the failure that is on its
    // way out.
    try {
      await storage.close();
    } on Object catch (closeError) {
      AppLogger.error('closing the storage failed', error: closeError);
    }
    rethrow;
  }
}

/// Wires the launch for [uri], which is null for a launch without a backend.
Future<void> _wireLaunch(LaunchStorage storage, Uri? uri) async {
  final database = storage.database;
  // The mode the app is actually running in. After a runtime switch this is
  // the switched-to origin, not the compiled one: the mode is a record of
  // what this launch talks to, and the launch now talks to something else.
  registerStartupMode(
    serviceLocator,
    uri == null ? StartupMode.localOnly : StartupMode.nowave,
  );
  // Which sources exist follows from the same parsed origin the mode was
  // chosen from, so nothing downstream has to re-derive it from `mode` - and
  // an origin that is present but invalid has already thrown above, so this
  // never sees a half-configured remote source (ADR 0009).
  // The same object decides which modules the launch assembles (P0-2's second
  // half), so neither branch keeps a feature list of its own.
  final sources = registerContentSources(
    serviceLocator,
    apiOrigin: uri,
    webBaseUrl: parseWebBaseUrl(AppSecrets.webBaseUrl),
    apiOrigins: AppSecrets.apiOrigins,
  );
  if (uri == null) {
    registerLocalOnlyModules(serviceLocator, database, sources);
    await restoreConfiguredSource(serviceLocator);
    return;
  }
  // The device half: the rows that belong to this device and not to an
  // origin. It lives in the root container, so a runtime backend switch
  // leaves it alone (ADR 0012).
  registerLaunchStorage(serviceLocator, database);
  registerDeviceModules(
    serviceLocator,
    database,
    modules: deviceModulesFor(sources),
  );
  // The remote half: one origin's layer, in a scope that can be thrown away
  // and built again for another origin.
  await openRemoteScope(
    locator: serviceLocator,
    apiOrigin: uri,
    database: database,
    documentsDirectory: storage.directory,
    registry: sources,
    webBaseUrl: parseWebBaseUrl(AppSecrets.webBaseUrl),
  );
  // The source the reader left the app on, when it is one this build can
  // read. A workspace is remembered across launches because nothing else in
  // the build knows about it; the backend's own origin is compiled in, so it
  // is never remembered.
  await restoreConfiguredSource(serviceLocator);
}
