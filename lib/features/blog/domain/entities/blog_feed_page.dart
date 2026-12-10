import 'package:belog/features/blog/domain/entities/blog.dart';

/// Which server-side article ordering or audience is selected.
///
/// Only [BlogFeedKind.latest] has a compatible local cache. Editorial order,
/// popularity and follow relationships cannot be reconstructed from it.
enum BlogFeedKind { latest, featured, popular, following }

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
  });

  final List<Blog> blogs;
  final BlogFeedSource source;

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
