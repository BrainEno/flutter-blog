import 'dart:async';

import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/design/components/no_wave_tab_bar.dart';
import 'package:belog/core/design/components/no_wave_end_mark.dart';
import 'package:belog/core/design/components/no_wave_running_head.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/l10n/content_locale.dart';
import 'package:belog/core/l10n/content_language.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/common/widgets/no_wave_action_row.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/features/auth/domain/repositories/account_security_repository.dart';
import 'package:belog/features/auth/domain/repositories/password_recovery_repository.dart';
import 'package:belog/features/auth/domain/usecases/request_password_reset.dart';
import 'package:belog/features/auth/domain/usecases/reset_password.dart';
import 'package:belog/features/auth/domain/email_verification.dart';
import 'package:belog/features/auth/presentation/pages/change_email_page.dart';
import 'package:belog/features/auth/presentation/pages/email_verification_page.dart';
import 'package:belog/features/auth/presentation/pages/change_password_page.dart';
import 'package:belog/features/auth/presentation/pages/password_recovery_page.dart';
import 'package:belog/features/auth/presentation/pages/password_reset_page.dart';
import 'package:belog/core/theme/app_theme_mode.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/core/theme/theme_preference_store.dart';
import 'package:belog/features/auth/domain/account_editorial_capacity.dart';
import 'package:belog/features/auth/domain/repositories/account_editorial_repository.dart';
import 'package:belog/features/auth/domain/repositories/auth_repository.dart';
import 'package:belog/features/auth/domain/usecases/current_user.dart';
import 'package:belog/features/auth/domain/usecases/user_login.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_out.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_up.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/auth/presentation/pages/login_page.dart';
import 'package:belog/features/auth/presentation/widgets/auth_primary_button.dart';
import 'package:belog/features/auth/presentation/bloc/editorial_capacity_cubit.dart';
import 'package:belog/features/user/presentation/pages/about_page.dart';
import 'package:belog/features/blog/data/datasources/blog_local_data_source.dart';
import 'package:belog/features/blog/data/datasources/blog_remote_data_source.dart';
import 'package:belog/features/blog/data/datasources/comment_remote_data_source.dart';
import 'package:belog/features/blog/data/models/blog_model.dart';
import 'package:belog/features/blog/data/repositories/blog_repository_impl.dart';
import 'package:belog/features/blog/data/repositories/comment_repository_impl.dart';
import 'package:belog/features/blog/domain/entities/article_editions.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/domain/entities/comment_page.dart';
import 'package:belog/features/blog/domain/entities/deleted_blog.dart';
import 'package:belog/features/blog/domain/offline_library/offline_library.dart';
import 'package:belog/features/blog/domain/usecases/delete_blog.dart';
import 'package:belog/features/blog/domain/usecases/get_deleted_blogs.dart';
import 'package:belog/features/blog/domain/usecases/restore_deleted_blog.dart';
import 'package:belog/features/blog/domain/usecases/get_all_blogs.dart';
import 'package:belog/features/blog/domain/usecases/comment.dart';
import 'package:belog/features/blog/domain/usecases/get_blog_by_id.dart';
import 'package:belog/features/blog/domain/usecases/get_related_articles.dart';
import 'package:belog/features/blog/domain/usecases/get_author_articles.dart';
import 'package:belog/features/blog/domain/usecases/get_blogs_by_poster.dart';
import 'package:belog/features/blog/domain/usecases/get_my_article_editions.dart';
import 'package:belog/features/blog/domain/usecases/get_my_articles.dart';
import 'package:belog/features/blog/domain/usecases/get_user_liked_blogs.dart';
import 'package:belog/features/blog/domain/usecases/is_blog_liked.dart';
import 'package:belog/features/blog/domain/usecases/offline_library.dart';
import 'package:belog/features/blog/domain/usecases/search_blogs.dart';
import 'package:belog/features/blog/domain/usecases/toggle_like_blog.dart';
import 'package:belog/features/blog/domain/usecases/update_blog.dart';
import 'package:belog/features/blog/domain/usecases/upload_blog.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_by/blog_by_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_liked/blog_liked_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_search/blog_search_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/offline_library/offline_library_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/blog_upload/blog_upload_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/recycle_bin/recycle_bin_bloc.dart';
import 'package:belog/features/blog/presentation/pages/blog_page.dart';
import 'package:belog/features/blog/presentation/pages/blog_viewer_page.dart';
import 'package:belog/features/blog/presentation/pages/saved_blogs_page.dart';
import 'package:belog/features/blog/presentation/pages/search_blog_page.dart';
import 'package:belog/features/blog/presentation/pages/offline_library_page.dart';
import 'package:belog/features/blog/presentation/pages/recycle_bin_page.dart';
import 'package:belog/features/blog/presentation/pages/user_blogs_page.dart';
import 'package:belog/features/blog/presentation/widgets/article_cover.dart';
import 'package:belog/features/blog/presentation/widgets/blog_card.dart';
import 'package:belog/features/blog/presentation/widgets/blog_grid_item.dart';
import 'package:belog/features/messages/presentation/bloc/message_unread_badge_cubit.dart';
import 'package:belog/features/notifications/domain/entities/app_notification.dart';
import 'package:belog/features/notifications/domain/entities/notification_page.dart';
import 'package:belog/features/notifications/domain/repositories/notification_repository.dart';
import 'package:belog/features/notifications/presentation/bloc/notification_badge_cubit.dart';
import 'package:belog/features/user/data/datasources/author_remote_data_source.dart';
import 'package:belog/features/user/data/models/author_profile_model.dart';
import 'package:belog/features/user/data/repositories/author_repository_impl.dart';
import 'package:belog/features/user/domain/usecases/author.dart';
import 'package:belog/features/user/domain/entities/author_relationship.dart';
import 'package:belog/features/user/domain/repositories/author_relationship_repository.dart';
import 'package:belog/features/user/domain/usecases/get_author_relationships.dart';
import 'package:belog/features/user/presentation/pages/author_page.dart';
import 'package:belog/features/user/presentation/pages/author_relationships_page.dart';
import 'package:belog/features/user/presentation/pages/profile_page.dart';
import 'package:belog/router/app_router.dart';
import 'package:belog/router/read_aloud_route_observers.dart';
import 'package:belog/router/route_observers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import '../support/locale_test_support.dart';
import '../support/message_fakes.dart';

