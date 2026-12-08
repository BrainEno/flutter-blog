import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:get_it/get_it.dart';

/// The container for a launch without `API_BASE_URL` (see `StartupMode`).
///
/// It registers the database and then exactly the modules the [sources]
/// registry provides in the device shape - which today means device preferences
/// (theme and language), the Local library and the reader's own choices, and
/// means it because those are the rows whose source is the device. Nothing
/// here lists no-wave modules to *avoid*: the registry has no no-wave source,
/// so no no-wave module is asked for, and the API client, the session manager
/// and the auth bloc are simply absent, so resolving one fails loudly instead
/// of quietly touching the network.
///
/// The device modules are the same ones the full launch registers in its root
/// container, read from the same table, so the two launch shapes cannot drift
/// apart (ADR 0009).
void registerLocalOnlyModules(
  GetIt locator,
  AppDatabase database,
  ContentSourceRegistry sources,
) {
  registerLaunchStorage(locator, database);
  registerDeviceModules(
    locator,
    database,
    modules: deviceModulesFor(sources),
  );
}
