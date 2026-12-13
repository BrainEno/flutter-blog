import 'package:belog/core/common/entities/image_upload.dart';
import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/features/blog/domain/entities/article_editions.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/domain/entities/deleted_blog.dart';
import 'package:belog/features/blog/domain/entities/tag_ref.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_block.dart';
import 'package:belog/features/blog/domain/notion/notion_mapping_rollup.dart';
import 'package:belog/features/blog/domain/offline_library/offline_library.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:fpdart/fpdart.dart';

/// The articles of one Notion data source, read-only.
///
/// This is the second implementation of [BlogRepository], and it is the first
/// one that is not the no-wave backend. What it can do is small and stated
/// plainly: list the pages of a data source, read one page as an article, and
/// search the data source by title. Everything else answers
/// `source.unsupported`.
///
/// That answer is the point, not a gap in the writing. The no-wave backend
/// has accounts, comments, likes, a recycle bin and a publish queue; Notion
/// has a table of pages. A source that pretended to have the rest would
/// offer the reader a button that fails every time it is pressed - and the
/// app's capability declaration already says which entries a Notion source
/// does not have, so nothing should be offering them in the first place.
///
/// **The list does not read the bodies.** Notion's quota is shared by
/// everyone in the workspace and answers about three requests a second, so
/// reading the blocks of a hundred rows would be a hundred requests - and it
/// would be slow for the reader and rude to the workspace besides. The body
/// is read when the article is opened, which is the one moment it is needed.
///
/// **A row that reads badly is reported, once per column.** The mapper says
/// which configured name did not become which field, and the page that comes
/// back carries that counted (`mappingFindings`), because a list of thirty
/// articles with one wrong column name is one fact and not thirty complaints
/// (ADR 0016).
///
/// The namespace this source's rows are filed under is the data source's, not
/// an origin's: every Notion workspace answers on the same API origin, so
/// the origin cannot say whose rows these are (see `notionNamespaceFor`).
class NotionBlogRepository implements BlogRepository {
  NotionBlogRepository({
    required NotionClient client,
    required this.dataSourceId,
    this.mapper = const NotionArticleMapper(),
    this.maxBlockDepth = 3,
  }) : _client = client;

  /// The client every request goes through.
  final NotionClient _client;

  /// The data source the pages are read from.
  final String dataSourceId;

  /// How a page becomes an article.
  final NotionArticleMapper mapper;

  /// How deep the body is read.
  ///
  /// Notion's blocks nest, and each level costs one request. Three levels is
  /// enough for the shape a page usually has - a paragraph, a list, a table
  /// row - and a deeper page stops there rather than spending the
  /// workspace's quota on a structure almost nobody uses.
  final int maxBlockDepth;

  @override
  Future<Either<Failure, BlogFeedPage>> getAllBlogs({
    required int page,
    BlogFeedSource? source,
    String? cursor,
  }) async {
    if (source == BlogFeedSource.cache) {
      // There is no local cache for this source: the cache is shaped by the
      // backend that filled it, and this repository does not write to it.
      return left(_unsupported);
    }
    try {
      final answer = await _client.queryDataSource(
        dataSourceId: dataSourceId,
        cursor: cursor,
      );
      final blogs = <Blog>[];
      final read = <NotionMappedArticle>[];
      for (final row in answer.results) {
        final mapped = mapper.map(page: row);
        // A page whose status says it is a draft is not published, so it does
        // not belong in a list of articles - the same rule the no-wave
        // backend applies to its own drafts.
        if (mapped == null) continue;
        // A draft row is kept for the count below. What its columns hold is a
        // fact about the table, and a number that counted only the rows a
        // reader is allowed to see would move whenever a filter moves.
        read.add(mapped);
        if (mapped.article.isDraft) continue;
        blogs.add(mapped.article);
      }
      return right(
        BlogFeedPage(
          blogs: blogs,
          source: BlogFeedSource.network,
          // Notion's cursor is handed back exactly as it came, so the next
          // page asks for the rows this one stopped at.
          nextCursor: answer.nextCursor,
          // Notion says when a page is not the whole answer, and the app
          // says so too rather than letting the reader believe they reached
          // the end of the table.
          incompleteReason: answer.incompleteReason,
          // One line per column that did not read, instead of one per row:
          // the list has the same map for every row, so an uncounted report
          // would repeat itself as many times as there are articles.
          mappingFindings: rollUpNotionMappingIssues(
            read,
            properties: mapper.properties,
          ),
        ),
      );
    } on NotionApiException catch (error) {
      return left(error.toFailure());
    }
  }

  @override
  Future<Either<Failure, Blog>> getBlogById(
    String blogId, {
    bool requireFresh = false,
  }) async {
    try {
      final page = await _client.readPage(pageId: blogId);
      final blocks = await _readBlocks(blogId);
      final mapped = mapper.map(page: page, blocks: blocks);
      if (mapped == null) {
        return left(_notAnArticle);
      }
      return right(mapped.article);
    } on NotionApiException catch (error) {
      return left(error.toFailure());
    }
  }

  @override
  Future<Either<Failure, List<Blog>>> searchBlogs(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return right(const []);
    try {
      final answer = await _client.queryDataSource(
        dataSourceId: dataSourceId,
        filter: {
          'property': _searchedTitleProperty,
          'title': {'contains': trimmed},
        },
      );
      final blogs = <Blog>[];
      for (final row in answer.results) {
        final mapped = mapper.map(page: row);
        if (mapped == null || mapped.article.isDraft) continue;
        blogs.add(mapped.article);
      }
      return right(blogs);
    } on NotionApiException catch (error) {
      return left(error.toFailure());
    }
  }

