import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/app_preferences_module.dart';
import 'package:belog/di/local_library_module.dart';
import 'package:get_it/get_it.dart';

/// The container for a launch without `API_BASE_URL` (see `StartupMode`).
///
/// Registers exactly what the Local source needs: the database, device
/// preferences (theme and language) and the Local library. It does not
/// register the API client, the session manager or any no-wave module, so
/// resolving a no-wave type in this mode fails loudly instead of quietly
/// touching the network.
void registerLocalOnlyModules(GetIt locator, AppDatabase database) {
  locator.registerLazySingleton(() => database);
  registerAppPreferences(locator, database);
  registerLocalLibraryModule(locator, database);
}
