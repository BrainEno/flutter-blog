part of 'blog_remote_data_source.dart';

/// Authenticated mutations extracted from [BlogRemoteDataSourceImpl].
///
/// This boundary owns request bodies and conditional-write validation. Reads
/// never create a revision or session side effect, which makes retry and queue
/// callers auditably use the correct operation.
mixin _BlogRemoteWriteOperations on _BlogRemoteOperationContext {
  Future<BlogModel> uploadBlog(
    BlogModel blog, {
    NowaveSessionFence? sessionFence,
    String? idempotencyKey,
    List<String>? categoryIds,
  }) {
    return _guard(() async {
      final tagIds = await _tags.resolveIds(blog.tags, sessionFence);
      final payload = articleBodyPayload(
        content: blog.content,
        coverUrl: blog.imageUrl.isNotEmpty ? blog.imageUrl : null,
      );
      final body = <String, dynamic>{
        'title': blog.title,
        'contentBlocks': payload.blocks,
        'contentBlocksVersion': payload.version,
        // A draft is stored on the server but stays private to its author.
        'publish': !blog.isDraft,
        'locale': _locale,
        // The author's own summary; without one no-wave writes it from the
        // body.
        if (blog.serverSummary case final String summary
            when summary.trim().isNotEmpty)
          'summary': summary.trim(),
        // Sent even when empty: an omitted `tagIds` means "leave the tags
        // alone", so a cleared list would silently come back on the next read.
        'tagIds': tagIds,
        'categoryIds': ?categoryIds,
      };
      // The server replays a repeated `Idempotency-Key` instead of creating a
      // second article, which is what makes a queued publish safe to retry
      // after a lost response (#23). The key is stable per intent, so a 401
      // refresh-and-replay keeps it too.
      final headers = idempotencyKey == null || idempotencyKey.isEmpty
          ? null
          : <String, String>{'Idempotency-Key': idempotencyKey};
      final data = sessionFence == null
          ? await client.postJson('/articles', body, extraHeaders: headers)
          : await client.postJson(
              '/articles',
              body,
              extraHeaders: headers,
              sessionFence: sessionFence,
            );
      return BlogModel.fromNowaveArticle(articlePayloadMap(data));
    });
  }

  Future<String> uploadBlogImage({
    required ImageUpload image,
    NowaveSessionFence? sessionFence,
  }) {
    return _guard(() async {
      // A lost response does not prove the upload failed: the server may
      // already have stored a new asset. Media has no idempotency key yet,
      // so do not silently create another one on a transport retry.
      final asset = sessionFence == null
          ? await client.uploadMedia(image.bytes, image.mimeType)
          : await client.uploadMedia(
              image.bytes,
              image.mimeType,
              sessionFence: sessionFence,
            );
      return client.mediaUri(asset.id).toString();
    });
  }

  Future<BlogModel> editBlog(
    BlogModel blog, {
    ArticleRevision? expectedRevision,
    NowaveSessionFence? sessionFence,
    List<String>? categoryIds,
  }) {
    return _guard(() async {
      final condition = expectedRevision;
      if (condition == null) {
        throw const ServerException(
          '服务器没有提供可验证的文章版本，请刷新后再编辑',
          kind: FailureKind.validation,
          code: 'article.revisionRequired',
        );
      }
      if (blog.articleId.isEmpty) {
        throw const ServerException(
          '该文章缺少服务端编号，无法更新，请尝试重新打开后再编辑',
          kind: FailureKind.validation,
          code: 'article.idUpdate',
        );
      }
      if (!blog.plainEditorCompatible || blog.serverSummary == null) {
        throw const ServerException(
          '无法安全保留这篇文章的正文或摘要，请在 no-wave 网页编辑',
          kind: FailureKind.validation,
          code: 'article.structuredEditUnsupported',
        );
      }
      final tagIds = await _tags.resolveIds(blog.tags, sessionFence);
      final payload = articleBodyPayload(
        content: blog.content,
        coverUrl: blog.imageUrl.isNotEmpty ? blog.imageUrl : null,
      );
      final body = <String, dynamic>{
        'slug': blog.id,
        'title': blog.title,
        // The freshly fetched server summary, unless the author rewrote it
        // (the repository puts their text here). An empty value is
        // regenerated from the body by no-wave's write normalization.
        'summary': blog.serverSummary,
        'contentBlocks': payload.blocks,
        'contentBlocksVersion': payload.version,
        // The author's choice: publish, keep a draft, or take a published
        // article back to a draft.
        'publish': !blog.isDraft,
        // The edition this body belongs to, not the language the app happens
        // to display right now: `PUT` inserts or replaces exactly the named
        // translation.
        'locale': _editionLocale(blog.locale),
        // See the create path: an omitted `tagIds` keeps the stored tags, so
        // removing the last tag would otherwise never reach the server.
        'tagIds': tagIds,
        // Atomic server condition. This stays an opaque decimal string: a
        // conversion through Dart number types would corrupt large revisions.
        'expectedRevision': condition.value,
        'categoryIds': ?categoryIds,
      };
      final data = sessionFence == null
          ? await client.putJson('/articles/${blog.articleId}', body)
          : await client.putJson(
              '/articles/${blog.articleId}',
              body,
              sessionFence: sessionFence,
            );
      return BlogModel.fromNowaveArticle(articlePayloadMap(data));
    });
  }

  Future<bool> deleteArticle(String articleId) {
    return _guard(() async {
      if (articleId.isEmpty) {
        throw const ServerException(
          '该文章缺少服务端编号，无法删除',
          kind: FailureKind.validation,
          code: 'article.idDelete',
        );
      }
      // 200 with `{id, deletedAt}` means tombstoned; every other outcome
      // (404 not-yours-or-gone, 403 foreign author, ...) throws. The fence
      // makes a page belonging to an old account refuse to delete into the
      // new one, and the client refuses if the account changes mid-flight.
      final fence = identity == null ? null : requireActiveFence();
      await client.deleteJson('/articles/$articleId', sessionFence: fence);
      return true;
    });
  }

  Future<List<DeletedBlog>> getDeletedBlogs() {
    return _guard(() async {
      final fence = identity == null ? null : requireActiveFence();
      final data = await retryOnConnectionClosed(
        () => fence == null
            ? client.getJson(
                '/me/articles/deleted',
                query: {
                  'limit': '${AppLimits.articleListLimit}',
                  'locale': _locale,
                },
              )
            : client.getJsonForViewer(
                '/me/articles/deleted',
                expectedUserId: fence.userId,
                query: {
                  'limit': '${AppLimits.articleListLimit}',
                  'locale': _locale,
                },
              ),
      );
      if (data is List) {
        return data
            .whereType<Map<String, dynamic>>()
            .map(DeletedBlogModel.fromNowaveArticle)
            .toList();
      }
      throw ServerException(
        '服务器返回了无法解析的数据',
        kind: FailureKind.server,
        code: 'server.parse',
        cause: data,
      );
    });
  }

  Future<BlogModel> restoreArticle(String articleId, {String? locale}) {
    return _guard(() async {
      if (articleId.isEmpty) {
        throw const ServerException(
          '该文章缺少服务端编号，无法恢复',
          kind: FailureKind.validation,
          code: 'article.idRestore',
        );
      }
      // The restore route reads the locale from the query string, and a
      // tombstone of a non-default edition must name its own language or the
      // server looks for a translation that is not the one in the bin.
      final fence = identity == null ? null : requireActiveFence();
      final data = await client.postJson(
        '/articles/$articleId/restore',
        null,
        query: {'locale': _editionLocale(locale)},
        sessionFence: fence,
      );
      return BlogModel.fromNowaveArticle(articlePayloadMap(data));
    });
  }
}
