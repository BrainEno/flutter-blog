import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/data/sources/nowave_article_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';

/// The no-wave adapter.
///
/// Two things matter here and nothing else does: it must not touch the
/// repository at all when there is no session (so the source cannot make the
/// app look signed out), and when there *is* a session every write must carry
/// the session fence and every edit must carry the revision the author
/// reviewed - never a manufactured one.
void main() {
  late _Repository repository;
  late _Identity identity;

  setUp(() {
    repository = _Repository();
    identity = _Identity();
  });

  NowaveArticleSource build({String? userId = 'user-1'}) =>
      NowaveArticleSource(
        repository: repository,
        identity: identity,
        myUserId: () => userId,
      );

  Blog blog({String id = 'slug-1'}) => Blog(
    id: id,
    title: 'A published piece',
    content: 'Body text',
    summary: 'Summary',
    posterId: 'user-1',
    imageUrl: '',
    tags: const ['t'],
    updatedAt: DateTime.utc(2026, 3, 3),
  );

  test('without a session it reports "needs authorization" and sends nothing', () async {
    final source = build(userId: null);
    final status = await source.status();
    expect(status.availability, ArticleSourceAvailability.needsAuthorization);

    final listed = await source.list(const ArticleQuery());
    expect(listed.getLeft().toNullable()?.kind, FailureKind.auth);
    verifyZeroInteractions(repository);
  });

  test('with a session the list is the author\'s own articles', () async {
    when(
      () => repository.getMyArticles(userId: any(named: 'userId')),
    ).thenAnswer((_) async => right([blog()]));
    final page = await build().list(const ArticleQuery());
    final items = page.getRight().toNullable()!.items;
    expect(items.single.title, 'A published piece');
    expect(items.single.ref.source, ArticleSourceId.nowave);
    expect(items.single.sourceMetadata['nowave.posterId'], 'user-1');
  });

  test('drafts are hidden from a query that excludes them', () async {
    final draft = Blog(
      id: 'slug-2',
      title: 'Draft',
      content: 'x',
      posterId: 'user-1',
      imageUrl: '',
      tags: const [],
      updatedAt: DateTime.utc(2026, 3, 3),
      isDraft: true,
    );
    when(
      () => repository.getMyArticles(userId: any(named: 'userId')),
    ).thenAnswer((_) async => right([blog(), draft]));
    final visible = await build().list(
      const ArticleQuery(includeDrafts: false),
    );
    expect(visible.getRight().toNullable()!.items, hasLength(1));
  });

  test('publishing carries the session fence', () async {
    when(
      () => repository.uploadBlog(
        title: any(named: 'title'),
        content: any(named: 'content'),
        posterId: any(named: 'posterId'),
        tags: any(named: 'tags'),
        sessionFence: any(named: 'sessionFence'),
        summary: any(named: 'summary'),
        publish: any(named: 'publish'),
      ),
    ).thenAnswer((_) async => right(blog()));
    final created = await build().create(
      const ArticleDraft(
        title: 'New',
        body: 'Body',
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
    expect(created.isRight(), isTrue);
    final captured = verify(
      () => repository.uploadBlog(
        title: captureAny(named: 'title'),
        content: any(named: 'content'),
        posterId: captureAny(named: 'posterId'),
        tags: any(named: 'tags'),
        sessionFence: captureAny(named: 'sessionFence'),
        summary: any(named: 'summary'),
        publish: any(named: 'publish'),
      ),
    ).captured;
    expect(captured[0], 'New');
    expect(captured[1], 'user-1');
    final fence = captured[2] as NowaveSessionFence?;
    expect(fence?.userId, 'user-1');
    expect(fence?.generation, identity.sessionGeneration);
  });

  test('an edit without a revision is a conflict, not an overwrite', () async {
    final result = await build().update(
      ArticleUpdate(
        ref: const ArticleRef(source: ArticleSourceId.nowave, id: 'slug-1'),
        draft: const ArticleDraft(
          title: 'Edited',
          body: 'b',
          contentFormat: ArticleContentFormat.markdown,
        ),
      ),
    );
    expect(result.getLeft().toNullable()?.code, 'source.conflict');
    verifyNever(
      () => repository.editBlog(
        blogId: any(named: 'blogId'),
        expectedRevision: any(named: 'expectedRevision'),
        title: any(named: 'title'),
        content: any(named: 'content'),
        tags: any(named: 'tags'),
        uploadedCoverUrl: any(named: 'uploadedCoverUrl'),
        locale: any(named: 'locale'),
        sessionFence: any(named: 'sessionFence'),
        summary: any(named: 'summary'),
        publish: any(named: 'publish'),
      ),
    );
  });

  test('an edit with a revision passes it through untouched', () async {
    when(
      () => repository.editBlog(
        blogId: any(named: 'blogId'),
        expectedRevision: any(named: 'expectedRevision'),
        title: any(named: 'title'),
        content: any(named: 'content'),
        tags: any(named: 'tags'),
        locale: any(named: 'locale'),
        sessionFence: any(named: 'sessionFence'),
        summary: any(named: 'summary'),
        publish: any(named: 'publish'),
      ),
    ).thenAnswer((_) async => right(blog()));
    final result = await build().update(
      ArticleUpdate(
        ref: const ArticleRef(source: ArticleSourceId.nowave, id: 'slug-1'),
        draft: const ArticleDraft(
          title: 'Edited',
          body: 'b',
          contentFormat: ArticleContentFormat.markdown,
        ),
        expectedRevision: '42',
      ),
    );
    expect(result.isRight(), isTrue);
    final captured = verify(
      () => repository.editBlog(
        blogId: 'slug-1',
        expectedRevision: captureAny(named: 'expectedRevision'),
        title: any(named: 'title'),
        content: any(named: 'content'),
        tags: any(named: 'tags'),
        locale: any(named: 'locale'),
        sessionFence: any(named: 'sessionFence'),
        summary: any(named: 'summary'),
        publish: any(named: 'publish'),
      ),
    ).captured;
    expect(captured.single.toString(), '42');
  });

  test('refresh never reads the offline cache', () async {
    when(
      () => repository.getBlogById(any(), requireFresh: any(named: 'requireFresh')),
    ).thenAnswer((_) async => right(blog()));
    await build().refresh(
      const ArticleRef(source: ArticleSourceId.nowave, id: 'slug-1'),
    );
    verify(
      () => repository.getBlogById(any(), requireFresh: true),
    ).called(1);
  });

  test('a delete goes through the repository', () async {
    when(() => repository.deleteBlog('slug-1')).thenAnswer(
      (_) async => right(true),
    );
    final deleted = await build().delete(
      const ArticleRef(source: ArticleSourceId.nowave, id: 'slug-1'),
    );
    expect(deleted.getRight().toNullable(), isTrue);
  });

  test('an authorization failure is recognised, a network one is not', () {
    expect(
      NowaveArticleSource.isAuthorizationFailure(
        const Failure('x', kind: FailureKind.auth),
      ),
      isTrue,
    );
    expect(
      NowaveArticleSource.isAuthorizationFailure(
        const Failure('x', kind: FailureKind.network),
      ),
      isFalse,
    );
  });
}

class _Repository extends Mock implements BlogRepository {}

class _Identity implements NowaveSessionIdentity {
  @override
  String? get activeUserId => 'user-1';

  @override
  String? get accessToken => 'token';

  @override
  int get sessionGeneration => 7;

  @override
  Stream<void> get identityChanges => const Stream<void>.empty();
}
