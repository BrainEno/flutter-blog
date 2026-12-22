import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/user/presentation/pages/notion_source_page.dart';
import 'package:belog/router/local_library_routes.dart';
import 'package:belog/router/route_paths.dart';
import 'package:go_router/go_router.dart';

/// The router for a launch with no active remote source (no `API_BASE_URL`,
/// or switched back to the device library).
///
/// It serves the Local library routes and the Notion workspace settings page
/// so readers can configure and switch to a Notion workspace without needing
/// a no-wave backend. Any other location lands on the Local library.
GoRouter createLocalOnlyRouter({
  required LocalArticleRepository Function() repository,
  required LocalArticleExporter Function() exporter,
  required LocalArticleImporter Function() importer,
  required LocalArticleMarkdownImporter Function() markdownImporter,
}) => GoRouter(
  initialLocation: RoutePaths.localLibrary,
  routes: [
    ...localLibraryRoutes(
      repository: repository,
      exporter: exporter,
      importer: importer,
      markdownImporter: markdownImporter,
      // Total, not a fallback: this router is only built when no no-wave
      // origin is active, so there is genuinely no backend origin to name.
      sourceStatus: () => ContentSourceStatus.deviceOnly,
      onOpenNotionSource: (context) => context.push(RoutePaths.notionSource),
    ),
    GoRoute(
      path: RoutePaths.notionSource,
      builder: (context, state) => const NotionSourcePage(),
    ),
  ],
  redirect: (context, state) {
    final path = state.uri.path;
    if (RoutePaths.isLocal(path) || path == RoutePaths.notionSource) {
      return null;
    }
    return RoutePaths.localLibrary;
  },
);
