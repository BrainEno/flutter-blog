import 'dart:io';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source_target_store.dart';
import 'package:belog/core/content_source/pending_buffer_writer.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/l10n/content_locale.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/l10n/locale_preference_store.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/core/theme/theme_preference_store.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/di/content_source_module.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/scope_names.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/domain/repositories/notion_block_mapper.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:belog/features/auth/auth_session_sync.dart';
import 'package:belog/features/auth/data/datasources/auth_remote_data_source.dart';
import 'package:belog/features/auth/domain/repositories/account_editorial_repository.dart';
import 'package:belog/features/auth/domain/repositories/account_security_repository.dart';
import 'package:belog/features/auth/domain/repositories/auth_repository.dart';
import 'package:belog/features/auth/domain/repositories/password_recovery_repository.dart';
import 'package:belog/features/auth/domain/usecases/current_user.dart';
import 'package:belog/features/auth/domain/usecases/request_password_reset.dart';
import 'package:belog/features/auth/domain/usecases/reset_password.dart';
import 'package:belog/features/auth/domain/usecases/user_login.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_out.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_up.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/auth/presentation/bloc/editorial_capacity_cubit.dart';
import 'package:belog/features/blog/data/datasources/blog_local_data_source.dart';
import 'package:belog/features/blog/data/datasources/blog_remote_data_source.dart';
import 'package:belog/features/blog/data/datasources/category_remote_data_source.dart';
import 'package:belog/features/blog/data/datasources/comment_remote_data_source.dart';
import 'package:belog/features/blog/data/publish/publish_queue_runner.dart';
import 'package:belog/features/blog/data/publish/publish_queue_service.dart';
import 'package:belog/features/blog/domain/notion_export/notion_export.dart';
import 'package:belog/features/blog/domain/notion_import/notion_import.dart';
import 'package:belog/features/blog/domain/read_aloud/read_aloud_settings.dart';
import 'package:belog/features/blog/domain/reader/reader_text_size.dart';
import 'package:belog/features/blog/domain/repositories/blog_draft_store.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/repositories/category_repository.dart';
import 'package:belog/features/blog/domain/repositories/comment_draft_store.dart';
import 'package:belog/features/blog/domain/repositories/comment_repository.dart';
import 'package:belog/features/blog/domain/repositories/featured_shelf_repository.dart';
import 'package:belog/features/blog/domain/repositories/publish_queue_drainer.dart';
import 'package:belog/features/blog/domain/repositories/publish_queue_store.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/domain/repositories/taxonomy_admin_repository.dart';
import 'package:belog/features/blog/domain/usecases/comment.dart';
import 'package:belog/features/blog/domain/usecases/delete_blog.dart';
import 'package:belog/features/blog/domain/usecases/upload_article_image.dart';
import 'package:belog/features/blog/domain/usecases/get_all_blogs.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_category.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_tag.dart';
import 'package:belog/features/blog/domain/usecases/get_author_articles.dart';
import 'package:belog/features/blog/domain/usecases/get_blog_by_id.dart';
import 'package:belog/features/blog/domain/usecases/get_blogs_by_poster.dart';
import 'package:belog/features/blog/domain/usecases/get_categories.dart';
import 'package:belog/features/blog/domain/usecases/get_deleted_blogs.dart';
import 'package:belog/features/blog/domain/usecases/get_my_article_editions.dart';
import 'package:belog/features/blog/domain/usecases/get_my_articles.dart';
import 'package:belog/features/blog/domain/usecases/get_related_articles.dart';
import 'package:belog/features/blog/domain/usecases/get_user_liked_blogs.dart';
import 'package:belog/features/blog/domain/usecases/is_blog_liked.dart';
import 'package:belog/features/blog/domain/usecases/offline_library.dart';
import 'package:belog/features/blog/domain/usecases/resolve_tag.dart';
import 'package:belog/features/blog/domain/usecases/restore_deleted_blog.dart';
import 'package:belog/features/blog/domain/usecases/search_blogs.dart';
import 'package:belog/features/blog/domain/usecases/toggle_like_blog.dart';
import 'package:belog/features/blog/domain/usecases/update_blog.dart';
import 'package:belog/features/blog/domain/usecases/upload_blog.dart';
import 'package:belog/features/blog/domain/views/article_view_recorder.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_by/blog_by_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_liked/blog_liked_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_search/blog_search_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_upload/blog_upload_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/categories/categories_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/category_articles/category_articles_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/offline_library/offline_library_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/publish_queue/publish_queue_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/recycle_bin/recycle_bin_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/tag_articles/tag_articles_bloc.dart';
import 'package:belog/features/blog/presentation/read_aloud/speech_coordinator.dart';
import 'package:belog/features/blog/presentation/viewer/reader_text_size_controller.dart';
import 'package:belog/features/blog/presentation/search/recent_searches.dart';
import 'package:belog/features/blog/presentation/viewer/reading_marks.dart';
import 'package:belog/features/messages/domain/repositories/message_repository.dart';
import 'package:belog/features/messages/domain/services/message_participant_names.dart';
import 'package:belog/features/messages/presentation/bloc/message_inbox_cubit.dart';
import 'package:belog/features/messages/presentation/bloc/message_thread_cubit_factory.dart';
import 'package:belog/features/messages/presentation/bloc/message_unread_badge_cubit.dart';
import 'package:belog/features/notifications/domain/repositories/notification_repository.dart';
import 'package:belog/features/notifications/presentation/bloc/notification_badge_cubit.dart';
import 'package:belog/features/notifications/presentation/bloc/notification_inbox_cubit.dart';
import 'package:belog/features/user/presentation/bloc/user_edit/user_edit_bloc.dart';
import 'package:belog/features/user/data/datasources/author_relationship_remote_data_source.dart';
import 'package:belog/features/user/data/datasources/author_remote_data_source.dart';
import 'package:belog/features/user/data/datasources/author_search_remote_data_source.dart';
import 'package:belog/features/user/data/datasources/user_remote_data_source.dart';
import 'package:belog/features/user/domain/repositories/account_session_repository.dart';
import 'package:belog/features/user/domain/repositories/author_relationship_repository.dart';
import 'package:belog/features/user/domain/repositories/author_repository.dart';
import 'package:belog/features/user/domain/repositories/author_search_repository.dart';
import 'package:belog/features/user/domain/repositories/user_repository.dart';
import 'package:belog/features/user/domain/usecases/author.dart';
import 'package:belog/features/user/domain/usecases/browse_authors.dart';
import 'package:belog/features/user/domain/usecases/edit_user_usecase.dart';
import 'package:belog/features/user/domain/usecases/export_user_data.dart';
import 'package:belog/features/user/domain/usecases/get_author_relationships.dart';
import 'package:belog/features/user/domain/usecases/get_user_media_library_page.dart';
import 'package:belog/features/user/domain/usecases/search_authors.dart';
import 'package:drift/native.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/source_files.dart';