/// The header the cross-language "my articles" list carries.
const _kEditionsHint = '每种语言最多列出 50 篇，按更新时间排序；同一篇文章的不同语言版本会各占一条。';

class MockBlogRemote extends Mock implements BlogRemoteDataSource {}

class MockBlogLocal extends Mock implements BlogLocalDataSource {}

class MockConnection extends Mock implements ConnectionChecker {}

class MockAuthRepository extends Mock implements AuthRepository {}

class MockAccountSecurity extends Mock implements AccountSecurityRepository {}

class MockPasswordRecovery extends Mock implements PasswordRecoveryRepository {}

class MockSessionManager extends Mock implements NowaveSessionManager {}

class MockCommentRemote extends Mock implements CommentRemoteDataSource {}

class MockAuthorRemote extends Mock implements AuthorRemoteDataSource {}

class MockAuthorRelationships extends Mock
    implements AuthorRelationshipRepository {}

/// The badge on the profile menu is page state; routing tests never sign in
/// through it, so it starts and stays empty instead of mocking the count
/// endpoint per test. The badge itself is covered by profile_page_test.
class SignedOutBadgeIdentity implements NowaveSessionIdentity {
  @override
  String? get activeUserId => null;

  @override
  String? get accessToken => null;

  @override
  int get sessionGeneration => 0;

  @override
  Stream<void> get identityChanges => const Stream<void>.empty();
}

class SilentNotifications implements NotificationRepository {
  @override
  Future<Either<Failure, int>> unreadCount({required WriteScope fence}) async =>
      right(0);

  @override
  Future<Either<Failure, NotificationPage>> list({
    required WriteScope fence,
    int limit = 50,
    String? cursor,
  }) async => right(const NotificationPage(items: [], nextCursor: null));

  @override
  Future<Either<Failure, AppNotification>> markRead(
    String id, {
    required WriteScope fence,
  }) async => throw UnimplementedError('the profile menu never marks a row');

  @override
  Future<Either<Failure, int>> markAllRead({required WriteScope fence}) async =>
      throw UnimplementedError('the profile menu never marks rows');
}

/// The editorial answer the profile menu reads (#377). `denied` on purpose: the
/// sweep covers the app as a reader sees it, and an extra menu row in every
/// persona would be a finding about this stub rather than about the app.
class SilentEditorialCapacity implements AccountEditorialRepository {
  int calls = 0;

  @override
  Future<Either<Failure, AccountEditorialCapacity>> readCapacity(
    WriteScope scope,
  ) async {
    calls++;
    return right(AccountEditorialCapacity.denied);
  }
}

class MemoryThemeStore implements ThemePreferenceStore {
  AppThemeMode mode = AppThemeMode.system;

  @override
  Future<AppThemeMode> load() async => mode;

  @override
  Future<void> save(AppThemeMode value) async => mode = value;
}

BlogModel sampleBlog(String id, String title, {bool isDraft = false}) =>
    BlogModel(
      id: id,
      title: title,
      content: '正文',
      posterId: 'author',
      imageUrl: '',
      tags: const ['诗歌'],
      updatedAt: DateTime.utc(2025),
      isDraft: isDraft,
    );

User sampleUser() => User(
  id: 'user',
  email: 'user@example.invalid',
  name: '测试用户',
  updatedAt: DateTime.utc(2024),
);

/// Builds the real widget tree with every service replaced by mocks, exactly
/// like [initDependencies] would register them in production.
class Harness {
  final MockBlogRemote remote = MockBlogRemote();
  final MockCommentRemote commentRemote = MockCommentRemote();
  final MockAuthorRemote authorRemote = MockAuthorRemote();
  final MockAuthorRelationships relationships = MockAuthorRelationships();
  final MockBlogLocal local = MockBlogLocal();
  final MockConnection connection = MockConnection();
  final MockAuthRepository authRepository = MockAuthRepository();
  final MockPasswordRecovery passwordRecovery = MockPasswordRecovery();

  /// The app-wide save signal, shared by every page's like bloc.
  final SavedArticlesChanges savedChanges = SavedArticlesChanges();
  late final ThemeBloc themeBloc;
  late final AppUserCubit appUserCubit;
  late final AuthBloc authBloc;
  AppRouterHandle? router;

