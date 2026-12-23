import 'package:belog/core/common/entities/image_upload.dart';
import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/features/blog/domain/entities/article_editions.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/domain/entities/category_ref.dart';
import 'package:belog/features/blog/domain/entities/deleted_blog.dart';
import 'package:belog/features/blog/domain/entities/featured_shelf_entry.dart';
import 'package:belog/features/blog/domain/entities/tag_ref.dart';
import 'package:belog/features/blog/domain/entities/taxonomy_draft.dart';
import 'package:belog/features/blog/domain/offline_library/offline_library.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/repositories/featured_shelf_repository.dart';
import 'package:belog/features/blog/domain/repositories/taxonomy_admin_repository.dart';
import 'package:fpdart/fpdart.dart';

/// Record of an uploaded cover media object stored on [FakeNowaveContractServer].
class StoredCoverAsset {
  const StoredCoverAsset({
    required this.url,
    required this.uploadedByUserId,
    required this.byteLength,
    required this.fileName,
  });

  final String url;
  final String uploadedByUserId;
  final int byteLength;
  final String fileName;
}

/// Record of a server-side article stored in [FakeNowaveContractServer].
class StoredServerArticle {
  StoredServerArticle({
    required this.articleId,
    required this.slug,
    required this.posterId,
    required this.title,
    required this.content,
    required this.tags,
    required this.coverUrl,
    required this.revision,
    required this.updatedAt,
    required this.published,
    this.categoryIds = const <String>[],
    this.summary,
    this.locale = 'zh-CN',
  });

  final String articleId;
  final String slug;
  final String posterId;
  String title;
  String content;
  List<String> tags;
  String coverUrl;
  int revision;
  DateTime updatedAt;
  bool published;
  List<String> categoryIds;
  String? summary;
  String locale;

  Blog toBlog() => Blog(
    id: slug,
    title: title,
    content: content,
    posterId: posterId,
    imageUrl: coverUrl,
    tags: List<String>.unmodifiable(tags),
    updatedAt: updatedAt,
  );

  FeaturedShelfEntry toFeaturedEntry() =>
      FeaturedShelfEntry(articleId: articleId, slug: slug, title: title);
}

/// Stateful in-process contract server simulating NoWave's publish idempotency,
/// immutable cover media lifecycle, optimistic concurrency revisions, session
/// fencing, editorial featured shelf curation, and taxonomy administration.
class FakeNowaveContractServer {
  FakeNowaveContractServer({
    this.origin = 'https://staging.nowave.invalid',
    Set<String>? editorUserIds,
  }) : editorUserIds = editorUserIds ?? <String>{'editor-1'};

  final String origin;
  final Set<String> editorUserIds;

  /// Current active session on the client side used to validate [NowaveSessionFence].
  String? currentSessionUserId;
  int currentSessionGeneration = 1;

  /// Fault injection controls.
  bool dropNextCreateResponse = false;
  bool failNextCoverUpload = false;
  bool failNextCreateWithValidation = false;
  bool featuredShelfUnavailable = false;
  bool taxonomyUnavailable = false;

  /// Server state.
  final Map<String, StoredServerArticle> articlesBySlug =
      <String, StoredServerArticle>{};
  final Map<String, StoredServerArticle> articlesById =
      <String, StoredServerArticle>{};
  final Map<String, StoredServerArticle> idempotencyLedger =
      <String, StoredServerArticle>{};
  final List<StoredCoverAsset> uploadedCovers = <StoredCoverAsset>[];
  final Map<String, List<String>> featuredByLocale = <String, List<String>>{};
  final Map<String, CategoryRef> categoriesById = <String, CategoryRef>{};

  /// Request telemetry for strict contract assertions.
  int coverUploadCallCount = 0;
  int createArticleCallCount = 0;
  int editArticleCallCount = 0;
  final List<String?> observedIdempotencyKeys = <String?>[];

  int _nextArticleSeq = 1;
  int _nextCoverSeq = 1;
  int _nextCategorySeq = 1;