/// The real container, built from the real modules (#304).
///
/// `service_locator_registration_test.dart` proves that every resolved type is
/// at least *named* in the wiring. This file goes further: it registers every
/// module from `lib/di/` on a fresh container - against an in-memory database
/// and an offline HTTP client - and resolves every registered type, so a
/// factory that asks for something nobody registered fails here instead of
/// as a red screen on the page that needs it.
///
/// The table below is checked against the modules' source in both
/// directions: a new registration without a row, or a row whose registration
/// was removed, fails the "table matches the modules" test.
const Map<String, _Row<Object>> _resolutions = {
  'AccountEditorialRepository': _Row<AccountEditorialRepository>(),
  'AccountSecurityRepository': _Row<AccountSecurityRepository>(),
  'AccountSessionRepository': _Row<AccountSessionRepository>(),
  'AppDatabase': _Row<AppDatabase>(),
  'AppUserCubit': _Row<AppUserCubit>(),
  'EditorialCapacityCubit': _Row<EditorialCapacityCubit>(),
  'AuthBloc': _Row<AuthBloc>(),
  'AuthRemoteDataSource': _Row<AuthRemoteDataSource>(),
  'AuthRepository': _Row<AuthRepository>(),
  'AuthSessionSync': _Row<AuthSessionSync>(),
  // The runtime backend switch (ADR 0012). It lives in the remote scope,
  // because the origin it can fall back to is the origin that scope was
  // built for.
  'BackendSwitchService': _Row<BackendSwitchService>(),
  // The coordinator that keeps one switch at a time. It lives in the root
  // container, because the rule has to outlive the scope a switch replaces.
  'BackendSwitchCoordinator': _Row<BackendSwitchCoordinator>(),
  'AuthorRelationshipRemoteDataSource':
      _Row<AuthorRelationshipRemoteDataSource>(),
  'AuthorRelationshipRepository': _Row<AuthorRelationshipRepository>(),
  'AuthorRemoteDataSource': _Row<AuthorRemoteDataSource>(),
  'AuthorRepository': _Row<AuthorRepository>(),
  'AuthorSearchRemoteDataSource': _Row<AuthorSearchRemoteDataSource>(),
  'AuthorSearchRepository': _Row<AuthorSearchRepository>(),
  'BlogBloc': _Row<BlogBloc>(),
  'BlogByBloc': _Row<BlogByBloc>(),
  'BlogDraftStore': _Row<BlogDraftStore>(),
  'BlogLikedBloc': _Row<BlogLikedBloc>(),
  'BlogLocalDataSource': _Row<BlogLocalDataSource>(),
  'BlogRemoteDataSource': _Row<BlogRemoteDataSource>(),
  'BlogRepository': _Row<BlogRepository>(),
  'FeaturedShelfRepository': _Row<FeaturedShelfRepository>(),
  'BlogSearchBloc': _Row<BlogSearchBloc>(),
  'BlogUploadBloc': _Row<BlogUploadBloc>(),
  'BrowseAuthors': _Row<BrowseAuthors>(),
  'CategoriesCubit': _Row<CategoriesCubit>(),
  'CategoryArticlesBloc': _Row<CategoryArticlesBloc>(),
  'CategoryRemoteDataSource': _Row<CategoryRemoteDataSource>(),
  'CategoryRepository': _Row<CategoryRepository>(),
  'ClearOfflineLibrary': _Row<ClearOfflineLibrary>(),
  'CommentDraftStore': _Row<CommentDraftStore>(),
  'CommentRemoteDataSource': _Row<CommentRemoteDataSource>(),
  'CommentRepository': _Row<CommentRepository>(),
  'ConnectionChecker': _Row<ConnectionChecker>(),
  'ContentLocale': _Row<ContentLocale>(),
  'CreateComment': _Row<CreateComment>(),
  'CurrentUser': _Row<CurrentUser>(),
  'DeleteBlog': _Row<DeleteBlog>(),
  'DeleteComment': _Row<DeleteComment>(),
  // The device's own copy of the identity, and the bridge that publishes the
  // origin's account into it (ADR 0012).
  'DeviceIdentity': _Row<DeviceIdentity>(),
  'DeviceIdentityBridge': _Row<DeviceIdentityBridge>(),
  'EditUserUseCase': _Row<EditUserUseCase>(),
  'ExportUserData': _Row<ExportUserData>(),
  'FollowAuthor': _Row<FollowAuthor>(),
  'GetAllBlogs': _Row<GetAllBlogs>(),
  'GetArticlesByCategory': _Row<GetArticlesByCategory>(),
  'GetArticlesByTag': _Row<GetArticlesByTag>(),
  'GetAuthorArticles': _Row<GetAuthorArticles>(),
  'GetAuthorProfile': _Row<GetAuthorProfile>(),
  'GetAuthorRelationships': _Row<GetAuthorRelationships>(),
  'GetBlogById': _Row<GetBlogById>(),
  'GetBlogsByPoster': _Row<GetBlogsByPoster>(),
  'GetCategories': _Row<GetCategories>(),
  'GetCategory': _Row<GetCategory>(),
  'GetComments': _Row<GetComments>(),
  'GetDeletedBlogs': _Row<GetDeletedBlogs>(),
  'GetMyArticleEditions': _Row<GetMyArticleEditions>(),
  'GetMyArticles': _Row<GetMyArticles>(),
  'GetOfflineLibrary': _Row<GetOfflineLibrary>(),
  'GetRelatedArticles': _Row<GetRelatedArticles>(),
  'GetUserLikedBlogs': _Row<GetUserLikedBlogs>(),
  'GetUserMediaLibraryPage': _Row<GetUserMediaLibraryPage>(),
  'IsBlogLiked': _Row<IsBlogLiked>(),
  'LocaleBloc': _Row<LocaleBloc>(),
  'LocalePreferenceStore': _Row<LocalePreferenceStore>(),
  'MessageInboxCubit': _Row<MessageInboxCubit>(),
  'MessageParticipantNames': _Row<MessageParticipantNames>(),
  'MessageRepository': _Row<MessageRepository>(),
  'MessageThreadCubitFactory': _Row<MessageThreadCubitFactory>(),
  'MessageUnreadBadgeCubit': _Row<MessageUnreadBadgeCubit>(),
  'NotificationBadgeCubit': _Row<NotificationBadgeCubit>(),
  'NotificationInboxCubit': _Row<NotificationInboxCubit>(),
  'NotificationRepository': _Row<NotificationRepository>(),
  'NotionExportRepository': _Row<NotionExportRepository>(),
  'NotionImportRepository': _Row<NotionImportRepository>(),
  // The Notion credential: a token in the platform's secure storage. It
  // belongs to the device half, because a switch outlives the scopes it
  // replaces.
  'NotionCredentialStore': _Row<NotionCredentialStore>(),
  // The Notion data source id: configuration, not a credential, so it lives
  // in the app's own metadata.
  'NotionSourceSettings': _Row<NotionSourceSettings>(),
  // The write-back a person watches: the ledger below wrapped in the agreement the
  // confirmation screen was built from. Scope-only for the same reason - it borrows the
  // scope's sender, and through it the workspace's credential, so a root-container
  // resolve would be a writer outliving the workspace it was meant for. Its lifecycle is
  // asserted in notion_scope_test.dart.
  // The body mapping the confirmation screen counts its price from: it is Notion's block
  // vocabulary, so it lives in the data layer behind a domain port, and it is registered
  // with the scope because that is where the write-back's own objects are.
  'NotionBlockMapper': _Row<NotionBlockMapper>(scopeOnly: true),
  'NotionArticleWriter': _Row<NotionArticleWriter>(scopeOnly: true),
  'NotionWriteRepository': _Row<NotionWriteRepository>(scopeOnly: true),
  // The name of the source the reader pointed the app at.
  'ContentSourceTargetStore': _Row<ContentSourceTargetStore>(),
  // The switch between two sources. It lives in the root container, because
  // the rule it holds - one switch at a time - has to outlive the scopes a
  // switch replaces.
  'SourceSwitchService': _Row<SourceSwitchService>(),
  'NowaveApiClient': _Row<NowaveApiClient>(),
  'NowaveSessionManager': _Row<NowaveSessionManager>(),
  // The interface a route hands to a page-scoped bloc; registered as an alias
  // of the manager above, so the table has to keep both rows.
  'NowaveSessionIdentity': _Row<NowaveSessionIdentity>(),
  'OfflineLibraryCubit': _Row<OfflineLibraryCubit>(),
  'PasswordRecoveryRepository': _Row<PasswordRecoveryRepository>(),
  // The unsaved buffers a switch writes down before it changes the origin.
  'PendingBufferWriters': _Row<PendingBufferWriters>(),
  'LocalArticleRepository': _Row<LocalArticleRepository>(),
  // The copy side of the library: which row came from where, and the
  // copier, both reachable without an account and without a client.
  'ArticleProvenanceStore': _Row<ArticleProvenanceStore>(),
  'LocalArticleCopier': _Row<LocalArticleCopier>(),
  'LocalArticleExporter': _Row<LocalArticleExporter>(),
  'LocalArticleImporter': _Row<LocalArticleImporter>(),
  'LocalArticleMarkdownImporter': _Row<LocalArticleMarkdownImporter>(),
  'PublishQueueCubit': _Row<PublishQueueCubit>(),
  'PublishQueueDrainer': _Row<PublishQueueDrainer>(),
  'PublishQueueRunner': _Row<PublishQueueRunner>(),
  'PublishQueueService': _Row<PublishQueueService>(),
  'SqliteLocalArticleStore': _Row<SqliteLocalArticleStore>(),
  'PublishQueueStore': _Row<PublishQueueStore>(),
  'ReadAloudPreferences': _Row<ReadAloudPreferences>(),
  'ReaderTextSizeController': _Row<ReaderTextSizeController>(),
  'ReaderTextSizeStore': _Row<ReaderTextSizeStore>(),
  'ReadingHistoryStore': _Row<ReadingHistoryStore>(),
  'ReadingMarks': _Row<ReadingMarks>(),
  'RecentSearches': _Row<RecentSearches>(),
  'RecordArticleView': _Row<RecordArticleView>(),
  'RecycleBinBloc': _Row<RecycleBinBloc>(),
  'RequestPasswordReset': _Row<RequestPasswordReset>(),
  'ResetPassword': _Row<ResetPassword>(),
  'ResolveTag': _Row<ResolveTag>(),
  'RestoreDeletedBlog': _Row<RestoreDeletedBlog>(),
  'SearchAuthors': _Row<SearchAuthors>(),
  'SearchBlogs': _Row<SearchBlogs>(),
  'SpeechCoordinator': _Row<SpeechCoordinator>(),
  'TagArticlesBloc': _Row<TagArticlesBloc>(),
  'TaxonomyAdminRepository': _Row<TaxonomyAdminRepository>(),
  'ThemeBloc': _Row<ThemeBloc>(),
  'ThemePreferenceStore': _Row<ThemePreferenceStore>(),
  'ToggleLikeBlog': _Row<ToggleLikeBlog>(),
  'UnfollowAuthor': _Row<UnfollowAuthor>(),
  'UpdateBlog': _Row<UpdateBlog>(),
  'UploadArticleImage': _Row<UploadArticleImage>(),
  'UploadBlog': _Row<UploadBlog>(),
  'UserEditBloc': _Row<UserEditBloc>(),
  'UserLogin': _Row<UserLogin>(),
  'UserRemoteDataSource': _Row<UserRemoteDataSource>(),
  'UserRepository': _Row<UserRepository>(),
  'UserSignOut': _Row<UserSignOut>(),
  'UserSignUp': _Row<UserSignUp>(),
};

