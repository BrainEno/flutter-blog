import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/router/local_library_routes.dart';
import 'package:belog/router/route_paths.dart';
import 'package:go_router/go_router.dart';

/// The router for a Local-only launch (no `API_BASE_URL`).
///
/// It knows only the Local routes. Any other location, including a stale
/// no-wave deep link, lands on the Local library, because the no-wave screens
/// have no backend to talk to in this mode.
GoRouter createLocalOnlyRouter({
  required LocalArticleRepository Function() repository,
  required LocalArticleExporter Function() exporter,
  required LocalArticleImporter Function() importer,
  required LocalArticleMarkdownImporter Function() markdownImporter,
}) => GoRouter(
  initialLocation: RoutePaths.localLibrary,
  routes: localLibraryRoutes(
    repository: repository,
    exporter: exporter,
    importer: importer,
    markdownImporter: markdownImporter,
    // Total, not a fallback: this router is only built when no API origin was
    // compiled in, so there is genuinely no remote source to name here.
    sourceStatus: () => ContentSourceStatus.deviceOnly,
  ),
  redirect: (context, state) =>
      RoutePaths.isLocal(state.uri.path) ? null : RoutePaths.localLibrary,
);