  Harness() {
    // Every author page stubs the article read with `any(named: 'kind')`, and
    // mocktail needs a fallback for that enum. Registering it here rather than
    // in each `setUpAll` keeps every file that reuses this harness working:
    // only the file that declares the stub would otherwise register it.
    registerFallbackValue(BlogFeedKind.latest);
    when(() => connection.isConnected).thenAnswer((_) async => true);
    when(
      () => remote.getAllBlogs(page: 1),
    ).thenAnswer((_) async => <BlogModel>[]);
    when(
      () => remote.getBlogById(any()),
    ).thenAnswer((_) async => sampleBlog('abc', '深链文章'));
    when(
      () => remote.getUserLikedBlogs(any()),
    ).thenAnswer((_) async => <BlogModel>[]);
    when(
      () => remote.getRelatedArticles(any()),
    ).thenAnswer((_) async => <BlogModel>[]);
    when(
      () => commentRemote.getComments(any()),
    ).thenAnswer((_) async => CommentPage(items: const [], nextCursor: null));
    when(() => authorRemote.getAuthorProfile(any())).thenAnswer(
      (_) async => AuthorProfileModel(
        userId: 'author',
        displayName: '深链作者',
        followerCount: 1,
        updatedAt: DateTime.utc(2025),
      ),
    );
    // Every author page browses one page at a time; a test that needs rows
    // registers its own stub afterwards, which wins.
    when(
      () => remote.getAuthorArticles(
        any(),
        kind: any(named: 'kind'),
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((_) async => <BlogModel>[]);
    // "My articles" reads the account-scoped list, so every signed-in test
    // needs it stubbed even when it only walks past the page.
    when(
      () => remote.getMyArticles(userId: any(named: 'userId')),
    ).thenAnswer((_) async => <BlogModel>[]);
    when(
      () => remote.getMyArticleEditions(userId: any(named: 'userId')),
    ).thenAnswer(
      (_) async => const ArticleEditions(
        blogs: <Blog>[],
        locales: ['zh-CN', 'zh-TW', 'en'],
      ),
    );
    when(
      () => local.uploadLocalBlogs(blogs: any(named: 'blogs')),
    ).thenAnswer((_) async {});
    when(
      () => local.loadBlogs(
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
      ),
    ).thenAnswer((_) async => <BlogModel>[]);
    when(() => local.loadBlogById(any())).thenAnswer((_) async => null);
    when(
      () => authRepository.currentUser(),
    ).thenAnswer((_) async => Left(Failure('no session')));
    when(
      () => authRepository.logout(),
    ).thenAnswer((_) async => Right<Failure, void>(null));

    final repository = BlogRepositoryImpl(remote, local, connection);
    final sl = GetIt.instance;
    sl
      ..registerFactory<PasswordRecoveryRepository>(() => passwordRecovery)
      ..registerFactory<RequestPasswordReset>(
        () => RequestPasswordReset(passwordRecovery),
      )
      ..registerFactory<ResetPassword>(() => ResetPassword(passwordRecovery))
      ..registerLazySingleton<ContentLocale>(() => ContentLocale.instance)
      ..registerFactory(() => GetAllBlogs(repository))
      ..registerFactory(() => GetBlogById(repository))
      ..registerFactory(() => SearchBlogs(repository))
      ..registerFactory(() => GetOfflineLibrary(repository))
      ..registerFactory(() => ClearOfflineLibrary(repository))
      ..registerFactory(() => ToggleLikeBlog(repository))
      ..registerFactory(() => IsBlogLiked(repository))
      ..registerFactory(() => GetUserLikedBlogs(repository))
      ..registerFactory(() => UploadBlog(repository))
      ..registerFactory(() => UpdateBlog(repository))
      ..registerFactory(() => DeleteBlog(repository))
      ..registerFactory(() => GetBlogsByPoster(repository))
      ..registerFactory(() => GetAuthorArticles(repository))
      ..registerFactory(() => GetMyArticles(repository))
      ..registerFactory(() => GetMyArticleEditions(repository))
      ..registerFactory(() => GetRelatedArticles(repository))
      ..registerFactory(() => BlogBloc(getAllBlogs: sl<GetAllBlogs>()))
      ..registerFactory(() => BlogSearchBloc(searchBlogs: sl<SearchBlogs>()))
      ..registerFactory(
        () => OfflineLibraryCubit(
          getOfflineLibrary: sl<GetOfflineLibrary>(),
          clearOfflineLibrary: sl<ClearOfflineLibrary>(),
          contentLocale: sl<ContentLocale>(),
        ),
      )
      ..registerFactory(
        () => BlogLikedBloc(
          toggleBlogLike: sl<ToggleLikeBlog>(),
          isBlogLiked: sl<IsBlogLiked>(),
          getUserLikedBlogs: sl<GetUserLikedBlogs>(),
          savedChanges: savedChanges,
        ),
      )
      ..registerFactory(
        () => BlogUploadBloc(
          uploadBlog: sl<UploadBlog>(),
          updateBlog: sl<UpdateBlog>(),
          deleteBlog: sl<DeleteBlog>(),
        ),
      )
      ..registerFactory(
        () => BlogByBloc(
          getAuthorArticles: sl<GetAuthorArticles>(),
          getMyArticles: sl<GetMyArticles>(),
          getMyArticleEditions: sl<GetMyArticleEditions>(),
        ),
      );

    final commentRepository = CommentRepositoryImpl(
      commentRemoteDataSource: commentRemote,
      connectionChecker: connection,
    );
    sl
      ..registerFactory(() => GetComments(commentRepository))
      ..registerFactory(() => CreateComment(commentRepository))
      ..registerFactory(() => DeleteComment(commentRepository));
    // The viewer route hands this to `CommentBloc` as the fence it captures at
    // event admission. Signed-out is the honest fixture: these tests never submit
    // a comment, and a bloc that gets no identity refuses writes instead of
    // attempting one unattributed - which is what a route test would be under
    // test if it ever did.
    sl.registerFactory<NowaveSessionIdentity>(() => SignedOutBadgeIdentity());

    final authorRepository = AuthorRepositoryImpl(
      authorRemoteDataSource: authorRemote,
      connectionChecker: connection,
    );
    sl
      ..registerFactory(() => GetAuthorProfile(authorRepository))
      ..registerFactory(() => FollowAuthor(authorRepository))
      ..registerFactory(() => UnfollowAuthor(authorRepository))
      ..registerFactory(() => GetAuthorRelationships(relationships))
      ..registerFactory(
        () => NotificationBadgeCubit(
          repository: SilentNotifications(),
          identity: SignedOutBadgeIdentity(),
        ),
      )
      ..registerFactory(
        () => MessageUnreadBadgeCubit(
          repository: FakeMessageRepository(),
          identity: SignedOutBadgeIdentity(),
        ),
      )
      ..registerFactory(
        () => EditorialCapacityCubit(
          repository: SilentEditorialCapacity(),
          identity: SignedOutBadgeIdentity(),
        ),
      );

    themeBloc = ThemeBloc(MemoryThemeStore());
    appUserCubit = AppUserCubit();
    authBloc = AuthBloc(
      userSignUp: UserSignUp(authRepository),
      userLogin: UserLogin(authRepository),
      userSignOut: UserSignOut(authRepository),
      currentUser: CurrentUser(authRepository),
      appUserCubit: appUserCubit,
      sessionGeneration: () => 0,
      hasActiveSession: () => false,
      isCurrentSessionUser: (_) => true,
    );
  }

  GoRouter buildRouter({
    String initialLocation = '/',
    // The clock the feed's dateline reads. A structural golden pins the day
    // so its baseline does not change every midnight (#443); every other
    // test leaves it to the wall clock.
    DateTime Function()? clock,
  }) {
    final handle = createAppRouter(
      appUserCubit: appUserCubit,
      initialLocation: initialLocation,
      clock: clock,
    );
    router = handle;
    return handle.router;
  }

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = const Locale('zh'),
    double textScale = 1,
    bool disableAnimations = false,
    ThemeMode? themeMode,
  }) async {
    final currentRouter = router!;
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeBloc>.value(value: themeBloc),
          BlocProvider<AuthBloc>.value(value: authBloc),
          BlocProvider<AppUserCubit>.value(value: appUserCubit),
          BlocProvider<LocaleBloc>(create: (_) => systemLocaleBloc()),
        ],
        child: MaterialApp.router(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // The shipped themes, when a test asks for them; the routing tests
          // keep Material's defaults, which they were written against.
          theme: themeMode == null ? null : AppTheme.lightThemeMode,
          darkTheme: themeMode == null ? null : AppTheme.darkThemeMode,
          themeMode: themeMode ?? ThemeMode.system,
          routerConfig: currentRouter.router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: disableAnimations,
            ),
            child: child!,
          ),
        ),
      ),
    );
  }

  Future<void> dispose() async {
    router?.dispose();
    await authBloc.close();
    await appUserCubit.close();
    await themeBloc.close();
    await savedChanges.dispose();
    await GetIt.instance.reset();
  }
}

