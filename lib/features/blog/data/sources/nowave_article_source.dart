import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/features/blog/data/models/blog_model.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// The no-wave backend seen through the unified port.
///
/// It is an adapter, not a rewrite: every call goes to the [BlogRepository]
/// the app already had, so the existing authentication, caching, revision
/// fencing and error translation are reused unchanged. Two conversions are its
/// whole job:
///
/// * a [Blog] (no-wave's article) becomes an [Article] with source `nowave`,
///   the server revision kept as the remote revision, and the server-only
///   facts (categories, author id, draft flag) kept in [Article.sourceMetadata];
/// * an [ArticleDraft] becomes the Markdown body the traditional editor writes.
///   A body that cannot be represented as editable text is refused with an
///   explicit failure instead of being written back flattened - no-wave keeps
///   structured blocks the editor cannot round-trip.
class NowaveArticleSource implements ArticleSource {
  NowaveArticleSource({
    required this.repository,
    required this.identity,
    required this.myUserId,
    this.contentLocale,
  });

  final BlogRepository repository;

  /// The current session identity. It is read to answer [status] and to fence
  /// writes; it is never stored by this adapter.
  final NowaveSessionIdentity identity;

  /// The signed-in user id, or null. Supplied as a callback so a session
  /// change is observed without this adapter holding a stale copy.
  final String? Function() myUserId;

  /// The content language the list is read in, when the caller wants the app's
  /// current edition rather than the article's own.
  final String? contentLocale;

  @override
  ArticleSourceId get id => ArticleSourceId.nowave;

  @override
  ArticleSourceCapabilities get capabilities => ArticleSourceCapabilities.nowave;

  /// No-wave needs a signed-in account for everything this port does: the list
  /// is the author's own articles, and the writes are `/me` routes.
  @override
  Future<ArticleSourceStatus> status() async {
    final userId = myUserId();
    final token = identity.accessToken;
    if (userId == null || userId.isEmpty || token == null || token.isEmpty) {
      return const ArticleSourceStatus(
        source: ArticleSourceId.nowave,
        availability: ArticleSourceAvailability.needsAuthorization,
        capabilities: ArticleSourceCapabilities.nowave,
      );
    }
    return ArticleSourceStatus(
      source: ArticleSourceId.nowave,
      availability: ArticleSourceAvailability.ready,
      capabilities: ArticleSourceCapabilities.nowave,
      accountLabel: userId,
    );
  }

