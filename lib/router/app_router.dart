import 'dart:async';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/utils/article_deep_link.dart';
import 'package:belog/features/auth/domain/repositories/account_security_repository.dart';
import 'package:belog/features/auth/domain/usecases/request_password_reset.dart';
import 'package:belog/features/auth/domain/usecases/reset_password.dart';
import 'package:belog/features/auth/presentation/pages/change_email_page.dart';
import 'package:belog/features/auth/presentation/pages/change_password_page.dart';
import 'package:belog/features/auth/presentation/pages/email_verification_page.dart';
import 'package:belog/features/auth/presentation/pages/login_page.dart';
import 'package:belog/features/auth/presentation/pages/password_recovery_page.dart';
import 'package:belog/features/auth/presentation/pages/password_reset_page.dart';
import 'package:belog/features/auth/presentation/pages/signup_page.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/publish_queue_entry.dart';
import 'package:belog/features/blog/domain/usecases/comment.dart';
import 'package:belog/features/blog/domain/usecases/get_blog_by_id.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_by/blog_by_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_liked/blog_liked_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_search/blog_search_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_upload/blog_upload_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_viewer/blog_viewer_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/categories/categories_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/category_articles/category_articles_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/comment/comment_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/offline_library/offline_library_cubit.dart';
import 'package:belog/features/blog/presentation/bloc/recycle_bin/recycle_bin_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/tag_articles/tag_articles_bloc.dart';
import 'package:belog/features/blog/presentation/category_navigation.dart';
import 'package:belog/features/blog/presentation/pages/blog_editor_page.dart';
import 'package:belog/features/blog/presentation/pages/blog_page.dart';
import 'package:belog/features/blog/presentation/pages/blog_viewer_page.dart';
import 'package:belog/features/blog/presentation/pages/categories_page.dart';
import 'package:belog/features/blog/presentation/pages/category_articles_page.dart';
import 'package:belog/features/blog/presentation/pages/featured_shelf_page.dart';
import 'package:belog/features/blog/presentation/pages/offline_library_page.dart';
import 'package:belog/features/blog/presentation/pages/publish_queue_page.dart';
import 'package:belog/features/blog/presentation/pages/recycle_bin_page.dart';
import 'package:belog/features/blog/presentation/pages/saved_blogs_page.dart';
import 'package:belog/features/blog/presentation/pages/search_blog_page.dart';
import 'package:belog/features/blog/presentation/pages/tag_articles_page.dart';
import 'package:belog/features/blog/presentation/pages/taxonomy_admin_page.dart';
import 'package:belog/features/blog/presentation/pages/user_blogs_page.dart';
import 'package:belog/features/blog/presentation/tag_navigation.dart';
import 'package:belog/features/messages/presentation/pages/message_inbox_page.dart';
import 'package:belog/features/messages/presentation/pages/message_thread_page.dart';
import 'package:belog/features/notifications/presentation/pages/notification_inbox_page.dart';
import 'package:belog/features/user/presentation/bloc/user_edit/user_edit_bloc.dart';
import 'package:belog/features/user/presentation/pages/backend_switch_page.dart';
import 'package:belog/features/user/presentation/pages/notion_source_page.dart';
import 'package:belog/features/user/domain/entities/author_relationship.dart';
import 'package:belog/features/user/domain/usecases/author.dart';
import 'package:belog/features/user/domain/usecases/browse_authors.dart';
import 'package:belog/features/user/domain/usecases/get_author_relationships.dart';
import 'package:belog/features/user/domain/usecases/search_authors.dart';
import 'package:belog/features/user/presentation/bloc/author/author_cubit.dart';
import 'package:belog/features/user/presentation/bloc/author_relationships/author_relationships_cubit.dart';
import 'package:belog/features/user/presentation/bloc/author_search/author_search_cubit.dart';
import 'package:belog/features/user/presentation/pages/about_page.dart';
import 'package:belog/features/user/presentation/pages/account_sessions_page.dart';
import 'package:belog/features/user/presentation/pages/author_page.dart';
import 'package:belog/features/user/presentation/pages/author_relationships_page.dart';
import 'package:belog/features/user/presentation/pages/author_search_page.dart';
import 'package:belog/features/user/presentation/pages/edit_user_info_page.dart';
import 'package:belog/features/user/presentation/pages/profile_page.dart';
import 'package:belog/features/user/presentation/pages/reading_history_page.dart';