void main() {
  setUp(() => GetIt.instance.reset());

  test(
    'disposing a router handle cancels its refresh stream exactly once',
    () async {
      var cancellations = 0;
      final signals = StreamController<void>.broadcast(
        onCancel: () => cancellations++,
      );
      final user = AppUserCubit();
      final handle = createAppRouter(
        appUserCubit: user,
        refreshStreamForTesting: signals.stream,
      );
      addTearDown(handle.dispose);
      addTearDown(signals.close);
      addTearDown(user.close);

      expect(signals.hasListener, isTrue);

      handle.dispose();
      // Stream cancellation can complete in the next microtask when a stream
      // provides an asynchronous onCancel callback.
      await Future<void>.delayed(Duration.zero);
      expect(cancellations, 1);
      expect(signals.hasListener, isFalse);

      handle.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(cancellations, 1);
    },
  );

  test('in-tab navigation stays off the root read-aloud observer', () {
    // go_router 17 made shell routes forward their pushes to the router's own
    // observers by default. The root observer only watches the root navigator
    // (HomeShell listens on it for a full-screen route covering the tabs);
    // each tab already has its own observers.
    final user = AppUserCubit();
    final handle = createAppRouter(appUserCubit: user);
    addTearDown(handle.dispose);
    addTearDown(user.close);

    expect(handle.router.observers, [rootReadAloudRouteObserver]);
    final shells = handle.router.configuration.routes
        .whereType<StatefulShellRoute>()
        .toList();
    expect(shells, hasLength(1));
    expect(shells.single.notifyRootObserver, isFalse);
    expect(
      [for (final branch in shells.single.branches) branch.observers],
      [
        [feedRouteObserver, feedReadAloudRouteObserver],
        [searchRouteObserver, searchReadAloudRouteObserver],
        [savedRouteObserver, savedReadAloudRouteObserver],
        [profileRouteObserver, profileReadAloudRouteObserver],
      ],
    );
  });

  testWidgets('tapping the active tab takes its list back to the top', (
    tester,
  ) async {
    final harness = Harness()..buildRouter();
    when(() => harness.remote.getAllBlogs(page: 1)).thenAnswer(
      (_) async => [for (var i = 0; i < 30; i++) sampleBlog('$i', '第 $i 篇文章')],
    );
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(BlogPage), findsOneWidget);

    final feed = find
        .descendant(
          of: find.byType(BlogPage),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .first;
    double offset() => tester.state<ScrollableState>(feed).position.pixels;

    // Far enough down to need the return, short of the paging edge.
    tester.state<ScrollableState>(feed).position.jumpTo(800);
    await tester.pumpAndSettle();
    expect(offset(), 800);

    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(offset(), 0);
    // Still the same stack: nothing was popped or rebuilt.
    expect(find.byType(BlogPage), findsOneWidget);
  });

  testWidgets('each tab keeps its own stack across tab switches', (
    tester,
  ) async {
    final harness = Harness()..buildRouter();
    when(
      () => harness.remote.getAllBlogs(page: 1),
    ).thenAnswer((_) async => [sampleBlog('1', '第一篇文章')]);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    expect(find.byType(BlogPage), findsOneWidget);

    // The feed selector leaves less vertical space on a short test viewport;
    // scroll the featured card fully into view before opening it.
    await tester.ensureVisible(find.byType(BlogCard));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BlogCard));
    await tester.pumpAndSettle();
    expect(find.byType(BlogViewerPage), findsOneWidget);
    // The body ends with the end mark, before related reading and comments.
    // (The feed underneath ends with one too, so look inside the reader.)
    expect(
      find.descendant(
        of: find.byType(BlogViewerPage),
        matching: find.byType(NoWaveEndMark, skipOffstage: false),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    // Just "the end": the author is already introduced at the top.
    expect(find.text('全文完', skipOffstage: false), findsOneWidget);

    // Switch to the search tab and back.
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchBlogPage), findsOneWidget);
    expect(find.byType(BlogViewerPage), findsNothing);

    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();

    // The feed tab still shows the viewer: its stack survived the switches.
    expect(find.byType(BlogViewerPage), findsOneWidget);
    expect(find.byType(BlogPage), findsNothing);

    // Back returns to the feed inside the same tab.
    final backLabel = MaterialLocalizations.of(
      tester.element(find.byType(BlogViewerPage)),
    ).backButtonTooltip;
    await tester.tap(find.byTooltip(backLabel));
    await tester.pumpAndSettle();
    expect(find.byType(BlogPage), findsOneWidget);
  });

  testWidgets(
    'offline library is a public search route with no connectivity probe',
    (tester) async {
      ContentLocale.instance.update(ContentLanguage.zh);
      final harness = Harness()
        ..buildRouter(initialLocation: '/search/offline-library');
      addTearDown(harness.dispose);
      when(
        () => harness.local.inspectOfflineLibrary(),
      ).thenAnswer((_) async => OfflineLibrarySnapshot.empty(locale: 'zh-CN'));

      await harness.pump(tester);
      await tester.pumpAndSettle();

      expect(find.byType(OfflineLibraryPage), findsOneWidget);
      expect(find.byType(LoginPage), findsNothing);
      expect(find.text('当前语言没有已缓存文章'), findsOneWidget);
      verify(() => harness.local.inspectOfflineLibrary()).called(1);
      verifyNever(() => harness.connection.isConnected);
      verifyNever(() => harness.remote.searchBlogs(any()));
    },
  );

  testWidgets('reduced motion removes the tab-switch fade', (tester) async {
    final harness = Harness()..buildRouter();
    addTearDown(harness.dispose);
    await harness.pump(tester, disableAnimations: true);
    await tester.pumpAndSettle();
    final tabFade = find.byWidgetPredicate(
      (widget) =>
          widget is FadeTransition && widget.child is StatefulNavigationShell,
    );
    expect(tabFade, findsNothing);
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchBlogPage), findsOneWidget);
    expect(tabFade, findsNothing);
  });

  testWidgets('protected tab redirects to login and returns after sign-in', (
    tester,
  ) async {
    final harness = Harness()..buildRouter();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(SavedBlogsPage), findsNothing);

    // Signing in returns the user to the tab they wanted to open.
    harness.appUserCubit.updateUser(sampleUser());
    await tester.pumpAndSettle();
    expect(find.byType(SavedBlogsPage), findsOneWidget);
    expect(find.text('你还没有收藏文章'), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  });

  testWidgets('session list deep link requires sign-in', (tester) async {
    final harness = Harness()
      ..buildRouter(initialLocation: '/profile/sessions');
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('about and diagnostics stay reachable without an account', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/about');
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    // `/profile/about` sits behind the auth guard, so the public route is the
    // only way to read the report when signing in is what fails.
    expect(find.byType(LoginPage), findsNothing);
    expect(find.byType(AboutPage), findsOneWidget);
  });

  testWidgets('the login page links to the public diagnostics entry', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/login');
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    final diagnosticsEntry = find.text('查看诊断信息');
    await tester.ensureVisible(diagnosticsEntry);
    await tester.pumpAndSettle();
    await tester.tap(diagnosticsEntry);
    await tester.pumpAndSettle();

    expect(find.byType(AboutPage), findsOneWidget);
  });

  testWidgets('the login page opens the public password recovery flow', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/login');
    addTearDown(harness.dispose);
    final l10n = lookupAppLocalizations(const Locale('en'));
    await harness.pump(tester, locale: const Locale('en'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.passwordRecoveryTitle));
    await tester.pumpAndSettle();
    expect(find.byType(PasswordRecoveryPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);

    harness.router!.router.go('/reset-password');
    await tester.pumpAndSettle();
    expect(find.byType(PasswordResetPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  });

  testWidgets('signed-in visitors are redirected away from recovery routes', (
    tester,
  ) async {
    final harness = Harness();
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/reset-password');
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    expect(find.byType(PasswordResetPage), findsNothing);
    expect(find.byType(LoginPage), findsNothing);
    expect(find.byType(BlogPage), findsOneWidget);
  });

  testWidgets('a network login failure offers the diagnostics report', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/login');
    when(
      () => harness.authRepository.loginWithEmailPassword(
        email: any(named: 'email'),
        password: any(named: 'password'),
        intent: any(named: 'intent'),
      ),
    ).thenAnswer((_) async => Left(Failure.networkOffline()));
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).first,
      'reader@example.com',
    );
    await tester.enterText(find.byType(TextFormField).last, 'a-long-password');
    await tester.tap(find.byType(AuthPrimaryButton));
    await tester.pumpAndSettle();

    final action = find.widgetWithText(SnackBarAction, '查看诊断信息');
    expect(action, findsOneWidget);

    await tester.tap(action);
    await tester.pumpAndSettle();

    // Landing on the report itself, not on a menu the user has to explore.
    // The dialog itself is covered by about_diagnostics_test.dart, which
    // injects a deterministic package-info loader.
    final about = tester.widget<AboutPage>(find.byType(AboutPage));
    expect(about.openDiagnostics, isTrue);

    // The page bounds the package-info lookup; advance past it so no timer
    // outlives the test.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the reader shows a running head once the title scrolls away', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/view/abc');
    when(() => harness.remote.getBlogById(any())).thenAnswer(
      (_) async => BlogModel(
        id: 'abc',
        title: '深链文章',
        content: List.filled(60, '一段足够长的正文。').join('\n\n'),
        posterId: 'author',
        imageUrl: '',
        tags: const ['诗歌'],
        updatedAt: DateTime.utc(2025),
      ),
    );
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    final head = find.byType(NoWaveRunningHead);
    final headTitle = find.descendant(of: head, matching: find.text('深链文章'));
    expect(head, findsOneWidget);
    expect(headTitle, findsNothing, reason: 'the title is still on screen');

    final article = find
        .descendant(
          of: find.byType(BlogViewerPage),
          matching: find.byType(CustomScrollView),
        )
        .first;
    await tester.drag(article, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(headTitle, findsOneWidget);

    await tester.tap(headTitle);
    await tester.pumpAndSettle();
    expect(headTitle, findsNothing, reason: 'back at the top, title in view');
    expect(find.text('深链文章'), findsOneWidget);
  });

  testWidgets('deep link /view/:id loads the article by id', (tester) async {
    final harness = Harness()..buildRouter(initialLocation: '/view/abc');
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    expect(find.byType(BlogViewerPage), findsOneWidget);
    expect(find.text('深链文章'), findsOneWidget);
    verify(() => harness.remote.getBlogById('abc')).called(1);
  });

  testWidgets(
    'the reader opens if the optional related-articles use case is absent',
    (tester) async {
      final harness = Harness()..buildRouter(initialLocation: '/view/abc');
      addTearDown(harness.dispose);
      await GetIt.instance.unregister<GetRelatedArticles>();

      await harness.pump(tester);
      await tester.pumpAndSettle();

      expect(find.byType(BlogViewerPage), findsOneWidget);
      expect(find.text('深链文章'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a nowave:// article link opens the reader while running', (
    tester,
  ) async {
    // The OS hands a received link to the running app as new route
    // information; the router's redirect rewrites it before matching (#21).
    final harness = Harness()..buildRouter();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(BlogPage), findsOneWidget);

    harness.router!.router.go('nowave://article/abc');
    await tester.pumpAndSettle();

    expect(find.byType(BlogViewerPage), findsOneWidget);
    expect(find.text('深链文章'), findsOneWidget);
    verify(() => harness.remote.getBlogById('abc')).called(1);
  });

  testWidgets('a foreign site URL is never rewritten into the reader', (
    tester,
  ) async {
    // Only the own scheme and the configured web origin are links this app
    // owns; everything else keeps normal routing.
    final harness = Harness()..buildRouter();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    harness.router!.router.go('https://someone-else.example/articles/abc');
    await tester.pumpAndSettle();

    expect(find.byType(BlogViewerPage), findsNothing);
    expect(
      find.text(lookupAppLocalizations(const Locale('zh')).pageNotFound),
      findsOneWidget,
    );
  });

  for (final locale in [const Locale('zh'), const Locale('en')]) {
    testWidgets('viewer metadata and images are accessible at 2x: $locale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        FlutterError.dumpErrorToConsole(details, forceReport: true);
        previousErrorHandler?.call(details);
      };
      try {
        final harness = Harness()..buildRouter(initialLocation: '/view/abc');
        addTearDown(harness.dispose);
        await harness.pump(tester, locale: locale, textScale: 2);
        await tester.pumpAndSettle();
        final l10n = lookupAppLocalizations(locale);
        expect(find.text(l10n.anonymousAuthor), findsOneWidget);
        expect(find.text(l10n.readingTimeMinutes(1)), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(BlogViewerPage),
            matching: find.byTooltip(l10n.saveTooltip),
          ),
          findsOneWidget,
        );
        // The cover opens the page; scrolling to it keeps the check honest
        // whatever the header's order.
        await tester.ensureVisible(
          find
              .descendant(
                of: find.byType(BlogViewerPage),
                matching: find.byType(ArticleCover),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel(RegExp(l10n.coverOf('深链文章'))),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      } finally {
        FlutterError.onError = previousErrorHandler;
        semantics.dispose();
      }
    });
  }

  testWidgets('deep link /author/:userId loads the author page', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/author/author');
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    expect(find.byType(AuthorPage), findsOneWidget);
    expect(find.text('深链作者'), findsOneWidget);
    expect(find.text('还没有发布文章'), findsOneWidget);
    verify(() => harness.authorRemote.getAuthorProfile('author')).called(1);
  });

  testWidgets(
    'public follower list opens profiles and preserves the search stack',
    (tester) async {
      const readerId = 'reader/with?reserved%';
      final harness = Harness()
        ..buildRouter(initialLocation: '/search/author/author');
      addTearDown(harness.dispose);
      when(
        () => harness.relationships.getRelationships(
          userId: 'author',
          kind: AuthorRelationshipKind.followers,
        ),
      ).thenAnswer(
        (_) async => right([
          const AuthorRelationship(userId: readerId, displayName: '读者乙'),
        ]),
      );
      when(() => harness.authorRemote.getAuthorProfile(readerId)).thenAnswer(
        (_) async => AuthorProfileModel(
          userId: readerId,
          displayName: '读者乙的主页',
          updatedAt: DateTime.utc(2025),
        ),
      );

      await harness.pump(tester);
      await tester.pumpAndSettle();
      expect(find.text('查看粉丝'), findsOneWidget);
      expect(find.text('查看关注'), findsOneWidget);
      await tester.tap(find.text('查看粉丝'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthorRelationshipsPage), findsOneWidget);
      expect(find.text('读者乙'), findsOneWidget);
      expect(
        tester.widget<NoWaveTabBar>(find.byType(NoWaveTabBar)).selectedIndex,
        1,
      );
      await tester.tap(find.text('读者乙'));
      await tester.pumpAndSettle();
      expect(find.text('读者乙的主页'), findsOneWidget);
      expect(
        tester.widget<NoWaveTabBar>(find.byType(NoWaveTabBar)).selectedIndex,
        1,
      );
      verify(() => harness.authorRemote.getAuthorProfile(readerId)).called(1);
      // pageBack() assumes an English tooltip; this app is localized to zh.
      final backLabel = MaterialLocalizations.of(
        tester.element(find.byType(AuthorPage)),
      ).backButtonTooltip;
      await tester.tap(find.byTooltip(backLabel));
      await tester.pumpAndSettle();
      expect(find.text('读者乙'), findsOneWidget);
      await tester.tap(find.byTooltip(backLabel));
      await tester.pumpAndSettle();
      expect(find.text('深链作者'), findsOneWidget);
    },
  );

  testWidgets('profile can open its own author page and following list', (
    tester,
  ) async {
    final harness = Harness();
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/profile');
    addTearDown(harness.dispose);
    when(() => harness.authorRemote.getAuthorProfile('user')).thenAnswer(
      (_) async => AuthorProfileModel(
        userId: 'user',
        displayName: '我的公开主页',
        updatedAt: DateTime.utc(2025),
      ),
    );

    when(
      () => harness.relationships.getRelationships(
        userId: 'user',
        kind: AuthorRelationshipKind.following,
      ),
    ).thenAnswer((_) async => right(<AuthorRelationship>[]));
    await harness.pump(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看我的作者主页'));
    await tester.pumpAndSettle();
    expect(find.text('我的公开主页'), findsOneWidget);
    await tester.tap(find.text('查看关注'));
    await tester.pumpAndSettle();
    expect(find.text('没有可显示的关注用户'), findsOneWidget);
    expect(
      tester.widget<NoWaveTabBar>(find.byType(NoWaveTabBar)).selectedIndex,
      3,
    );
  });

  testWidgets('reader and author navigation stay on the search tab stack', (
    tester,
  ) async {
    final harness = Harness()..buildRouter(initialLocation: '/search/view/abc');
    addTearDown(harness.dispose);
    when(
      () => harness.remote.getAuthorArticles(
        'author',
        kind: any(named: 'kind'),
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((_) async => [sampleBlog('another', '作者的另一篇文章')]);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(BlogViewerPage), findsOneWidget);
    expect(
      tester.widget<NoWaveTabBar>(find.byType(NoWaveTabBar)).selectedIndex,
      1,
    );

    // The byline sits under the full-bleed cover; bring it on screen first.
    await tester.ensureVisible(find.text('匿名作者'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('匿名作者'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthorPage), findsOneWidget);
    expect(
      tester.widget<NoWaveTabBar>(find.byType(NoWaveTabBar)).selectedIndex,
      1,
    );
    await tester.ensureVisible(find.text('作者的另一篇文章'));
    // A scroll only becomes real layout after a frame; tapping without pumping
    // would use the widget's pre-scroll position and miss it.
    await tester.pumpAndSettle();
    await tester.tap(find.text('作者的另一篇文章'));
    await tester.pumpAndSettle();
    expect(find.byType(BlogViewerPage), findsOneWidget);
    expect(
      tester.widget<NoWaveTabBar>(find.byType(NoWaveTabBar)).selectedIndex,
      1,
    );

    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(BlogViewerPage), findsOneWidget);
    final backLabel = MaterialLocalizations.of(
      tester.element(find.byType(BlogViewerPage)),
    ).backButtonTooltip;
    await tester.tap(find.byTooltip(backLabel));
    await tester.pumpAndSettle();
    expect(find.byType(AuthorPage), findsOneWidget);
    await tester.tap(find.byTooltip(backLabel));
    await tester.pumpAndSettle();
    expect(find.byType(BlogViewerPage), findsOneWidget);
    // The reader comes back where it was left - scrolled to the byline -
    // so the running head may repeat the title in the app bar.
    expect(find.text('深链文章'), findsWidgets);
  });

  testWidgets('article deletion still requires confirmation', (tester) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    final article = sampleBlog(
      'editable',
      '可删除的文章',
    ).copyWith(articleId: 'article-uuid');
    var deleted = false;
    when(
      () => harness.remote.getMyArticles(userId: 'user'),
    ).thenAnswer((_) async => deleted ? <BlogModel>[] : [article]);
    when(
      () => harness.remote.getBlogById('editable'),
    ).thenAnswer((_) async => article);
    when(() => harness.remote.deleteArticle('article-uuid')).thenAnswer((
      _,
    ) async {
      deleted = true;
      return true;
    });
    when(
      () => harness.local.deleteCachedBlog('editable'),
    ).thenAnswer((_) async {});
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/profile/my-articles');
    await harness.pump(tester);
    await tester.pumpAndSettle();

    // Deletion sits in the row's actions, behind a confirmation.
    await tester.tap(find.byTooltip('文章操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除文章'));
    await tester.pumpAndSettle();
    expect(find.text('确定删除「可删除的文章」吗？删除后可在回收站中恢复。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    verifyNever(() => harness.remote.deleteArticle(any()));
    expect(find.text('可删除的文章'), findsOneWidget);

    await tester.longPress(find.text('可删除的文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    verify(() => harness.remote.deleteArticle('article-uuid')).called(1);
    expect(find.text('您还没有发布任何文章'), findsOneWidget);
  });

  testWidgets('profile to recycle bin restores and refreshes my articles', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    var restored = false;
    when(() => harness.remote.getMyArticles(userId: 'user')).thenAnswer(
      (_) async => restored ? [sampleBlog('restored', '恢复的文章')] : <BlogModel>[],
    );
    when(() => harness.remote.getDeletedBlogs()).thenAnswer(
      (_) async => [
        DeletedBlog(
          articleId: 'deleted-uuid',
          title: '恢复的文章',
          imageUrl: '',
          deletedAt: DateTime.utc(2026, 10, 1),
          purgesAt: null,
        ),
      ],
    );
    when(() => harness.remote.restoreArticle('deleted-uuid')).thenAnswer((
      _,
    ) async {
      restored = true;
      return sampleBlog('restored', '恢复的文章');
    });
    final repository = BlogRepositoryImpl(
      harness.remote,
      harness.local,
      harness.connection,
    );
    GetIt.instance.registerFactory(
      () => RecycleBinBloc(
        getDeletedBlogs: GetDeletedBlogs(repository),
        restoreDeletedBlog: RestoreDeletedBlog(repository),
      ),
    );
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/profile');
    await harness.pump(tester);
    await tester.pumpAndSettle();

    // The write button sits above the library rows; scroll to the row.
    await tester.ensureVisible(find.text('我的文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的文章'));
    await tester.pumpAndSettle();
    expect(find.byType(UserBlogsPage), findsOneWidget);
    expect(find.text('您还没有发布任何文章'), findsOneWidget);
    await tester.tap(find.byTooltip('回收站'));
    await tester.pumpAndSettle();
    expect(find.byType(RecycleBinPage), findsOneWidget);
    expect(find.text('恢复的文章'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    verify(() => harness.remote.restoreArticle('deleted-uuid')).called(1);
    expect(find.text('回收站是空的'), findsOneWidget);

    harness.router!.router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(UserBlogsPage), findsOneWidget);
    expect(find.text('恢复的文章'), findsOneWidget);
    verify(() => harness.remote.getMyArticles(userId: 'user')).called(2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('my articles shows server drafts with a badge and a hint', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    when(() => harness.remote.getMyArticles(userId: 'user')).thenAnswer(
      (_) async => [
        sampleBlog('draft', '恢复的草稿', isDraft: true),
        sampleBlog('live', '已发布的文章'),
      ],
    );
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/profile/my-articles');
    await harness.pump(tester);
    await tester.pumpAndSettle();

    expect(find.text('恢复的草稿'), findsOneWidget);
    expect(find.text('已发布的文章'), findsOneWidget);
    // Exactly one tile carries the draft marker: the badge describes a row,
    // not the list.
    expect(
      find.descendant(of: find.byType(BlogGridItem), matching: find.text('草稿')),
      findsOneWidget,
    );
    expect(find.text('草稿只有你自己能看到；点文章右下角的「⋯」或在编辑器中发布后才会公开。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('my articles can list every language edition', (tester) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    when(() => harness.remote.getMyArticleEditions(userId: 'user')).thenAnswer(
      (_) async => ArticleEditions(
        blogs: [
          sampleBlog('essay', '随笔').copyWith(locale: 'zh-CN'),
          sampleBlog('essay', 'An essay').copyWith(locale: 'en'),
        ],
        locales: const ['zh-CN', 'zh-TW', 'en'],
      ),
    );
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/profile/my-articles');
    await harness.pump(tester);
    await tester.pumpAndSettle();

    // The archive is one language by default.
    verifyNever(
      () => harness.remote.getMyArticleEditions(userId: any(named: 'userId')),
    );
    await tester.tap(find.byTooltip('全部语言版本'));
    await tester.pumpAndSettle();

    verify(() => harness.remote.getMyArticleEditions(userId: 'user')).called(1);
    expect(find.text('随笔'), findsOneWidget);
    expect(find.text('An essay'), findsOneWidget);
    // Each row says which edition it is, so two rows with one title are
    // distinguishable.
    expect(
      find.descendant(of: find.byType(BlogGridItem), matching: find.text('中文')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BlogGridItem),
        matching: find.text('English'),
      ),
      findsOneWidget,
    );
    expect(find.text(_kEditionsHint), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an older deployment says it lists one language only', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    // No `meta.locales`: the parameter was ignored, so the answer is the
    // current language and the page must not imply the archive is complete.
    when(() => harness.remote.getMyArticleEditions(userId: 'user')).thenAnswer(
      (_) async => ArticleEditions(
        blogs: [sampleBlog('essay', '随笔').copyWith(locale: 'zh-CN')],
        locales: null,
      ),
    );
    harness.appUserCubit.updateUser(sampleUser());
    harness.buildRouter(initialLocation: '/profile/my-articles');
    await harness.pump(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('全部语言版本'));
    await tester.pumpAndSettle();

    expect(find.text('随笔'), findsOneWidget);
    expect(find.text('这套部署只能列出当前语言的文章，看不到其他语言版本。'), findsOneWidget);
    expect(find.text(_kEditionsHint), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signing out from the profile lands on the login page', (
    tester,
  ) async {
    final harness = Harness();
    harness.buildRouter(initialLocation: '/profile');
    harness.appUserCubit.updateUser(sampleUser());
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    // Scroll to the action row before tapping its full ink response.
    final signOutTile = find.widgetWithText(NoWaveActionRow, '退出登录');
    await tester.scrollUntilVisible(
      signOutTile,
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(signOutTile);
    await tester.pumpAndSettle();

    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(ProfilePage), findsNothing);
    verify(() => harness.authRepository.logout()).called(1);
  });

  for (final locale in [const Locale('zh'), const Locale('en')]) {
    testWidgets('unknown routes have a localized recovery action: $locale', (
      tester,
    ) async {
      final harness = Harness()..buildRouter(initialLocation: '/missing-page');
      addTearDown(harness.dispose);
      await harness.pump(tester, locale: locale);
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(locale);
      expect(find.text(l10n.pageNotFound), findsOneWidget);
      await tester.tap(find.text(l10n.backToHome));
      await tester.pumpAndSettle();
      expect(find.byType(BlogPage), findsOneWidget);
    });
  }

  testWidgets('password page is protected and restores after sign-in', (
    tester,
  ) async {
    final harness = Harness()
      ..buildRouter(initialLocation: '/profile/change-password');
    final session = MockSessionManager();
    when(() => session.activeUserId).thenReturn('user');
    when(() => session.accessToken).thenReturn('fixture-token');
    when(() => session.sessionGeneration).thenReturn(1);
    GetIt.instance.registerSingleton<NowaveSessionManager>(session);
    GetIt.instance.registerSingleton<AccountSecurityRepository>(
      MockAccountSecurity(),
    );
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(ChangePasswordPage), findsNothing);

    harness.appUserCubit.updateUser(sampleUser());
    await tester.pumpAndSettle();
    expect(find.byType(ChangePasswordPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  });

  testWidgets('e-mail page is protected and restores after sign-in', (
    tester,
  ) async {
    final harness = Harness()
      ..buildRouter(initialLocation: '/profile/change-email');
    final session = MockSessionManager();
    when(() => session.activeUserId).thenReturn('user');
    when(() => session.accessToken).thenReturn('fixture-token');
    when(() => session.sessionGeneration).thenReturn(1);
    GetIt.instance.registerSingleton<NowaveSessionManager>(session);
    GetIt.instance.registerSingleton<AccountSecurityRepository>(
      MockAccountSecurity(),
    );
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(ChangeEmailPage), findsNothing);

    harness.appUserCubit.updateUser(sampleUser());
    await tester.pumpAndSettle();
    expect(find.byType(ChangeEmailPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  });

  testWidgets('verification page is protected and restores after sign-in', (
    tester,
  ) async {
    final harness = Harness()
      ..buildRouter(initialLocation: '/profile/email-verification');
    final session = MockSessionManager();
    when(() => session.activeUserId).thenReturn('user');
    when(() => session.accessToken).thenReturn('fixture-token');
    when(() => session.sessionGeneration).thenReturn(1);
    final security = MockAccountSecurity();
    when(
      () => security.readEmailStatus(
        expectedUserId: 'user',
        expectedSessionGeneration: 1,
      ),
    ).thenAnswer(
      (_) async => right(
        const AccountEmailStatus(
          email: 'user@example.invalid',
          verifiedAt: null,
        ),
      ),
    );
    GetIt.instance.registerSingleton<NowaveSessionManager>(session);
    GetIt.instance.registerSingleton<AccountSecurityRepository>(security);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(EmailVerificationPage), findsNothing);

    harness.appUserCubit.updateUser(sampleUser());
    await tester.pumpAndSettle();
    expect(find.byType(EmailVerificationPage), findsOneWidget);
    expect(find.text('user@example.invalid'), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  });

  testWidgets('the editor is not reachable without an account', (tester) async {
    final harness = Harness()..buildRouter();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.pumpAndSettle();

    harness.router!.router.go('/editor');
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
  });
}
