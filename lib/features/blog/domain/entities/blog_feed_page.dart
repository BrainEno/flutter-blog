import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_mapping_rollup.dart';

export 'package:belog/core/content_source/feed_kind.dart' show BlogFeedKind;

/// The source of a feed page. Cached articles may be stale or incomplete.
enum BlogFeedSource { network, cache }

/// A feed page and the source used to fetch it.
///
/// All pages in one scrolling session must use the same source. A refresh
/// starts a new session and chooses a source again.
class BlogFeedPage {
  const BlogFeedPage({
    required this.blogs,
    required this.source,
    this.nextCursor,
    this.incompleteReason,
    this.mappingFindings = const [],
  });

  final List<Blog> blogs;
  final BlogFeedSource source;

  /// What this page's rows say about the source's own columns.
  ///
  /// A source that cannot read one of its columns says so once per row, and a
  /// page is dozens of rows: [mappingFindings] is that complaint counted, so a
  /// misconfigured column is one line a reader can act on rather than thirty
  /// identical ones (ADR 0016). An empty list means every row read the
  /// way the mapping says it should - or that the source has no mapping to get
  /// wrong, which is the case for the backend repository and why this list is
  /// not a source-agnostic type: it names what a Notion table's columns are
  /// called, which is the only source with a mapping at all.
  final List<NotionMappingFinding> mappingFindings;

  /// Opaque, in-memory continuation for this network feed session. Null means
  /// this session uses the legacy offset strategy (or has no further page).
  final String? nextCursor;

  /// Why this page may be missing rows, when the source says so.
  ///
  /// A Notion query is capped, and Notion says when the answer it gave is
  /// not the whole answer. The rows are real and the list is usable - but a
  /// reader who believes they have reached the end of the table would be
  /// wrong, and the app is the one that knows it. Null means the source said
  /// the page is complete.
  final String? incompleteReason;
}
