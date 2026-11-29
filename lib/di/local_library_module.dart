import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/repositories/local_article_repository_impl.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:get_it/get_it.dart';

/// The local-first article library: the source that needs no backend.
///
/// It is registered in *both* startup modes - an install that talks to no-wave
/// still writes locally first, and the day it stops talking to a server must not
/// be the day the author loses the library they had. Nothing here takes a
/// session, a fence or the API origin: [registerLocalLibraryStorage] is the whole
/// dependency list, which is the point.
void registerLocalLibraryModule(GetIt locator, DependencyContext context) =>
    registerLocalLibraryStorage(locator, context.database);

/// The storage half, so the local-only composition can register it without a
/// [DependencyContext] (there is no client or session to carry).
void registerLocalLibraryStorage(GetIt locator, AppDatabase database) {
  locator
    ..registerLazySingleton<SqliteLocalArticleStore>(
      () => SqliteLocalArticleStore(database),
    )
    ..registerLazySingleton<LocalArticleRepository>(
      () => LocalArticleRepositoryImpl(
        locator<SqliteLocalArticleStore>(),
      ),
    );
}
