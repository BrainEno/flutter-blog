import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:get_it/get_it.dart';

/// The container for a launch without `API_BASE_URL` (see `StartupMode`).
///
/// It registers the database and then exactly the modules the [sources]
/// registry provides in the device shape - which today means device preferences
/// (theme and language) and the Local library, and means it because those are
/// the rows whose source is the device. Nothing here lists no-wave modules to
/// *avoid*: the registry has no no-wave source, so no no-wave module is asked
/// for, and the API client, the session manager and the auth bloc are simply
/// absent, so resolving one fails loudly instead of quietly touching the
/// network.
void registerLocalOnlyModules(
  GetIt locator,
  AppDatabase database,
  ContentSourceRegistry sources,
) {
  locator.registerLazySingleton(() => database);
  for (final register in deviceModulesFor(sources)) {
    register(locator, database);
  }
}