  late final BlogRepository blogRepository = _FakeBlogRepository(this);
  late final FeaturedShelfRepository featuredShelfRepository =
      _FakeFeaturedShelfRepository(this);
  late final TaxonomyAdminRepository taxonomyAdminRepository =
      _FakeTaxonomyAdminRepository(this);

  /// Returns cover URLs uploaded to the media store that are not referenced by
  /// any stored article.
  List<String> get orphanCoverUrls {
    final referenced = articlesBySlug.values
        .map((a) => a.coverUrl)
        .where((u) => u.isNotEmpty)
        .toSet();
    return uploadedCovers
        .map((c) => c.url)
        .where((u) => !referenced.contains(u))
        .toList(growable: false);
  }

  /// Seeds an article directly on the server (useful for edit/conflict/featured
  /// contract tests).
  StoredServerArticle seedArticle({
    required String slug,
    required String posterId,
    required String title,
    String content = 'Seeded content',
    List<String> tags = const <String>[],
    String coverUrl = '',
    int revision = 1,
    bool published = true,
    String locale = 'zh-CN',
  }) {
    final articleId = 'art-${_nextArticleSeq++}';
    final record = StoredServerArticle(
      articleId: articleId,
      slug: slug,
      posterId: posterId,
      title: title,
      content: content,
      tags: List<String>.of(tags),
      coverUrl: coverUrl,
      revision: revision,
      updatedAt: DateTime.utc(2026, 12, 20),
      published: published,
      locale: locale,
    );
    articlesBySlug[slug] = record;
    articlesById[articleId] = record;
    return record;
  }

  /// Seeds a category directly on the server.
  CategoryRef seedCategory({
    required String slug,
    required String name,
    String description = '',
    String? id,
  }) {
    final resolvedId = id ?? 'cat-${_nextCategorySeq++}';
    final ref = CategoryRef(
      id: resolvedId,
      slug: slug,
      name: name,
      description: description,
    );
    categoriesById[resolvedId] = ref;
    return ref;
  }

  Failure? _validateFence(WriteScope? scope) {
    if (scope == null) return null;
    if (scope is! NowaveSessionFence) {
      return const Failure(
        'Unsupported write scope',
        kind: FailureKind.auth,
        code: 'auth.invalidScope',
      );
    }
    if (currentSessionUserId == null ||
        scope.userId != currentSessionUserId ||
        scope.generation != currentSessionGeneration) {
      return const Failure(
        'Session changed during write',
        kind: FailureKind.auth,
        code: 'auth.sessionChanged',
      );
    }
    return null;
  }

  String _nextCoverUrl() => '$origin/api/v1/media/cover-${_nextCoverSeq++}';
}

class _FakeBlogRepository implements BlogRepository {
  _FakeBlogRepository(this._server);

  final FakeNowaveContractServer _server;

