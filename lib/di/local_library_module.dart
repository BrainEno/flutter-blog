import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/local_library_export.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:get_it/get_it.dart';

/// The Local article library (device-only). It takes the database and
/// nothing else: no API client and no session, so it cannot reach no-wave
/// even by accident. Pages build their cubits from the repository.
void registerLocalLibraryModule(GetIt locator, AppDatabase database) {
  locator
    ..registerLazySingleton<SqliteLocalArticleStore>(
      () => SqliteLocalArticleStore(database),
    )
    ..registerLazySingleton<LocalArticleRepository>(
      () => LocalArticleRepositoryImpl(locator<SqliteLocalArticleStore>()),
    )
    // Exporting writes a file and opens the share sheet: no client, no
    // session, so the Local-only container has it too.
    ..registerLazySingleton<LocalArticleExporter>(() => LocalLibraryExporter());
}

/// The [DependencyModule] form used by `appModules`: the Local source needs
/// only the database from the shared context.
void registerLocalLibraryFromContext(
  GetIt locator,
  DependencyContext context,
) => registerLocalLibraryModule(locator, context.database);