  /// The property the search filters on.
  ///
  /// Notion's filter names the property it filters by, so the workspace's
  /// own name for the title column is the one to use - and the name the
  /// workspace was configured with is exactly that. Without one, Notion's
  /// own word for the type-marked title property is used, which is what the
  /// API documents for it.
  String get _searchedTitleProperty => mapper.properties.title ?? 'title';

  /// Reads a page's body, and the bodies nested inside it.
  ///
  /// The recursion is bounded by [maxBlockDepth]: past it the children are
  /// not read, and the block says so rather than pretending the page ends
  /// there.
  Future<List<NotionBlock>> _readBlocks(String blockId, {int depth = 0}) async {
    if (depth >= maxBlockDepth) return const [];
    final blocks = <NotionBlock>[];
    String? cursor;
    do {
      final page = await _client.readBlockChildren(
        blockId: blockId,
        cursor: cursor,
      );
      for (final raw in page.blocks) {
        blocks.add(
          NotionBlock(
            raw: raw,
            children: await _readChildren(raw, depth: depth),
          ),
        );
      }
      cursor = page.nextCursor;
    } while (cursor != null);
    return blocks;
  }

  /// The children of one block, when it has any.
  Future<List<NotionBlock>> _readChildren(
    Map<String, dynamic> raw, {
    required int depth,
  }) async {
    if (raw['has_children'] != true) return const [];
    final id = raw['id'];
    if (id is! String || id.isEmpty) return const [];
    return _readBlocks(id, depth: depth + 1);
  }

  // --- What this source cannot do -----------------------------------------
  //
  // Each of these answers the same thing: this source has no such feature.
  // The answer is a failure with a stable code, so the layer above can tell
  // "Notion cannot do this" from "Notion could not do it right now" - and
  // the capability declaration says the same thing before the button is
  // offered at all.

  @override
  Future<Either<Failure, String>> uploadCover({
    required ImageUpload image,
    WriteScope? sessionFence,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, Blog>> uploadBlog({
    ImageUpload? image,
    String? uploadedCoverUrl,
    required String title,
    required String content,
    required String posterId,
    required List<String> tags,
    WriteScope? sessionFence,
    String? idempotencyKey,
    List<String>? categoryIds,
    String? summary,
    bool publish = true,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, bool>> deleteBlog(String blogId) async =>
      left(_unsupported);

  @override
  Future<Either<Failure, List<DeletedBlog>>> getDeletedBlogs() async =>
      left(_unsupported);

  @override
  Future<Either<Failure, Blog>> restoreDeletedBlog(
    String articleId, {
    String? locale,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, BlogFeedPage>> getOnlineFeed({
    required int page,
    required BlogFeedKind kind,
    String? expectedViewerId,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, TagRef?>> resolveTag(String name) async =>
      left(_unsupported);

  @override
  Future<Either<Failure, List<Blog>>> getArticlesByTag(
    String slug, {
    required int offset,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, OfflineLibrarySnapshot>> getOfflineLibrary() async =>
      left(_unsupported);

  @override
  Future<Either<Failure, void>> clearOfflineLibrary() async =>
      left(_unsupported);

  @override
  Future<Either<Failure, List<Blog>>> getBlogsByUser(String userId) async =>
      left(_unsupported);

  @override
  Future<Either<Failure, List<Blog>>> getAuthorArticlePage(
    String userId, {
    required BlogFeedKind kind,
    required int offset,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, List<Blog>>> getMyArticles({
    required String userId,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, ArticleEditions>> getMyArticleEditions({
    required String userId,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, Blog>> editBlog({
    required String blogId,
    ArticleRevision? expectedRevision,
    required String title,
    required String content,
    required List<String> tags,
    ImageUpload? image,
    String? uploadedCoverUrl,
    String? locale,
    WriteScope? sessionFence,
    List<String>? categoryIds,
    String? summary,
    bool publish = true,
  }) async => left(_unsupported);

  @override
  Future<Either<Failure, bool>> toggleLikeBlog(
    String userId,
    String blogId,
  ) async => left(_unsupported);

  @override
  Future<Either<Failure, bool>> isBlogLiked(
    String userId,
    String blogId,
  ) async => left(_unsupported);

  @override
  Future<Either<Failure, List<Blog>>> getUserLikedBlogs(String userId) async =>
      left(_unsupported);

  @override
  Future<Either<Failure, List<Blog>>> getRelatedArticles(String blogId) async =>
      left(_unsupported);
}

/// What every operation this source does not have answers.
///
/// The code is the stable part: the layer above tells "this source cannot do
/// that" from "this source could not do it right now" by the code, and the
/// first one is not a failure to apologise for - it is a fact about the
/// source.
const Failure _unsupported = Failure(
  '这个内容源不支持这项操作',
  kind: FailureKind.validation,
  code: 'source.unsupported',
);

/// What a page that is not an article answers.
///
/// The page exists and is readable, and it still is not an article: a Notion
/// page with no title has no name to show and no body the app can render.
const Failure _notAnArticle = Failure(
  '这个 Notion 页面不是一个可读的文章',
  kind: FailureKind.validation,
  code: 'notion.notAnArticle',
);