  @override
  Future<Either<Failure, String>> uploadCover({
    required ImageUpload image,
    WriteScope? sessionFence,
  }) async {
    _server.coverUploadCallCount++;
    final fenceErr = _server._validateFence(sessionFence);
    if (fenceErr != null) return left(fenceErr);

    if (_server.failNextCoverUpload) {
      _server.failNextCoverUpload = false;
      return left(
        const Failure(
          'Cover upload timed out',
          kind: FailureKind.network,
          code: 'network.timeout',
        ),
      );
    }

    final url = _server._nextCoverUrl();
    final userId = sessionFence is NowaveSessionFence
        ? sessionFence.userId
        : (_server.currentSessionUserId ?? 'anonymous');
    _server.uploadedCovers.add(
      StoredCoverAsset(
        url: url,
        uploadedByUserId: userId,
        byteLength: image.bytes.length,
        fileName: image.mimeType,
      ),
    );
    return right(url);
  }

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
  }) async {
    _server.createArticleCallCount++;
    _server.observedIdempotencyKeys.add(idempotencyKey);

    final fenceErr = _server._validateFence(sessionFence);
    if (fenceErr != null) return left(fenceErr);

    if (_server.failNextCreateWithValidation) {
      _server.failNextCreateWithValidation = false;
      return left(
        const Failure(
          'Title exceeds server limit',
          kind: FailureKind.validation,
          code: 'client.validation',
        ),
      );
    }

    String resolvedCover = uploadedCoverUrl ?? '';
    if (resolvedCover.isEmpty && image != null) {
      final uploadRes = await uploadCover(
        image: image,
        sessionFence: sessionFence,
      );
      if (uploadRes.isLeft()) {
        return left(uploadRes.getLeft().toNullable()!);
      }
      resolvedCover = uploadRes.getRight().toNullable()!;
    }

    final ledgerKey = idempotencyKey == null || idempotencyKey.isEmpty
        ? null
        : '$posterId::$idempotencyKey';

    StoredServerArticle stored;
    if (ledgerKey != null && _server.idempotencyLedger.containsKey(ledgerKey)) {
      stored = _server.idempotencyLedger[ledgerKey]!;
    } else {
      final seq = _server._nextArticleSeq++;
      final slug = 'article-$seq';
      stored = StoredServerArticle(
        articleId: 'art-$seq',
        slug: slug,
        posterId: posterId,
        title: title,
        content: content,
        tags: List<String>.of(tags),
        coverUrl: resolvedCover,
        revision: 1,
        updatedAt: DateTime.utc(2026, 12, 23, 0, seq),
        published: publish,
        categoryIds: List<String>.of(categoryIds ?? const <String>[]),
        summary: summary,
      );
      _server.articlesBySlug[slug] = stored;
      _server.articlesById[stored.articleId] = stored;
      if (ledgerKey != null) {
        _server.idempotencyLedger[ledgerKey] = stored;
      }
    }

    if (_server.dropNextCreateResponse) {
      _server.dropNextCreateResponse = false;
      return left(
        const Failure(
          'Connection dropped after server commit',
          kind: FailureKind.network,
          code: 'network.responseDropped',
        ),
      );
    }

    return right(stored.toBlog());
  }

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
  }) async {
    _server.editArticleCallCount++;
    final fenceErr = _server._validateFence(sessionFence);
    if (fenceErr != null) return left(fenceErr);

    final existing = _server.articlesBySlug[blogId];
    if (existing == null) {
      return left(
        const Failure(
          'Article not found',
          kind: FailureKind.server,
          code: 'article.notFound',
        ),
      );
    }

    if (expectedRevision == null ||
        expectedRevision.value != '${existing.revision}') {
      return left(
        const Failure(
          'Revision conflict',
          kind: FailureKind.validation,
          code: 'article.revisionConflict',
        ),
      );
    }

    if (uploadedCoverUrl != null && uploadedCoverUrl.isNotEmpty) {
      existing.coverUrl = uploadedCoverUrl;
    } else if (image != null) {
      final uploadRes = await uploadCover(
        image: image,
        sessionFence: sessionFence,
      );
      if (uploadRes.isLeft()) {
        return left(uploadRes.getLeft().toNullable()!);
      }
      existing.coverUrl = uploadRes.getRight().toNullable()!;
    }

    existing
      ..title = title
      ..content = content
      ..tags = List<String>.of(tags)
      ..revision = existing.revision + 1
      ..published = publish
      ..updatedAt = existing.updatedAt.add(const Duration(minutes: 1));
    if (categoryIds != null) {
      existing.categoryIds = List<String>.of(categoryIds);
    }
    if (summary != null) {
      existing.summary = summary;
    }

    return right(existing.toBlog());
  }

  @override
  Future<Either<Failure, Blog>> getBlogById(
    String blogId, {
    bool requireFresh = false,
  }) async {
    final existing = _server.articlesBySlug[blogId];
    if (existing == null) {
      return left(const Failure('Not found', kind: FailureKind.server));
    }
    return right(existing.toBlog());
  }

  @override
  Future<Either<Failure, bool>> deleteBlog(String blogId) async {
    final removed = _server.articlesBySlug.remove(blogId);
    if (removed == null) {
      return left(const Failure('Not found', kind: FailureKind.server));
    }
    _server.articlesById.remove(removed.articleId);
    return right(true);
  }

  @override
  Future<Either<Failure, List<DeletedBlog>>> getDeletedBlogs() async =>
      right(const <DeletedBlog>[]);

  @override
  Future<Either<Failure, Blog>> restoreDeletedBlog(
    String articleId, {
    String? locale,
  }) async => left(const Failure('Not implemented'));

  @override
  Future<Either<Failure, BlogFeedPage>> getAllBlogs({
    required int page,
    BlogFeedSource? source,
    String? cursor,
  }) async => right(
    BlogFeedPage(
      blogs: _server.articlesBySlug.values
          .where((a) => a.published)
          .map((a) => a.toBlog())
          .toList(growable: false),
      source: BlogFeedSource.network,
    ),
  );

  @override
  Future<Either<Failure, BlogFeedPage>> getOnlineFeed({
    required int page,
    required BlogFeedKind kind,
    String? expectedViewerId,
  }) => getAllBlogs(page: page);

  @override
  Future<Either<Failure, TagRef?>> resolveTag(String name) async => right(null);

  @override
  Future<Either<Failure, List<Blog>>> getArticlesByTag(
    String slug, {
    required int offset,
  }) async => right(const <Blog>[]);

  @override
  Future<Either<Failure, List<Blog>>> searchBlogs(String query) async =>
      right(const <Blog>[]);

  @override
  Future<Either<Failure, OfflineLibrarySnapshot>> getOfflineLibrary() async =>
      left(const Failure('Not implemented'));

  @override
  Future<Either<Failure, void>> clearOfflineLibrary() async => right(null);

  @override
  Future<Either<Failure, List<Blog>>> getBlogsByUser(String userId) async =>
      right(
        _server.articlesBySlug.values
            .where((a) => a.posterId == userId && a.published)
            .map((a) => a.toBlog())
            .toList(growable: false),
      );

  @override
  Future<Either<Failure, List<Blog>>> getAuthorArticlePage(
    String userId, {
    required BlogFeedKind kind,
    required int offset,
  }) => getBlogsByUser(userId);

  @override
  Future<Either<Failure, List<Blog>>> getMyArticles({
    required String userId,
  }) async => right(
    _server.articlesBySlug.values
        .where((a) => a.posterId == userId)
        .map((a) => a.toBlog())
        .toList(growable: false),
  );

  @override
  Future<Either<Failure, ArticleEditions>> getMyArticleEditions({
    required String userId,
  }) async => right(
    ArticleEditions(
      blogs: _server.articlesBySlug.values
          .where((a) => a.posterId == userId)
          .map((a) => a.toBlog())
          .toList(growable: false),
      locales: const <String>['zh-CN'],
    ),
  );

  @override
  Future<Either<Failure, bool>> toggleLikeBlog(
    String userId,
    String blogId,
  ) async => right(true);

  @override
  Future<Either<Failure, bool>> isBlogLiked(
    String userId,
    String blogId,
  ) async => right(false);

  @override
  Future<Either<Failure, List<Blog>>> getUserLikedBlogs(String userId) async =>
      right(const <Blog>[]);

  @override
  Future<Either<Failure, List<Blog>>> getRelatedArticles(String blogId) async =>
      right(const <Blog>[]);
}