/// One registered type: resolves it, or asks whether it is registered at all.
class _Row<T extends Object> {
  const _Row({this.scopeOnly = false});

  /// True for the types that exist **only while a source's own scope is open**.
  ///
  /// This container is built from the launch's modules, which is the root plus a
  /// remote scope - the workspace scope is not open here, because opening it needs a
  /// credential this test has no business inventing. So such a row cannot be resolved
  /// from the root, and saying so is not a loophole: the row still has to exist for the
  /// both-directions test below (a registration with no row is still caught), and the
  /// scope that owns it resolves it in `test/unit/di/notion_scope_test.dart`.
  final bool scopeOnly;

  T resolve(GetIt locator) => locator<T>();

  bool isRegisteredOn(GetIt locator) => locator.isRegistered<T>();
}

class _Offline implements ConnectionChecker {
  @override
  Future<bool> get isConnected async => false;
}

class _MemoryStore implements NowaveSessionStore {
  NowaveSessionData? stored;

  @override
  Future<void> clear() async => stored = null;

  @override
  Future<NowaveSessionData?> read() async => stored;

  @override
  Future<void> write(NowaveSessionData session) async => stored = session;
}

/// The device modules of a launch that has every declared source.
///
/// [deviceModules] is itself derived from `sourceModules` and a registry, so
/// this test walks the list the app builds rather than a copy that can fall
/// behind.
final List<DatabaseModule> _fullLaunchDeviceModules = deviceModules;

