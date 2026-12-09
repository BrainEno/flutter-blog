import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/category_ref.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import '../taxonomy_articles/taxonomy_articles_flow.dart';
import '../taxonomy_articles/taxonomy_articles_view_state.dart';
import '../taxonomy_articles/taxonomy_paging.dart';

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
    with TaxonomyArticlesFlow<CategoryArticlesState, CategoryRef> {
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
    on<CategoryArticlesMoreRetried>(_onMoreRetried);
  }

  @override
  String get taxonomyNotFoundCode => 'category.notFound';

  @override
  Future<Either<Failure, CategoryRef?>> resolveTaxonomyAddress(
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
  CategoryArticlesState taxonomyFailureState(Failure failure) =>
      CategoryArticlesFailure(failure: failure);

  @override
  CategoryArticlesState taxonomyListState(
    CategoryRef taxonomy,
    List<Blog> articles,
    TaxonomyPaging paging,
  ) => CategoryArticlesSuccess(
    category: taxonomy,
    articles: articles,
    paging: paging,
  );

  @override
  List<Blog> taxonomyArticlesOf(CategoryArticlesState current) =>
      (current as CategoryArticlesSuccess).articles;

  @override
  TaxonomyPaging taxonomyPagingOf(CategoryArticlesState current) =>
      (current as CategoryArticlesSuccess).paging;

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

  /// The list reached its end and asked for the next page.
  Future<void> _onMoreRequested(
    CategoryArticlesMoreRequested event,
    Emitter<CategoryArticlesState> emit,
  ) async {
    final current = state;
    if (current is! CategoryArticlesSuccess) return;
    await loadTaxonomyMore(emit, current);
  }

  /// The reader asked for the page that failed again.
  Future<void> _onMoreRetried(
    CategoryArticlesMoreRetried event,
    Emitter<CategoryArticlesState> emit,
  ) async {
    final current = state;
    if (current is! CategoryArticlesSuccess) return;
    await retryTaxonomyMore(emit, current);
  }
}