class _FakeFeaturedShelfRepository implements FeaturedShelfRepository {
  _FakeFeaturedShelfRepository(this._server);

  final FakeNowaveContractServer _server;

  @override
  Future<Either<Failure, List<FeaturedShelfEntry>>> load({
    required String locale,
  }) async {
    final ids = _server.featuredByLocale[locale];
    if (ids == null) {
      return right(
        _server.articlesBySlug.values
            .where((a) => a.published && a.locale == locale)
            .map((a) => a.toFeaturedEntry())
            .toList(growable: false),
      );
    }
    final entries = <FeaturedShelfEntry>[];
    for (final id in ids) {
      final article = _server.articlesById[id];
      if (article != null && article.published) {
        entries.add(article.toFeaturedEntry());
      }
    }
    return right(entries);
  }

  @override
  Future<Either<Failure, List<FeaturedShelfEntry>>> browse({
    required String locale,
    String query = '',
  }) async {
    final needle = query.trim().toLowerCase();
    final matches = _server.articlesBySlug.values
        .where((a) => a.published && a.locale == locale)
        .where(
          (a) =>
              needle.isEmpty ||
              a.title.toLowerCase().contains(needle) ||
              a.content.toLowerCase().contains(needle),
        )
        .map((a) => a.toFeaturedEntry())
        .toList(growable: false);
    return right(matches);
  }

