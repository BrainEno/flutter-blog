import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/features/blog/data/local/local_article_files.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/notion/notion_api_client.dart';
import 'package:belog/features/blog/data/notion/notion_connection_manager.dart';
import 'package:belog/features/blog/data/notion/notion_token_store.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/data/sources/local_article_source.dart';
import 'package:belog/features/blog/data/sources/notion_article_source.dart';
import 'package:belog/features/blog/data/sources/nowave_article_source.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/sources/article_publisher.dart';
import 'package:belog/features/blog/domain/files/local_article_files_port.dart';
import 'package:belog/features/blog/domain/notion/notion_connection_port.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_sources.dart';
import 'package:belog/features/blog/domain/sources/local_article_store.dart';
import 'package:belog/features/blog/domain/sources/article_sync_service.dart';
import 'package:belog/features/blog/presentation/blocs/local_editor/local_editor_cubit.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:belog/features/blog/presentation/blocs/notion_settings/notion_settings_cubit.dart';
import 'package:belog/features/blog/presentation/blocs/source_hub/source_hub_cubit.dart';
import 'package:get_it/get_it.dart';

/// The unified content sources: the device's own articles, no-wave, and
/// Notion - each behind [ArticleSource], all reached through
/// [ArticleSourceManager].
///
/// The three are wired independently on purpose. Local needs nothing. no-wave
/// needs the existing authenticated [BlogRepository] and the session identity
/// the composition root already restored - this module does not sign anybody
/// in, refresh anything or read a token. Notion needs only its own integration
/// token, read from secure storage by [NotionConnectionManager] at the moment a
/// request is made.
///
/// A failure to construct any one of them must not stop the others, so the
/// Notion branch is registered as a lazy singleton that reports its own state
/// rather than throwing here: [NotionConnectionManager] starts disconnected and
/// only becomes connected after [NotionConnectionManager.restore] finds a token
/// the author stored earlier.
void registerSourcesModule(GetIt locator, DependencyContext context) {
  locator
    ..registerLazySingleton<SqliteLocalArticleStore>(
      () => SqliteLocalArticleStore(locator<AppDatabase>()),
    )
    ..registerLazySingleton<NotionTokenStore>(
      () => SecureNotionTokenStore(),
    )
    ..registerLazySingleton<NotionConnectionManager>(
      () => NotionConnectionManager(store: locator()),
    )
    ..registerLazySingleton(
      () => LocalArticleSource(locator<SqliteLocalArticleStore>()),
    );

  // no-wave is registered only when this boot has a backend. In a local-only
  // boot it is never registered at all, and `ArticleSourceManager` below
  // simply has one constructible source; that is why the manager falls back to
  // the device for a remembered remote choice instead of throwing.
  if (context.isNowaveEnabled) {
    locator.registerLazySingleton<NowaveArticleSource>(
      () => NowaveArticleSource(
        repository: locator<BlogRepository>(),
        identity: locator<NowaveSessionIdentity>(),
        // Read from the app-wide user state on every call: a sign-in, a
        // sign-out or an account switch is observed without this module
        // listening to anything or holding a stale id.
        myUserId: () {
          final state = locator<AppUserCubit>().state;
          return state is AppUserLoggedIn ? state.user.id : null;
        },
      ),
    );
  }

  locator
    ..registerLazySingleton<NotionArticleSource>(
      () => NotionArticleSource(
        connections: locator<NotionConnectionManager>(),
        clientBuilder: (token) => NotionApiClient(token: token),
      ),
    )
    ..registerLazySingleton<ArticleSourceManager>(
      () => ArticleSourceManager(
        database: locator<AppDatabase>(),
        sources: {
          ArticleSourceId.local: locator<LocalArticleSource>(),
          if (context.isNowaveEnabled)
            ArticleSourceId.nowave: locator<NowaveArticleSource>(),
          ArticleSourceId.notion: locator<NotionArticleSource>(),
        },
      ),
      dispose: (manager) => manager.dispose(),
    )
    // The ports the domain services and the cubits depend on. Same instances,
    // a second name: the data classes are what the factories above build, and
    // an interface type is what everything outside `data/` may import.
    ..registerLazySingleton<LocalArticleStore>(
      () => locator<SqliteLocalArticleStore>(),
    )
    ..registerLazySingleton<ArticleSources>(
      () => locator<ArticleSourceManager>(),
    )
    ..registerLazySingleton<LocalArticleFilesPort>(
      () => locator<LocalArticleFiles>(),
    )
    ..registerLazySingleton<NotionConnections>(
      () => locator<NotionConnectionManager>(),
    )
    ..registerLazySingleton<LocalArticleFiles>(
      () => LocalArticleFiles(store: locator()),
    )
    ..registerLazySingleton<ArticlePublisher>(
      () => ArticlePublisher(
        sources: locator<ArticleSourceManager>(),
        localStore: locator<SqliteLocalArticleStore>(),
      ),
    )
    ..registerFactory(
      () => SourceHubCubit(sources: locator<ArticleSourceManager>()),
    )
    ..registerFactory(
      () => LocalLibraryCubit(
        store: locator<SqliteLocalArticleStore>(),
        files: locator<LocalArticleFiles>(),
        publisher: locator<ArticlePublisher>(),
      ),
    )
    ..registerFactory(
      () => LocalEditorCubit(store: locator<SqliteLocalArticleStore>()),
    )
    ..registerFactory(
      () => NotionSettingsCubit(
        connections: locator<NotionConnectionManager>(),
        // The client implements `NotionSchemaGateway`; the cubit only sees the
        // four calls it makes, so it need not import the HTTP client.
        clientBuilder: (token) => NotionApiClient(token: token),
      ),
    )
    ..registerLazySingleton<ArticleSyncService>(
      () => ArticleSyncService(
        sources: locator<ArticleSourceManager>(),
        localStore: locator<SqliteLocalArticleStore>(),
      ),
    );
}
