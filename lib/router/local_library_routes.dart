import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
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
/// [sourceStatus] is a thunk for the same reason as the two ports below it: a
/// build that has a remote backend reads it from the container when the list is
/// built, and one that has none passes [ContentSourceStatus.deviceOnly] in.
///
/// [repository], [exporter] and [sourceStatus] are read when a page is built,
/// not when the router is, so a router can be created before the Local module
/// is registered (and in tests). That is also why the status thunk has to be
/// total: a builder that looks up a service which is not there would not be a
/// crash on a screen nobody reaches, it would be an empty library. The editor
/// routes take the repository and the status but not the exporter and the
/// importer: both are whole-library actions, so the only screen that offers
/// either is the list. They are separate ports for the same reason the editor
/// is given neither - a page that can ask for a file has no business being
/// built by a route that never shows one.
///
/// Every one of the three builders passes [sourceStatus] even though
/// `LocalEditorPage.sourceStatus` has a default. A default is only honest for a
/// build that has no backend, so a route that forgets it does not fail - it
/// says "this build has no remote backend" in a build that has one.
/// `test/widget/local_library_source_row_test.dart` pins the row on each route
/// for exactly that reason.
List<RouteBase> localLibraryRoutes({
  required LocalArticleRepository Function() repository,
  required LocalArticleExporter Function() exporter,
  required LocalArticleImporter Function() importer,
  required LocalArticleMarkdownImporter Function() markdownImporter,
  required ContentSourceStatus Function() sourceStatus,
  LocalArticleWriteBack? Function()? writeBack,
  void Function(BuildContext)? onOpenNotionSource,
  GlobalKey<NavigatorState>? parentNavigatorKey,
}) => [
  GoRoute(
    path: RoutePaths.localLibrary,
    parentNavigatorKey: parentNavigatorKey,
    builder: (context, state) => LocalLibraryPage(
      repository: repository(),
      exporter: exporter(),
      importer: importer(),
      markdownImporter: markdownImporter(),
      sourceStatus: sourceStatus(),
      onOpenNotionSource: onOpenNotionSource == null
          ? null
          : () => onOpenNotionSource(context),
    ),
  ),
  GoRoute(
    path: RoutePaths.localNew,
    parentNavigatorKey: parentNavigatorKey,
    builder: (context, state) => LocalEditorPage(
      repository: repository(),
      sourceStatus: sourceStatus(),
      // A thunk, resolved per build: whether a workspace can receive a write-back
      // changes inside a session, and a button that outlives the scope it points at
      // is the "button that always fails" ADR 0003 says not to ship.
      writeBack: writeBack,
    ),
  ),
  GoRoute(
    path: RoutePaths.localArticlePattern,
    parentNavigatorKey: parentNavigatorKey,
    builder: (context, state) => LocalEditorPage(
      repository: repository(),
      articleId: state.pathParameters[RouteSegments.idParam],
      sourceStatus: sourceStatus(),
      writeBack: writeBack,
    ),
  ),
];
