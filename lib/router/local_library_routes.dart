import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_page.dart';
import 'package:belog/features/local_library/presentation/local_library_page.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The Local source's routes.
///
/// They sit outside [RoutePaths.protectedPrefixes] on purpose: no sign-in
/// state, expired token or account switch redirects them. The pages read
/// only the device library, so there is nothing account-scoped to guard.
///
/// [repository] is read when a page is built, not when the router is, so a
/// router can be created before the Local module is registered (and in tests).
List<RouteBase> localLibraryRoutes({
  required LocalArticleRepository Function() repository,
  GlobalKey<NavigatorState>? parentNavigatorKey,
}) => [
  GoRoute(
    path: RoutePaths.localLibrary,
    parentNavigatorKey: parentNavigatorKey,
    builder: (context, state) => LocalLibraryPage(repository: repository()),
  ),
  GoRoute(
    path: RoutePaths.localNew,
    parentNavigatorKey: parentNavigatorKey,
    builder: (context, state) => LocalEditorPage(repository: repository()),
  ),
  GoRoute(
    path: RoutePaths.localArticlePattern,
    parentNavigatorKey: parentNavigatorKey,
    builder: (context, state) => LocalEditorPage(
      repository: repository(),
      articleId: state.pathParameters[RouteSegments.idParam],
    ),
  ),
];
