part of 'category_articles_bloc.dart';

@immutable
sealed class CategoryArticlesState {
  /// What the page shows, in the words the page uses.
  ///
  /// The category browser keeps its own states - a category that does not
  /// exist is "not found", a tag that does not exist is "unknown" - and the
  /// shared view reads them through this. The page is therefore written
  /// once, and the two browsers still say their own words.
  TaxonomyArticlesViewState get view;
}

final class CategoryArticlesInitial extends CategoryArticlesState {
  @override
  TaxonomyArticlesViewState get view => const TaxonomyArticlesViewLoading();
}

final class CategoryArticlesLoading extends CategoryArticlesState {
  @override
  TaxonomyArticlesViewState get view => const TaxonomyArticlesViewLoading();
}

/// The server has no category with this slug (or it was removed since the link
/// was made). The page says so instead of listing everything, which is what a
/// silent empty list used to turn into.
final class CategoryArticlesNotFound extends CategoryArticlesState {
  CategoryArticlesNotFound({required this.slug});

  final String slug;

  @override
  TaxonomyArticlesViewState get view => TaxonomyArticlesViewNotFound(slug);
}

final class CategoryArticlesSuccess extends CategoryArticlesState {
  /// The category the articles are filed under.
  final CategoryRef category;

  /// The articles shown so far.
  final List<Blog> articles;

  /// Where the list stands.
  ///
  /// The facts - how far the walk has got, there may be more, the next page
  /// is on its way, the last attempt failed - travel together, so a state
  /// cannot say one thing about the list and another about the page that is
  /// on its way.
  final TaxonomyPaging paging;

  CategoryArticlesSuccess({
    required this.category,
    required this.articles,
    this.paging = const TaxonomyPaging(),
  });

  /// Whether the server may have more articles under this category.
  bool get hasMore => paging.hasMore;

  /// How many articles the server has sent, the repeated ones included.
  ///
  /// The offset the next page is asked for. It is not the length of the
  /// list: a row the server repeated is dropped from the list, and the
  /// server still counted it.
  int get offset => paging.offset;

  /// Whether the next page is on its way.
  bool get loadingMore => paging.loadingMore;

  /// A failed next page keeps the rows already on screen and offers a retry.
  Failure? get loadMoreFailure => paging.loadMoreFailure;

  bool get isEmpty => articles.isEmpty;

  @override
  TaxonomyArticlesViewState get view => TaxonomyArticlesViewState.of(
    name: category.name,
    articles: articles,
    paging: paging,
  );
}

final class CategoryArticlesFailure extends CategoryArticlesState {
  final Failure failure;

  CategoryArticlesFailure({required this.failure});

  @override
  TaxonomyArticlesViewState get view => TaxonomyArticlesViewFailure(failure);

  /// Display-safe Chinese fallback; the UI localizes via `localizedFailure`.
  String get error => failure.message;
}