import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/init_dependencies.dart';
import 'package:belog/router/home_shell.dart';
import 'package:belog/router/local_library_routes.dart';
import 'package:belog/router/read_aloud_route_observers.dart';
import 'package:belog/router/route_observers.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// One navigator per bottom-navigation tab so every tab keeps its own stack
/// while the shell itself stays alive across tab switches.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'root',
);
final GlobalKey<NavigatorState> feedNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'feed',
);
final GlobalKey<NavigatorState> searchNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'search',
);
final GlobalKey<NavigatorState> savedNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'saved',
);
final GlobalKey<NavigatorState> profileNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'profile',
);

/// Owns a router and the stream subscription that drives its redirects.
///
/// GoRouter removes a refresh listener on dispose, but it does not own the
/// [ChangeNotifier] passed in as that listener. Keeping both values in this
/// handle makes the subscription lifetime explicit and prevents every rebuild
/// of the root app from leaving an auth-stream listener behind.
class AppRouterHandle {
  AppRouterHandle._(this.router, this._refresh);

  final GoRouter router;
  final _StreamListenable _refresh;
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    router.dispose();
    _refresh.dispose();
  }
}

/// Builds the app router and its owned refresh bridge.
///
/// Auth state comes from [appUserCubit]: every change re-runs [GoRouter]
/// redirects via [refreshListenable], which is what sends freshly signed-out
/// users away from protected routes and returns signed-in users to the
/// location they were trying to open.
AppRouterHandle createAppRouter({
  required AppUserCubit appUserCubit,
  String initialLocation = RoutePaths.feed,
  // Allows the lifecycle contract to be observed with a controlled broadcast
  // stream. Production never passes this and always follows AppUserCubit.
  Stream<dynamic>? refreshStreamForTesting,
  // The clock the feed's dateline reads. Production never passes this and
  // always reads the wall clock; a structural golden pins the day so the
  // baseline does not change every midnight (#443).
  DateTime Function()? clock,
}) {
  final refresh = _StreamListenable(
    refreshStreamForTesting ?? appUserCubit.stream,
  );
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    observers: [rootReadAloudRouteObserver],
    initialLocation: initialLocation,
    refreshListenable: refresh,
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(NoWaveSpacing.large),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.l10n.pageNotFound),
              const SizedBox(height: NoWaveSpacing.medium),
              NoWaveButton(
                label: context.l10n.backToHome,
                onPressed: () => context.go(RoutePaths.feed),
              ),
            ],
          ),
        ),
      ),
    ),
    redirect: (context, state) {
      // An external link arrives as the route information itself: on a cold
      // start it is `PlatformDispatcher.defaultRouteName`, while a warm start
      // pushes it through the same provider (issue #21). Rewriting it here,
      // before matching, is what turns `nowave://article/<slug>` or the
      // canonical `https://<WEB_BASE_URL>/articles/<slug>` into the reader
      // this app already has - and leaves every other URL untouched.
      final deepLink = articleLocationFromDeepLink(state.uri);
      if (deepLink != null && deepLink != state.uri.toString()) {
        return deepLink;
      }
      final loggedIn = appUserCubit.state is AppUserLoggedIn;
      final inAuthFlow = RoutePaths.authFlow.contains(state.matchedLocation);
      final protected = RoutePaths.isProtected(state.matchedLocation);
      if (!loggedIn && protected) {
        return RoutePaths.withRedirect(RoutePaths.login, state.uri.toString());
      }
      if (loggedIn && inAuthFlow) {
        return _sanitize(state.uri.queryParameters[RoutePaths.redirectQuery]) ??
            RoutePaths.feed;
      }
      return null;
    },
    routes: [
      // Local library: device-only, outside the no-wave auth guard.
      ...localLibraryRoutes(
        repository: () => serviceLocator<LocalArticleRepository>(),
        exporter: () => serviceLocator<LocalArticleExporter>(),
        importer: () => serviceLocator<LocalArticleImporter>(),
        // Guarded for the same reason the thunks above it are lazy: a router
        // can be built before the source module is registered (and in a test
        // that registers only what one route needs). Throwing there is not a
        // loud failure, it is a blank Local library, and `deviceOnly` is the
        // truthful answer for a container with no remote source wired at all -
        // the claim the Local-only router makes by construction.
        sourceStatus: () => serviceLocator.isRegistered<ContentSourceRegistry>()
            ? ContentSourceStatus.of(serviceLocator<ContentSourceRegistry>())
            : ContentSourceStatus.deviceOnly,
        parentNavigatorKey: rootNavigatorKey,
      ),
      // The runtime backend switch (ADR 0012). Public like the About page:
      // the switch signs the reader out, and a route behind the auth guard
      // would redirect them in the middle of it.
      GoRoute(
        path: RoutePaths.backendSwitch,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const BackendSwitchPage(),
      ),
      // The Notion source's settings. Public for the same reason the
      // backend switch is: a workspace has no account of its own, and a
      // reader who has not signed in to the backend still has to be able to
      // point the app at their workspace.
      GoRoute(
        path: RoutePaths.notionSource,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const NotionSourcePage(),
      ),
      // Public on purpose: the diagnostics report is exactly what a user
      // needs when signing in fails, and `/profile/about` sits behind the
      // auth guard (see [RoutePaths.protectedPrefixes]).
      GoRoute(
        path: RoutePaths.about,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => AboutPage(
          openDiagnostics:
              state.uri.queryParameters[RoutePaths.diagnosticsQuery] == '1',
        ),
      ),
      GoRoute(
        path: RoutePaths.login,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => LoginPage(
          redirectTo: _sanitize(
            state.uri.queryParameters[RoutePaths.redirectQuery],
          ),
        ),
      ),
      GoRoute(
        path: RoutePaths.signup,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => SignUpPage(
          redirectTo: _sanitize(
            state.uri.queryParameters[RoutePaths.redirectQuery],
          ),
        ),
      ),
      GoRoute(
        path: RoutePaths.forgotPassword,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => PasswordRecoveryPage(
          requestPasswordReset: serviceLocator<RequestPasswordReset>(),
          redirectTo: _sanitize(
            state.uri.queryParameters[RoutePaths.redirectQuery],
          ),
        ),
      ),
      GoRoute(
        path: RoutePaths.resetPassword,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => PasswordResetPage(
          resetPassword: serviceLocator<ResetPassword>(),
          redirectTo: _sanitize(
            state.uri.queryParameters[RoutePaths.redirectQuery],
          ),
        ),
      ),
      StatefulShellRoute.indexedStack(
        // Each tab reports its own pushes to its own observers above; the
        // root observer is for the root navigator only. `HomeShell` subscribes
        // to it to hear a full-screen route cover the tabs (which stops read
        // aloud). go_router 17 started forwarding every in-tab push to the
        // root observers as well; keep them out, as before the upgrade.
        notifyRootObserver: false,
        builder: (context, state, shell) => HomeShell(shell: shell),
        branches: [
          StatefulShellBranch(
            navigatorKey: feedNavigatorKey,
            observers: [feedRouteObserver, feedReadAloudRouteObserver],
            routes: [
              GoRoute(
                path: RoutePaths.feed,
                builder: (context, state) => BlocProvider(
                  create: (_) => serviceLocator<BlogBloc>(),
                  child: BlogPage(clock: clock ?? DateTime.now),
                ),
                routes: [
                  viewerRoute(),
                  editorRoute(),
                  authorRoute(),
                  tagRoute(),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: searchNavigatorKey,
            observers: [searchRouteObserver, searchReadAloudRouteObserver],
            routes: [
              GoRoute(
                path: RoutePaths.search,
                builder: (context, state) => BlocProvider(
                  create: (_) => serviceLocator<BlogSearchBloc>(),
                  child: const SearchBlogPage(),
                ),
                routes: [
                  viewerRoute(),
                  authorRoute(),
                  tagRoute(),
                  categoriesRoute(),
                  categoryRoute(),
                  GoRoute(
                    path: RouteSegments.offlineLibrary,
                    builder: (context, state) => BlocProvider(
                      create: (_) => serviceLocator<OfflineLibraryCubit>(),
                      child: const OfflineLibraryPage(),
                    ),
                    routes: [viewerRoute()],
                  ),
                  GoRoute(
                    path: RouteSegments.authors,
                    builder: (context, state) => BlocProvider(
                      create: (_) => AuthorSearchCubit(
                        searchAuthors: serviceLocator<SearchAuthors>(),
                        browseAuthors: serviceLocator<BrowseAuthors>(),
                      ),
                      child: const AuthorSearchPage(),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: savedNavigatorKey,
            observers: [savedRouteObserver, savedReadAloudRouteObserver],
            routes: [
              GoRoute(
                path: RoutePaths.saved,
                builder: (context, state) => BlocProvider(
                  create: (_) => serviceLocator<BlogLikedBloc>(),
                  child: const SavedBlogsPage(),
                ),
                routes: [viewerRoute(), authorRoute(), tagRoute()],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: profileNavigatorKey,
            observers: [profileRouteObserver, profileReadAloudRouteObserver],
            routes: [
              GoRoute(
                path: RoutePaths.profile,
                builder: (context, state) => const ProfilePage(),
                routes: [
                  viewerRoute(),
                  editorRoute(),
                  authorRoute(),
                  tagRoute(),
                  GoRoute(
                    path: RouteSegments.myArticles,
                    builder: (context, state) => MultiBlocProvider(
                      providers: [
                        BlocProvider(
                          create: (_) => serviceLocator<BlogByBloc>(),
                        ),
                        BlocProvider(
                          create: (_) => serviceLocator<BlogUploadBloc>(),
                        ),
                      ],
                      child: const UserBlogsPage(),
                    ),
                    routes: [
                      GoRoute(
                        path: RouteSegments.recycleBin,
                        builder: (context, state) => BlocProvider(
                          create: (_) => serviceLocator<RecycleBinBloc>(),
                          child: const RecycleBinPage(),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: RouteSegments.editProfile,
                    builder: (context, state) => BlocProvider(
                      create: (_) => serviceLocator<UserEditBloc>(),
                      child: const EditUserInfoPage(),
                    ),
                  ),
                  GoRoute(
                    path: RouteSegments.changePassword,
                    builder: (context, state) => ChangePasswordPage(
                      repository: serviceLocator<AccountSecurityRepository>(),
                      session: serviceLocator<NowaveSessionManager>(),
                    ),
                  ),
                  GoRoute(
                    path: RouteSegments.changeEmail,
                    builder: (context, state) => ChangeEmailPage(
                      repository: serviceLocator<AccountSecurityRepository>(),
                      session: serviceLocator<NowaveSessionManager>(),
                    ),
                  ),
                  GoRoute(
                    path: RouteSegments.emailVerification,
                    builder: (context, state) => EmailVerificationPage(
                      repository: serviceLocator<AccountSecurityRepository>(),
                      session: serviceLocator<NowaveSessionManager>(),
                    ),
                  ),
                  GoRoute(
                    path: RouteSegments.about,
                    builder: (context, state) => const AboutPage(),
                  ),
                  GoRoute(
                    path: RouteSegments.notifications,
                    builder: (context, state) => const NotificationInboxPage(),
                  ),
                  // Private conversations. `?to=<userId>` comes from an
                  // author page's "发私信": the inbox opens the conversation
                  // that already exists with that person, or offers to create
                  // one, instead of creating a duplicate.
                  GoRoute(
                    path: RouteSegments.messages,
                    builder: (context, state) => MessageInboxPage(
                      startWith: state
                          .uri
                          .queryParameters[RoutePaths.messageRecipientQuery],
                    ),
                    routes: [
                      GoRoute(
                        path: RouteSegments.messageThread,
                        builder: (context, state) => MessageThreadPage(
                          conversationId:
                              state.pathParameters[RouteSegments.idParam]!,
                          participantSearch: (query) =>
                              serviceLocator<SearchAuthors>()(query),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: RouteSegments.history,
                    builder: (context, state) => const ReadingHistoryPage(),
                  ),
                  // What this device still owes the server (issue #23).
                  GoRoute(
                    path: RouteSegments.publishQueue,
                    builder: (context, state) => const PublishQueuePage(),
                  ),
                  GoRoute(
                    path: RouteSegments.sessions,
                    builder: (context, state) => const AccountSessionsPage(),
                  ),
                  // The editorial shelf (#377): the menu row that opens this
                  // is itself only offered to an account the server named.
                  GoRoute(
                    path: RouteSegments.featuredShelf,
                    builder: (context, state) => const FeaturedShelfPage(),
                  ),
                  // Category maintenance (#381): the row that opens this is
                  // offered by the same role rule as the shelf's.
                  GoRoute(
                    path: RouteSegments.taxonomyAdmin,
                    builder: (context, state) => const TaxonomyAdminPage(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
  return AppRouterHandle._(router, refresh);
}

/// The viewer route, nested inside every tab branch so it pushes onto that
/// tab's own navigator and keeps the bottom bar plus the tab's back stack.
/// `/view/:id` (the copy in the feed branch) is the in-app deep-link path,
/// and `core/utils/article_deep_link.dart` rewrites the external forms
/// (`nowave://article/<slug>`, `https://<WEB_BASE_URL>/articles/<slug>`) onto
/// it. `:id` is the article's public slug on the no-wave backend: a link only
/// addresses it, the server still decides whether it may be read, so a link
/// to a draft or a deleted article fails in the viewer like any other fetch.
GoRoute viewerRoute() {
  return GoRoute(
    path: RouteSegments.view,
    builder: (context, state) {
      final blogId = state.pathParameters[RouteSegments.idParam]!;
      final extra = state.extra;
      return MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => serviceLocator<BlogLikedBloc>()),
          BlocProvider(
            create: (_) => BlogViewerCubit(
              getBlogById: serviceLocator<GetBlogById>(),
              blogId: blogId,
              initialBlog: extra is Blog ? extra : null,
            ),
          ),
          // The slug doubles as the comments key (issue #19); the bloc is
          // page-scoped and disposed with the viewer.
          BlocProvider(
            create: (_) => CommentBloc(
              getComments: serviceLocator<GetComments>(),
              createComment: serviceLocator<CreateComment>(),
              deleteComment: serviceLocator<DeleteComment>(),
              slug: blogId,
              // Resolved hard, like the three usecases above: this route exists
              // only in the no-wave container (`registerLocalOnlyModules` wires a
              // separate router, and it registers neither comments nor a
              // session), so a missing registration here is a wiring bug.
              sessionIdentity: serviceLocator<NowaveSessionIdentity>(),
            ),
          ),
        ],
        child: BlogViewerPage(blogId: blogId),
      );
    },
  );
}

/// The public author profile page (issue #20), nested inside every tab
/// branch so it pushes onto the current tab's stack from the viewer's
/// author row or a comment's author. `:userId` is the stable user id
/// (Blog.posterId / Comment.authorId), not a slug.
GoRoute authorRoute() {
  return GoRoute(
    path: RouteSegments.author,
    builder: (context, state) {
      final userId = state.pathParameters[RouteSegments.userIdParam]!;
      return MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (_) => AuthorCubit(
              getAuthorProfile: serviceLocator<GetAuthorProfile>(),
              followAuthor: serviceLocator<FollowAuthor>(),
              unfollowAuthor: serviceLocator<UnfollowAuthor>(),
              userId: userId,
            ),
          ),
          BlocProvider(create: (_) => serviceLocator<BlogByBloc>()),
        ],
        child: AuthorPage(userId: userId),
      );
    },
    routes: [
      for (final kind in AuthorRelationshipKind.values)
        GoRoute(
          path: kind.name,
          builder: (context, state) => BlocProvider(
            create: (_) => AuthorRelationshipsCubit(
              getRelationships: serviceLocator<GetAuthorRelationships>(),
              userId: state.pathParameters[RouteSegments.userIdParam]!,
              kind: kind,
            ),
            child: AuthorRelationshipsPage(kind: kind),
          ),
        ),
    ],
  );
}

/// The public category catalog, reached from the search tab.
///
/// Categories are the editors' filing system: the names are translated per
/// content language and the client keeps no copy, so the page reads the catalog
/// once per visit.
GoRoute categoriesRoute() {
  return GoRoute(
    path: RouteSegments.categories,
    builder: (context, state) => BlocProvider(
      create: (_) => serviceLocator<CategoriesCubit>(),
      child: const CategoriesPage(),
    ),
  );
}

/// One category's articles. `:slug` is the server's opaque taxonomy slug, the
/// only address the route accepts; a tap may pass the resolved [CategoryRef]
/// through `extra` so the title does not have to wait for a lookup.
GoRoute categoryRoute() {
  return GoRoute(
    path: RouteSegments.category,
    builder: (context, state) {
      final slug = categorySlugFromRoute(
        state.pathParameters[RouteSegments.slugParam]!,
      );
      return BlocProvider(
        create: (_) => serviceLocator<CategoryArticlesBloc>(),
        child: CategoryArticlesPage(
          slug: slug,
          knownName: categoryFromExtra(state.extra)?.name,
        ),
      );
    },
  );
}

/// The tag article list (issue #106), nested inside every tab branch so a tag
/// tapped in the feed, search results, an author's page or an article pushes
/// onto that tab's own stack and keeps the bottom bar plus its back stack.
/// `:name` is the stored tag value, not the server slug: the slug is opaque
/// and is resolved by the page itself.
GoRoute tagRoute() {
  return GoRoute(
    path: RouteSegments.tag,
    builder: (context, state) {
      final tag = tagFromRoute(
        state.pathParameters[RouteSegments.nameParam]!,
        state.extra,
      );
      return BlocProvider(
        create: (_) => serviceLocator<TagArticlesBloc>(),
        child: TagArticlesPage(tag: tag),
      );
    },
  );
}

/// The editor route, nested under the feed branch (new article from the FAB)
/// and the profile branch (editing from "my articles"). The result of the
/// pushed route reports whether anything was published, updated or deleted so
/// the page below can refresh.
///
/// `extra` is either the [Blog] being edited or a [PublishQueueEntry] to resume
/// (the queue page), never both.
GoRoute editorRoute() {
  return GoRoute(
    path: RouteSegments.editor,
    builder: (context, state) {
      final extra = state.extra;
      return BlocProvider(
        create: (_) => serviceLocator<BlogUploadBloc>(),
        child: BlogEditorPage(
          blog: extra is Blog ? extra : null,
          queueEntry: extra is PublishQueueEntry ? extra : null,
        ),
      );
    },
  );
}

/// Bridges a [Stream] (the auth cubit's state stream) into a [Listenable]
/// so [GoRouter] re-runs its redirect whenever the auth state changes.
class _StreamListenable extends ChangeNotifier {
  _StreamListenable(Stream<dynamic> stream) {
    // AppUserCubit exposes a broadcast stream. Listening to it directly is
    // deliberate: cancelling this subscription must detach from the source,
    // rather than merely pausing an `asBroadcastStream` wrapper forever.
    _subscription = stream.listen((dynamic _) {
      if (!_disposed) notifyListeners();
    });
  }

  late final StreamSubscription<dynamic> _subscription;
  bool _disposed = false;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // Cancellation detaches synchronously from a broadcast stream. The future
    // only waits for an asynchronous onCancel hook, so ChangeNotifier's sync
    // dispose contract is still honoured without leaving a listener alive.
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

/// Accepts only in-app absolute paths that are not part of the auth flow
/// itself, so a stale or crafted `redirect` parameter cannot loop the user
/// back into login or out of the app.
String? _sanitize(String? target) {
  if (target == null || !target.startsWith('/')) {
    return null;
  }
  if (RoutePaths.authFlow.any(target.startsWith)) {
    return null;
  }
  return target;
}
