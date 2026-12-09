import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/tag_ref.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_tag.dart';
import 'package:belog/features/blog/domain/usecases/resolve_tag.dart';
import 'package:belog/features/blog/presentation/bloc/tag_articles/tag_articles_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';

class _MockResolveTag extends Mock implements ResolveTag {}

class _MockGetArticlesByTag extends Mock implements GetArticlesByTag {}

class _ResolveParamsFake extends Fake implements ResolveTagParams {}

class _ArticlesParamsFake extends Fake implements TagArticlesParams {}

const _tag = TagRef(name: '夜航', slug: 'yehang-1a2b');

Blog _blog(String id) => Blog(
  id: id,
  title: '文章 $id',
  content: '正文',
  posterId: 'u1',
  imageUrl: '',
  tags: const ['夜航'],
  updatedAt: DateTime.utc(2026),
);

List<Blog> _page(int start, int count) => [
  for (var i = 0; i < count; i++) _blog('a${start + i}'),
];

void main() {
  late _MockResolveTag resolveTag;
  late _MockGetArticlesByTag getArticlesByTag;
  late TagArticlesBloc bloc;

  setUpAll(() {
    registerFallbackValue(_ResolveParamsFake());
    registerFallbackValue(_ArticlesParamsFake());
  });

  setUp(() {
    resolveTag = _MockResolveTag();
    getArticlesByTag = _MockGetArticlesByTag();
    when(() => resolveTag(any())).thenAnswer((_) async => right(_tag));
    bloc = TagArticlesBloc(
      resolveTag: resolveTag,
      getArticlesByTag: getArticlesByTag,
    );
    addTearDown(bloc.close);
  });

  Future<TagArticlesState> settled() => bloc.stream.firstWhere(
    (state) =>
        state is TagArticlesSuccess ||
        state is TagArticlesFailure ||
        state is TagArticlesUnknown,
  );

  test('a full first page reports that more exist', () async {
    when(
      () => getArticlesByTag(any()),
    ).thenAnswer((_) async => right(_page(0, AppLimits.taxonomyPageSize)));
    final done = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    final state = await done as TagArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize));
    expect(state.hasMore, isTrue);
    expect(state.tag, _tag);
    verify(() => getArticlesByTag(any())).called(1);
  });

  test('a short first page is the whole list', () async {
    when(
      () => getArticlesByTag(any()),
    ).thenAnswer((_) async => right(_page(0, 3)));
    final done = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    final state = await done as TagArticlesSuccess;

    expect(state.articles, hasLength(3));
    expect(state.hasMore, isFalse);
  });

  test('load more appends without repeating a row', () async {
    var call = 0;
    when(() => getArticlesByTag(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      // The server repeats the last row it already handed out.
      return right([_blog('a19'), _blog('a20')]);
    });

    final first = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    await first;

    final second = bloc.stream.firstWhere(
      (state) => state is TagArticlesSuccess && !state.hasMore,
    );
    bloc.add(TagArticlesMoreRequested());
    final state = await second as TagArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize + 1));
    expect(
      state.articles.map((blog) => blog.id).toSet(),
      hasLength(AppLimits.taxonomyPageSize + 1),
    );
    expect(state.articles.last.id, 'a20');
    final params = verify(
      () => getArticlesByTag(captureAny()),
    ).captured.cast<TagArticlesParams>();
    expect(params.last.offset, AppLimits.taxonomyPageSize);
    expect(params.last.slug, _tag.slug);
  });

  test('a repeated row does not walk the offset backwards', () async {
    // Offset paging can repeat a row when something is published while the
    // reader scrolls. The repeated row is dropped from the list, because ids
    // are stable - but the server still counted it, so the next page has to
    // be asked for from where the *server* left off. Counting the rows on
    // screen instead would ask for the same page again.
    var call = 0;
    when(() => getArticlesByTag(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      if (call == 2) {
        // A full page, one of whose rows is a repeat of the last row the
        // server already sent.
        return right([
          _blog('a${AppLimits.taxonomyPageSize - 1}'),
          ..._page(AppLimits.taxonomyPageSize, AppLimits.taxonomyPageSize - 1),
        ]);
      }
      return right(_page(AppLimits.taxonomyPageSize * 2, 1));
    });

    final first = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    await first;

    final second = bloc.stream.firstWhere(
      (state) =>
          state is TagArticlesSuccess &&
          state.articles.length == AppLimits.taxonomyPageSize * 2 - 1,
    );
    bloc.add(TagArticlesMoreRequested());
    await second;

    final third = bloc.stream.firstWhere(
      (state) =>
          state is TagArticlesSuccess &&
          state.articles.length == AppLimits.taxonomyPageSize * 2,
    );
    bloc.add(TagArticlesMoreRequested());
    await third;

    final params = verify(
      () => getArticlesByTag(captureAny()),
    ).captured.cast<TagArticlesParams>();
    expect(params[0].offset, 0);
    expect(params[1].offset, AppLimits.taxonomyPageSize);
    // The server has sent 40 rows by now: 20, then 20. The list shows 39 of
    // them, because one was a repeat - and the offset must count the 40,
    // not the 39.
    expect(params[2].offset, AppLimits.taxonomyPageSize * 2);
    // The state says so too: the offset is a fact about the walk, not a
    // number the flow keeps to itself.
    expect(
      (bloc.state as TagArticlesSuccess).offset,
      AppLimits.taxonomyPageSize * 2 + 1,
    );
  });

  test('an unknown tag is its own state and reads no articles', () async {
    when(() => resolveTag(any())).thenAnswer((_) async => right(null));

    final done = settled();
    bloc.add(TagArticlesRequested(tag: '不存在的标签'));
    final state = await done;

    expect(state, isA<TagArticlesUnknown>());
    expect((state as TagArticlesUnknown).tag, '不存在的标签');
    verifyNever(() => getArticlesByTag(any()));
  });

  test('a tag that vanished mid-session is reported as unknown', () async {
    when(() => getArticlesByTag(any())).thenAnswer(
      (_) async => left(
        const Failure(
          '这个标签已不存在',
          kind: FailureKind.server,
          code: 'tag.notFound',
        ),
      ),
    );

    final done = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    final state = await done;

    expect(state, isA<TagArticlesUnknown>());
  });

  test('a network failure is retryable and keeps no rows', () async {
    var attempts = 0;
    when(() => getArticlesByTag(any())).thenAnswer((_) async {
      attempts += 1;
      if (attempts == 1) return left(Failure.networkOffline());
      return right(_page(0, 2));
    });

    final failed = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    expect(await failed, isA<TagArticlesFailure>());

    final retried = settled();
    bloc.add(TagArticlesRefreshed());
    final state = await retried as TagArticlesSuccess;

    expect(state.articles, hasLength(2));
    // The slug is resolved once; refresh does not pay for it again.
    verify(() => resolveTag(any())).called(1);
  });

  test('a failed next page keeps what is on screen', () async {
    var call = 0;
    when(() => getArticlesByTag(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      return left(Failure.networkOffline());
    });

    final first = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    await first;

    final failedMore = bloc.stream.firstWhere(
      (state) => state is TagArticlesSuccess && state.loadMoreFailure != null,
    );
    bloc.add(TagArticlesMoreRequested());
    final state = await failedMore as TagArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize));
    expect(state.loadingMore, isFalse);
    expect(state.hasMore, isTrue, reason: '失败不等于没有下一页');
  });

  test('the list does not ask for a failed page again by itself', () async {
    var call = 0;
    when(() => getArticlesByTag(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      return left(Failure.networkOffline());
    });

    final first = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    await first;

    final failedMore = bloc.stream.firstWhere(
      (state) => state is TagArticlesSuccess && state.loadMoreFailure != null,
    );
    bloc.add(TagArticlesMoreRequested());
    await failedMore;

    // The list asks for the next page by itself when it reaches its end.
    // After a failure it must not: the server has already failed once, and
    // the reader is the one who decides to ask again.
    bloc.add(TagArticlesMoreRequested());
    await Future<void>.delayed(const Duration(milliseconds: 20));

    verify(() => getArticlesByTag(any())).called(2);
    final state = bloc.state as TagArticlesSuccess;
    expect(state.loadMoreFailure, isNotNull);
    expect(state.articles, hasLength(AppLimits.taxonomyPageSize));
  });

  test('the reader asks for the failed page again', () async {
    var call = 0;
    when(() => getArticlesByTag(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      if (call == 2) return left(Failure.networkOffline());
      return right([_blog('a20')]);
    });

    final first = settled();
    bloc.add(TagArticlesRequested(tag: '夜航'));
    await first;

    final failedMore = bloc.stream.firstWhere(
      (state) => state is TagArticlesSuccess && state.loadMoreFailure != null,
    );
    bloc.add(TagArticlesMoreRequested());
    await failedMore;

    final retried = bloc.stream.firstWhere(
      (state) =>
          state is TagArticlesSuccess &&
          state.loadMoreFailure == null &&
          state.articles.length > AppLimits.taxonomyPageSize,
    );
    bloc.add(TagArticlesMoreRetried());
    final state = await retried as TagArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize + 1));
    expect(state.hasMore, isFalse);
    verify(() => getArticlesByTag(any())).called(3);
  });

  test('a blank tag never reaches the server', () async {
    final done = settled();
    bloc.add(TagArticlesRequested(tag: '  '));
    expect(await done, isA<TagArticlesUnknown>());
    verifyNever(() => resolveTag(any()));
    verifyNever(() => getArticlesByTag(any()));
  });
}
