import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/category_ref.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_category.dart';
import 'package:belog/features/blog/presentation/bloc/category_articles/category_articles_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';

class _MockGetCategory extends Mock implements GetCategory {}

class _MockGetArticlesByCategory extends Mock
    implements GetArticlesByCategory {}

class _ArticlesParamsFake extends Fake implements CategoryArticlesParams {}

const _category = CategoryRef(
  slug: 'essay-1a2b',
  name: '随笔',
  description: '短小的日常记录',
);

Blog _blog(String id) => Blog(
  id: id,
  title: '文章 $id',
  content: '正文',
  posterId: 'u1',
  imageUrl: '',
  tags: const [],
  updatedAt: DateTime.utc(2026),
);

List<Blog> _page(int start, int count) => [
  for (var i = 0; i < count; i++) _blog('a${start + i}'),
];

void main() {
  late _MockGetCategory getCategory;
  late _MockGetArticlesByCategory getArticlesByCategory;
  late CategoryArticlesBloc bloc;

  setUpAll(() => registerFallbackValue(_ArticlesParamsFake()));

  setUp(() {
    getCategory = _MockGetCategory();
    getArticlesByCategory = _MockGetArticlesByCategory();
    when(
      () => getCategory(_category.slug),
    ).thenAnswer((_) async => right(_category));
    bloc = CategoryArticlesBloc(
      getCategory: getCategory,
      getArticlesByCategory: getArticlesByCategory,
    );
    addTearDown(bloc.close);
  });

  Future<CategoryArticlesState> settled() => bloc.stream.firstWhere(
    (state) =>
        state is CategoryArticlesSuccess ||
        state is CategoryArticlesFailure ||
        state is CategoryArticlesNotFound,
  );

  test('a full first page reports that more exist', () async {
    when(
      () => getArticlesByCategory(any()),
    ).thenAnswer((_) async => right(_page(0, AppLimits.taxonomyPageSize)));

    final done = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    final state = await done as CategoryArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize));
    expect(state.hasMore, isTrue);
    expect(state.category, _category);
    verify(() => getCategory(_category.slug)).called(1);
  });

  test('a short first page is the whole list', () async {
    when(
      () => getArticlesByCategory(any()),
    ).thenAnswer((_) async => right(_page(0, 3)));

    final done = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    final state = await done as CategoryArticlesSuccess;

    expect(state.articles, hasLength(3));
    expect(state.hasMore, isFalse);
  });

  test('load more appends without repeating a row', () async {
    var call = 0;
    when(() => getArticlesByCategory(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      // The server repeats the last row it already handed out.
      return right([_blog('a19'), _blog('a20')]);
    });

    final first = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    await first;

    final second = bloc.stream.firstWhere(
      (state) => state is CategoryArticlesSuccess && !state.hasMore,
    );
    bloc.add(CategoryArticlesMoreRequested());
    final state = await second as CategoryArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize + 1));
    expect(
      state.articles.map((blog) => blog.id).toSet(),
      hasLength(AppLimits.taxonomyPageSize + 1),
    );
    final params = verify(
      () => getArticlesByCategory(captureAny()),
    ).captured.cast<CategoryArticlesParams>();
    expect(params.last.offset, AppLimits.taxonomyPageSize);
    expect(params.last.slug, _category.slug);
  });

  test('a repeated row does not walk the offset backwards', () async {
    // Offset paging can repeat a row when something is published while the
    // reader scrolls. The repeated row is dropped from the list, because ids
    // are stable - but the server still counted it, so the next page has to
    // be asked for from where the *server* left off. Counting the rows on
    // screen instead would ask for the same page again.
    var call = 0;
    when(() => getArticlesByCategory(any())).thenAnswer((_) async {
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
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    await first;

    final second = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess &&
          state.articles.length == AppLimits.taxonomyPageSize * 2 - 1,
    );
    bloc.add(CategoryArticlesMoreRequested());
    await second;

    final third = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess &&
          state.articles.length == AppLimits.taxonomyPageSize * 2,
    );
    bloc.add(CategoryArticlesMoreRequested());
    await third;

    final params = verify(
      () => getArticlesByCategory(captureAny()),
    ).captured.cast<CategoryArticlesParams>();
    expect(params[0].offset, 0);
    expect(params[1].offset, AppLimits.taxonomyPageSize);
    // The server has sent 40 rows by now: 20, then 20. The list shows 39 of
    // them, because one was a repeat - and the offset must count the 40,
    // not the 39.
    expect(params[2].offset, AppLimits.taxonomyPageSize * 2);
    // The state says so too: the offset is a fact about the walk, not a
    // number the flow keeps to itself.
    expect(
      (bloc.state as CategoryArticlesSuccess).offset,
      AppLimits.taxonomyPageSize * 2 + 1,
    );
  });

  test(
    'resolution happens once per visit, not once per page of articles',
    () async {
      when(
        () => getArticlesByCategory(any()),
      ).thenAnswer((_) async => right(_page(0, AppLimits.taxonomyPageSize)));

      final first = settled();
      bloc.add(CategoryArticlesRequested(slug: _category.slug));
      await first;

      final refreshed = bloc.stream.firstWhere(
        (state) => state is CategoryArticlesSuccess && !state.loadingMore,
      );
      bloc.add(CategoryArticlesRefreshed());
      await refreshed;

      verify(() => getCategory(_category.slug)).called(1);
    },
  );

  test('a failed next page keeps what is on screen', () async {
    var call = 0;
    when(() => getArticlesByCategory(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      return left(Failure.networkOffline());
    });

    final first = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    await first;

    final failedMore = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess && state.loadMoreFailure != null,
    );
    bloc.add(CategoryArticlesMoreRequested());
    final state = await failedMore as CategoryArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize));
    expect(state.loadingMore, isFalse);
    expect(state.hasMore, isTrue, reason: '失败不等于没有下一页');
  });

  test('the list does not ask for a failed page again by itself', () async {
    var call = 0;
    when(() => getArticlesByCategory(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      return left(Failure.networkOffline());
    });

    final first = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    await first;

    final failedMore = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess && state.loadMoreFailure != null,
    );
    bloc.add(CategoryArticlesMoreRequested());
    await failedMore;

    // The list asks for the next page by itself when it reaches its end.
    // After a failure it must not: the server has already failed once, and
    // the reader is the one who decides to ask again.
    bloc.add(CategoryArticlesMoreRequested());
    await Future<void>.delayed(const Duration(milliseconds: 20));

    verify(() => getArticlesByCategory(any())).called(2);
    final state = bloc.state as CategoryArticlesSuccess;
    expect(state.loadMoreFailure, isNotNull);
    expect(state.articles, hasLength(AppLimits.taxonomyPageSize));
  });

  test('the reader asks for the failed page again', () async {
    var call = 0;
    when(() => getArticlesByCategory(any())).thenAnswer((_) async {
      call += 1;
      if (call == 1) return right(_page(0, AppLimits.taxonomyPageSize));
      if (call == 2) return left(Failure.networkOffline());
      return right([_blog('a20')]);
    });

    final first = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    await first;

    final failedMore = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess && state.loadMoreFailure != null,
    );
    bloc.add(CategoryArticlesMoreRequested());
    await failedMore;

    final retried = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess &&
          state.loadMoreFailure == null &&
          state.articles.length > AppLimits.taxonomyPageSize,
    );
    bloc.add(CategoryArticlesMoreRetried());
    final state = await retried as CategoryArticlesSuccess;

    expect(state.articles, hasLength(AppLimits.taxonomyPageSize + 1));
    expect(state.hasMore, isFalse);
    verify(() => getArticlesByCategory(any())).called(3);
  });

  test('an unknown slug is its own state and reads no articles', () async {
    when(() => getCategory('gone-9z9z')).thenAnswer((_) async => right(null));

    final done = settled();
    bloc.add(CategoryArticlesRequested(slug: 'gone-9z9z'));
    final state = await done;

    expect(state, isA<CategoryArticlesNotFound>());
    expect((state as CategoryArticlesNotFound).slug, 'gone-9z9z');
    verifyNever(() => getArticlesByCategory(any()));
  });

  test('a category that vanished mid-session is reported as missing', () async {
    when(() => getArticlesByCategory(any())).thenAnswer(
      (_) async => left(
        const Failure(
          '这个分类已不存在',
          kind: FailureKind.server,
          code: 'category.notFound',
        ),
      ),
    );

    final done = settled();
    bloc.add(CategoryArticlesRequested(slug: _category.slug));
    final state = await done;

    expect(state, isA<CategoryArticlesNotFound>());
  });

  test(
    'a failed lookup is a retryable failure, not a missing category',
    () async {
      when(
        () => getCategory(_category.slug),
      ).thenAnswer((_) async => left(Failure.networkOffline()));

      final done = settled();
      bloc.add(CategoryArticlesRequested(slug: _category.slug));
      final state = await done;

      expect(state, isA<CategoryArticlesFailure>());
      verifyNever(() => getArticlesByCategory(any()));
    },
  );

  test('an empty slug never reaches the network', () async {
    final done = settled();
    bloc.add(CategoryArticlesRequested(slug: '  '));
    final state = await done;

    expect(state, isA<CategoryArticlesNotFound>());
    verifyNever(() => getCategory(any()));
    verifyNever(() => getArticlesByCategory(any()));
  });
}