  /// A failure that means "this session is not accepted" is reported as
  /// [ArticleSourceAvailability.rejected]. Any other failure leaves the source
  /// ready: a network outage must not look like a revoked session.
  static bool isAuthorizationFailure(Failure failure) =>
      failure.kind == FailureKind.auth ||
      failure.code == 'auth.rejected' ||
      failure.code == 'session.expired';

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) async {
    final userId = myUserId();
    if (userId == null || userId.isEmpty) {
      return left(const Failure(
        '尚未登录 no-wave 账号',
        kind: FailureKind.auth,
        code: 'auth.rejected',
      ));
    }
    if (query.search.trim().isNotEmpty) {
      final result = await repository.searchBlogs(query.search.trim());
      return result.map(
        (blogs) => ArticlePage(
          items: [
            for (final blog in blogs)
              if (_visible(blog, query)) toArticle(blog),
          ],
        ),
      );
    }
    final result = await repository.getMyArticles(userId: userId);
    return result.map(
      (blogs) => ArticlePage(
        items: [
          for (final blog in blogs)
            if (_visible(blog, query)) toArticle(blog),
        ],
      ),
    );
  }

  bool _visible(Blog blog, ArticleQuery query) {
    if (!query.includeDrafts && blog.isDraft) return false;
    final tag = query.tag;
    if (tag != null && !blog.tags.contains(tag)) return false;
    return true;
  }

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) async {
    final result = await repository.getBlogById(ref.id);
    return result.map(toArticle);
  }

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) async {
    final userId = myUserId();
    if (userId == null || userId.isEmpty) {
      return left(const Failure(
        '尚未登录 no-wave 账号',
        kind: FailureKind.auth,
        code: 'auth.rejected',
      ));
    }
    // The request carries the summary as the author wrote it. An empty one is
    // passed as null so the server may write its own, exactly like the
    // existing editor does; inventing a summary here would change what the
    // article says.
    final result = await repository.uploadBlog(
      title: draft.title,
      content: draft.body,
      posterId: userId,
      tags: draft.tags,
      sessionFence: _fence(userId),
      summary: draft.summary.isEmpty ? null : draft.summary,
      publish: !draft.isDraft,
    );
    return result.map(toArticle);
  }

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) async {
    final userId = myUserId();
    if (userId == null || userId.isEmpty) {
      return left(const Failure(
        '尚未登录 no-wave 账号',
        kind: FailureKind.auth,
        code: 'auth.rejected',
      ));
    }
    final revision = ArticleRevision.parse(update.expectedRevision ?? '');
    if (revision == null) {
      // No-wave authoring fails closed without the exact revision the author
      // reviewed. Manufacturing one by re-reading would turn a conflict into
      // an overwrite.
      return left(sourceConflict(ArticleSourceId.nowave));
    }
    final result = await repository.editBlog(
      blogId: update.ref.id,
      expectedRevision: revision,
      title: update.draft.title,
      content: update.draft.body,
      tags: update.draft.tags,
      sessionFence: _fence(userId),
      locale: contentLocale,
      summary: update.draft.summary,
      publish: !update.draft.isDraft,
    );
    return result.map(toArticle);
  }

  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) =>
      repository.deleteBlog(ref.id);

  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) async {
    // requireFresh: a conflict check must never compare against the offline
    // cache, which is exactly the copy the author may have moved past.
    final result = await repository.getBlogById(ref.id, requireFresh: true);
    return result.map(toArticle);
  }

  NowaveSessionFence? _fence(String userId) =>
      NowaveSessionFence(userId: userId, generation: identity.sessionGeneration);

  /// Maps one no-wave article onto the canonical model.
  ///
  /// `content` is the Markdown the editor would edit. When the server article
  /// is structured and cannot be shown as editable Markdown, the article is
  /// still readable but marked as not editable in metadata, so a caller can
  /// refuse an edit instead of writing a flattened body.
  static Article toArticle(Blog blog) {
    final editable = blog.editableBody;
    final metadata = <String, Object?>{
      'nowave.posterId': blog.posterId,
      if (blog is BlogModel && blog.articleId.isNotEmpty)
        'nowave.articleId': blog.articleId,
      if (blog.categories.isNotEmpty)
        'nowave.categoryIds': blog.categoryIds,
      if (blog.locale.isNotEmpty) 'nowave.locale': blog.locale,
      'nowave.editable': editable != null,
      if (blog.posterAvatar != null) 'nowave.posterAvatar': blog.posterAvatar!,
    };
    final revision = blog.authoringRevision?.value;
    return Article(
      ref: ArticleRef(
        source: ArticleSourceId.nowave,
        id: ArticleRef.normalizeId(ArticleSourceId.nowave, blog.id),
      ),
      title: blog.title,
      body: editable?.markdown ?? blog.content,
      summary: blog.summary,
      tags: blog.tags,
      folder: '',
      isDraft: blog.isDraft,
      createdAt: null,
      updatedAt: blog.updatedAt,
      coverUrl: blog.imageUrl.isEmpty ? null : blog.imageUrl,
      authorName: blog.posterName,
      contentFormat: ArticleContentFormat.markdown,
      // A structured body that could not be rendered as editable Markdown is
      // the one case where this adapter hands over something it could not
      // fully read.
      contentLoss: editable == null && blog.document != null
          ? const ContentLoss(
              notes: ['nowave.not_editable_markdown'],
            )
          : ContentLoss.none,
      remote: revision == null
          ? null
          : ArticleRemoteLink(
              source: ArticleSourceId.nowave,
              id: blog.authoringArticleId ?? blog.id,
              revision: revision,
            ),
      sync: ArticleSyncState.synced,
      sourceMetadata: metadata,
    );
  }
}
