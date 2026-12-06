import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/category_paging.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/category_ref.dart';
import 'package:belog/features/blog/domain/entities/taxonomy_ref.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import '../taxonomy_articles/taxonomy_articles_flow.dart';

part 'category_articles_event.dart';
part 'category_articles_state.dart';

/// Browses one category: resolve its name once, then walk its articles by
/// offset.
///
/// A slug the server does not know, and a category that exists with nothing
/// filed under it, are different states on purpose: collapsing them into an
/// empty list is how a browsing page ends up showing unrelated content.
///
/// The walk is shared with the tag browser - see [TaxonomyArticlesFlow]. What
/// stays here is what is different about a category: it is addressed by its
/// slug, so there is nothing to resolve before the first page, and "no such
/// category" is a failure code of its own.
class CategoryArticlesBloc
    extends Bloc<CategoryArticlesEvent, CategoryArticlesState>
    with TaxonomyArticlesFlow<CategoryArticlesState> {
  final GetCategory _getCategory;
  final GetArticlesByCategory _getArticlesByCategory;

  /// The address the page was opened with.
  String? _slug;

  CategoryArticlesBloc({
    required GetCategory getCategory,
    required GetArticlesByCategory getArticlesByCategory,
  }) : _getCategory = getCategory,
       _getArticlesByCategory = getArticlesByCategory,
       super(CategoryArticlesInitial()) {
    on<CategoryArticlesRequested>(_onRequested);
    on<CategoryArticlesRefreshed>(_onRefreshed);
    on<CategoryArticlesMoreRequested>(_onMoreRequested);
  }

  @override
  int get taxonomyPageSize => kCategoryPageSize;

  @override
  String get taxonomyNotFoundCode => 'category.notFound';

  @override
  Future<Either<Failure, TaxonomyRef?>> resolveTaxonomyAddress(
    String address,
  ) => _getCategory(address);

  @override
  Future<Either<Failure, List<Blog>>> fetchTaxonomyArticles(
    String slug,
    int offset,
  ) => _getArticlesByCategory(
    CategoryArticlesParams(slug: slug, offset: offset),
  );

  @override
  CategoryArticlesState taxonomyLoadingState() => CategoryArticlesLoading();

  @override
  CategoryArticlesState taxonomyNotFoundState(String address) =>
      CategoryArticlesNotFound(slug: address);

  @override
  CategoryArticlesState taxonomySuccessState(
    TaxonomyRef taxonomy,
    List<Blog> articles,
    bool hasMore,
  ) => CategoryArticlesSuccess(
    category: taxonomy as CategoryRef,
    articles: articles,
    hasMore: hasMore,
  );

  @override
  CategoryArticlesState taxonomyFailureState(Failure failure) =>
      CategoryArticlesFailure(failure: failure);

  @override
  CategoryArticlesState taxonomyLoadingMoreState(
    CategoryArticlesState current,
  ) => (current as CategoryArticlesSuccess).copyWith(
    loadingMore: true,
    loadMoreFailure: null,
  );

  @override
  CategoryArticlesState taxonomyLoadedMoreState(
    CategoryArticlesState current,
    List<Blog> articles,
    bool hasMore,
  ) {
    final success = current as CategoryArticlesSuccess;
    return CategoryArticlesSuccess(
      category: success.category,
      articles: articles,
      hasMore: hasMore,
    );
  }

  @override
  CategoryArticlesState taxonomyLoadMoreFailedState(
    CategoryArticlesState current,
    Failure failure,
  ) => (current as CategoryArticlesSuccess).copyWith(
    loadingMore: false,
    loadMoreFailure: failure,
  );

  @override
  String taxonomySlugOf(CategoryArticlesState current) =>
      (current as CategoryArticlesSuccess).category.slug;

  @override
  List<Blog> taxonomyArticlesOf(CategoryArticlesState current) =>
      (current as CategoryArticlesSuccess).articles;

  Future<void> _onRequested(
    CategoryArticlesRequested event,
    Emitter<CategoryArticlesState> emit,
  ) async {
    final slug = event.slug.trim();
    if (slug.isEmpty) {
      emit(CategoryArticlesNotFound(slug: event.slug));
      return;
    }
    _slug = slug;
    await loadTaxonomyFirstPage(emit, slug, null);
  }

  Future<void> _onRefreshed(
    CategoryArticlesRefreshed event,
    Emitter<CategoryArticlesState> emit,
  ) async {
    final slug = _slug;
    if (slug == null) return;
    // Reuse the resolved category on refresh; a slug's name only changes if
    // an editor renames it, and a pull-to-refresh is not the moment to check.
    await loadTaxonomyFirstPage(emit, slug, resolvedTaxonomy);
  }

  Future<void> _onMoreRequested(
    CategoryArticlesMoreRequested event,
    Emitter<CategoryArticlesState> emit,
  ) async {
    final current = state;
    if (current is! CategoryArticlesSuccess) return;
    if (!current.hasMore || current.loadingMore) return;
    await loadTaxonomyMore(emit, current);
  }
}