/// The remote modules of the same launch: the ones that live in the
/// disposable scope a backend switch replaces.
final List<DependencyModule> _fullLaunchRemoteModules = remoteModules;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late Directory documents;
  late DependencyContext context;
  late List<GetIt> containers;
  late Uri baseUrl;
  late http.Client httpClient;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    documents = Directory.systemTemp.createTempSync('di_modules_test');
    httpClient = MockClient((request) async => http.Response('{}', 503));
    baseUrl = Uri.parse('https://api.example.invalid');
    final sessionManager = NowaveSessionManager(
      client: NowaveApiClient(baseUrl: baseUrl, httpClient: httpClient),
      store: _MemoryStore(),
    );
    context = DependencyContext(
      database: database,
      apiBaseUrl: baseUrl,
      apiClient: NowaveApiClient(
        baseUrl: baseUrl,
        authenticator: sessionManager,
        httpClient: httpClient,
      ),
      sessionManager: sessionManager,
      documentsDirectory: documents,
    );
    containers = [];
  });

  tearDown(() async {
    for (final locator in containers) {
      await locator.reset();
    }
    await database.close();
    documents.deleteSync(recursive: true);
  });

  /// A container wired the way `initDependencies` wires the app.
  ///
  /// Two containers, and the split is the contract ADR 0012 asks for: the
  /// launch's storage and the device modules live in the root container, and
  /// the remote modules live in the disposable scope a backend switch throws
  /// away. A resolution from the scope finds the scope's own registration
  /// first and the root's second, so the remote modules can still reach the
  /// database and the reader's own choices.
  GetIt build({List<DatabaseModule>? device, List<DependencyModule>? remote}) {
    final locator = GetIt.asNewInstance();
    containers.add(locator);
    registerLaunchStorage(locator, database);
    // The content sources, and with them the registry that owns the
    // namespace the device's rows are filed under: the composition root
    // registers it before the device modules, and so does this container.
    registerContentSources(locator, apiOrigin: baseUrl);
    registerDeviceModules(
      locator,
      database,
      modules: device ?? _fullLaunchDeviceModules,
    );
    locator.pushNewScope(
      scopeName: kRemoteScopeName,
      init: (scoped) {
        scoped.registerSingleton<ConnectionChecker>(_Offline());
        scoped.registerSingleton<ApiOriginAllowlist>(
          ApiOriginAllowlist(origins: [baseUrl], defaultOrigin: baseUrl),
        );
        registerRemoteModules(
          scoped,
          context,
          modules: remote ?? _fullLaunchRemoteModules,
        );
        registerBackendSwitch(scoped, applyOrigin: (_) async {});
      },
    );
    return locator;
  }

  /// Resolves every row of the table and returns what failed to resolve.
  /// Blocs and cubits are closed afterwards: some start loading as soon as
  /// they are built, and the database must outlive that work.
  Future<List<String>> resolveAll(GetIt locator) async {
    final failures = <String>[];
    final built = <Object>[];
    for (final entry in _resolutions.entries) {
      if (entry.value.scopeOnly) {
        // Registered inside a scope that is not open in this container; see [_Row].
        continue;
      }
      try {
        built.add(entry.value.resolve(locator));
      } catch (error) {
        failures.add('${entry.key}: $error');
      }
    }
    await pumpEventQueue(times: 50);
    for (final instance in built.whereType<BlocBase<Object?>>()) {
      await instance.close();
    }
    return failures;
  }

  test('every registered type resolves from the real modules', () async {
    final failures = await resolveAll(build());
    expect(
      failures,
      isEmpty,
      reason:
          'these registrations throw when resolved, so the page that needs '
          'them would fail at build time:\n${failures.join('\n')}',
    );
  });

  test('lazy singletons are shared and factories are not', () async {
    final locator = build();
    expect(identical(locator<AppDatabase>(), locator<AppDatabase>()), isTrue);
    expect(identical(locator<AppDatabase>(), database), isTrue);
    expect(
      identical(locator<NowaveSessionManager>(), context.sessionManager),
      isTrue,
    );
    // The UI starts sends through the domain port, which must be the very
    // runner the background service drives - not a second queue worker.
    expect(
      identical(locator<PublishQueueDrainer>(), locator<PublishQueueRunner>()),
      isTrue,
    );
    // The lists' reading marks only stay current if every history write
    // passes through them.
    expect(
      identical(locator<ReadingHistoryStore>(), locator<ReadingMarks>()),
      isTrue,
    );
    // The identity a bloc fences its writes with has to be the very session the
    // manager owns, or two `identityChanges` subscriptions drift apart and a
    // write keeps going after the account changed.
    expect(
      identical(
        locator<NowaveSessionIdentity>(),
        locator<NowaveSessionManager>(),
      ),
      isTrue,
    );
    // One list for the whole app, so a search made on one tab is offered
    // on the next.
    expect(
      identical(locator<RecentSearches>(), locator<RecentSearches>()),
      isTrue,
    );
    // Every comment box writes through one queue, so two articles saving
    // at once cannot drop each other's draft.
    expect(
      identical(locator<CommentDraftStore>(), locator<CommentDraftStore>()),
      isTrue,
    );
    expect(
      identical(locator<BlogRepository>(), locator<BlogRepository>()),
      isFalse,
    );
    await resolveAll(locator);
  });

  test('module order does not matter: reversed modules resolve too', () async {
    final failures = await resolveAll(
      build(
        device: _fullLaunchDeviceModules.reversed.toList(),
        remote: _fullLaunchRemoteModules.reversed.toList(),
      ),
    );
    expect(failures, isEmpty, reason: failures.join('\n'));
  });

  test('registering a module twice fails loudly instead of rewiring', () {
    final locator = GetIt.asNewInstance();
    containers.add(locator);
    registerDeviceModules(locator, database, modules: _fullLaunchDeviceModules);
    expect(
      () => registerDeviceModules(
        locator,
        database,
        modules: _fullLaunchDeviceModules,
      ),
      throwsA(isA<Error>()),
    );
  });

  test('registering a remote module twice fails loudly too', () {
    final locator = GetIt.asNewInstance();
    containers.add(locator);
    locator.pushNewScope(
      scopeName: kRemoteScopeName,
      init: (scoped) {
        registerRemoteModules(
          scoped,
          context,
          modules: _fullLaunchRemoteModules,
        );
        expect(
          () => registerRemoteModules(
            scoped,
            context,
            modules: _fullLaunchRemoteModules,
          ),
          throwsA(isA<Error>()),
        );
      },
    );
  });

  test('every device module registers something and none overlap', () {
    final seen = <String, int>{};
    for (var index = 0; index < _fullLaunchDeviceModules.length; index++) {
      final locator = GetIt.asNewInstance();
      containers.add(locator);
      _fullLaunchDeviceModules[index](locator, database);
      for (final name in _resolutions.keys) {
        if (!_resolutions[name]!.isRegisteredOn(locator)) continue;
        expect(
          seen[name],
          isNull,
          reason: '$name is registered by more than one module',
        );
        seen[name] = index;
      }
      expect(
        seen.containsValue(index),
        isTrue,
        reason: 'device module #$index registers nothing',
      );
    }
  });

  test('every remote module registers something and none overlap', () {
    final seen = <String, int>{};
    for (var index = 0; index < _fullLaunchRemoteModules.length; index++) {
      final locator = GetIt.asNewInstance();
      containers.add(locator);
      locator.pushNewScope(
        scopeName: kRemoteScopeName,
        init: (scoped) => _fullLaunchRemoteModules[index](scoped, context),
      );
      for (final name in _resolutions.keys) {
        if (!_resolutions[name]!.isRegisteredOn(locator)) continue;
        expect(
          seen[name],
          isNull,
          reason: '$name is registered by more than one module',
        );
        seen[name] = index;
      }
      expect(
        seen.containsValue(index),
        isTrue,
        reason: 'remote module #$index registers nothing',
      );
    }
  });

  test('the table matches the modules in both directions', () {
    final registered = _registeredTypeNames();
    expect(registered.length, greaterThan(100));
    expect(
      registered.difference(_resolutions.keys.toSet()),
      isEmpty,
      reason: 'registered in lib/di but missing from the table',
    );
    expect(
      _resolutions.keys.toSet().difference(registered),
      isEmpty,
      reason: 'in the table but no longer registered by any module',
    );
  });
}

/// Every type the modules register, read from their source: the explicit
/// type argument when there is one, otherwise the constructed class.
Set<String> _registeredTypeNames() {
  const values = {
    'database': 'AppDatabase',
    'context.apiClient': 'NowaveApiClient',
    'context.sessionManager': 'NowaveSessionManager',
  };
  final registration = RegExp(
    r'register(?:Factory|LazySingleton|Singleton)(?:<(\w+)>)?\(\s*'
    r'(?://[^\n]*\n\s*)*\(\)\s*=>\s*(\w+(?:\.\w+)?)',
  );
  final names = <String>{'ConnectionChecker'};
  for (final file in dartFilesUnder('lib/di')) {
    for (final match in registration.allMatches(file.readAsStringSync())) {
      final value = match.group(2)!;
      names.add(match.group(1) ?? values[value] ?? value);
    }
  }
  return names;
}