  @override
  Future<Either<Failure, FeaturedShelfSaveResult>> save({
    required WriteScope fence,
    required String locale,
    required List<String> articleIds,
  }) async {
    final problem = featuredShelfProblem(articleIds);
    if (problem != null) {
      return left(
        Failure(
          'Invalid featured shelf list',
          kind: FailureKind.validation,
          code: problem,
        ),
      );
    }

    final fenceErr = _server._validateFence(fence);
    if (fenceErr != null) return left(fenceErr);

    if (_server.featuredShelfUnavailable) {
      return right(const FeaturedShelfSaveResult.unavailable());
    }

    final userId = (fence as NowaveSessionFence).userId;
    if (!_server.editorUserIds.contains(userId)) {
      return right(const FeaturedShelfSaveResult.refused());
    }

    final validIds = articleIds
        .where((id) => _server.articlesById[id]?.published ?? false)
        .toList(growable: false);
    _server.featuredByLocale[locale] = validIds;
    return right(
      FeaturedShelfSaveResult(FeaturedShelfSave.stored, storedIds: validIds),
    );
  }
}

class _FakeTaxonomyAdminRepository implements TaxonomyAdminRepository {
  _FakeTaxonomyAdminRepository(this._server);

  final FakeNowaveContractServer _server;

  @override
  Future<Either<Failure, List<CategoryRef>>> catalogue() async =>
      right(_server.categoriesById.values.toList(growable: false));

  @override
  Future<Either<Failure, TaxonomyWrite>> create({
    required WriteScope fence,
    required TaxonomyDraft draft,
  }) async {
    final problem = taxonomyDraftProblem(draft);
    if (problem != null) {
      return left(
        Failure(
          'Invalid taxonomy draft',
          kind: FailureKind.validation,
          code: problem,
        ),
      );
    }

    final fenceErr = _server._validateFence(fence);
    if (fenceErr != null) return left(fenceErr);

    if (_server.taxonomyUnavailable) {
      return right(TaxonomyWrite.unavailable);
    }

    final userId = (fence as NowaveSessionFence).userId;
    if (!_server.editorUserIds.contains(userId)) {
      return right(TaxonomyWrite.refused);
    }

    final duplicateSlug = _server.categoriesById.values.any(
      (c) => c.slug == draft.slug,
    );
    if (duplicateSlug) {
      return left(
        const Failure(
          'Slug already exists',
          kind: FailureKind.validation,
          code: 'taxonomy.duplicateSlug',
        ),
      );
    }

    _server.seedCategory(
      slug: draft.slug,
      name: draft.name,
      description: draft.description,
    );
    return right(TaxonomyWrite.done);
  }

  @override
  Future<Either<Failure, TaxonomyWrite>> remove({
    required WriteScope fence,
    required String id,
  }) async {
    if (id.trim().isEmpty) {
      return left(
        const Failure(
          'Missing taxonomy id',
          kind: FailureKind.validation,
          code: 'taxonomy.missingId',
        ),
      );
    }

    final fenceErr = _server._validateFence(fence);
    if (fenceErr != null) return left(fenceErr);

    if (_server.taxonomyUnavailable) {
      return right(TaxonomyWrite.unavailable);
    }

    final userId = (fence as NowaveSessionFence).userId;
    if (!_server.editorUserIds.contains(userId)) {
      return right(TaxonomyWrite.refused);
    }

    final removed = _server.categoriesById.remove(id);
    if (removed == null) {
      return right(TaxonomyWrite.notRemoved);
    }
    return right(TaxonomyWrite.done);
  }
}
