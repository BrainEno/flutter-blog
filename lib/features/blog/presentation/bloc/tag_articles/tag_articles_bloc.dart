import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/tag_ref.dart';
import 'package:belog/features/blog/domain/entities/taxonomy_ref.dart';
import 'package:belog/features/blog/domain/tag_paging.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_tag.dart';
import 'package:belog/features/blog/domain/usecases/resolve_tag.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import '../taxonomy_articles/taxonomy_articles_flow.dart';

part 'tag_articles_event.dart';
part 'tag_articles_state.dart';

/// Browses one tag: resolve it once, then walk its article list by offset.
///
/// The tag is addressed by the **name** an article stores (that is what the UI
/// has), and resolved to its server slug here. Both "the tag does not exist"
/// and "the tag exists but has no articles" are first-class states, because
/// collapsing them into an empty list is how a browsing page ends up showing
/// unrelated content (#106).
///
/// The walk is shared with the category browser - see
/// [TaxonomyArticlesFlow]. What stays here is what is different about a tag:
/// it is addressed by name, so it has to be resolved before it can be
/// walked, and "no such tag" is a failure code of its own.
class TagArticlesBloc extends Bloc<TagArticlesEvent, TagArticlesState>
    with TaxonomyArticlesFlow<TagArticlesState> {
  final ResolveTag _resolveTag;
  final GetArticlesByTag _getArticlesByTag;

  /// The tag the page is about, in the wording the article stored.
  String? _tagName;

  TagArticlesBloc({
    required ResolveTag resolveTag,
    required GetArticlesByTag getArticlesByTag,
  }) : _resolveTag = resolveTag,
       _getArticlesByTag = getArticlesByTag,
       super(TagArticlesInitial()) {
    on<TagArticlesRequested>(_onRequested);
    on<TagArticlesRefreshed>(_onRefreshed);
    on<TagArticlesMoreRequested>(_onMoreRequested);
  }

  @override
  int get taxonomyPageSize => kTagPageSize;

  @override
  String get taxonomyNotFoundCode => 'tag.notFound';

  @override
  Future<Either<Failure, TaxonomyRef?>> resolveTaxonomyAddress(
    String address,
  ) => _resolveTag(ResolveTagParams(name: address));

  @override
  Future<Either<Failure, List<Blog>>> fetchTaxonomyArticles(
    String slug,
    int offset,
  ) => _getArticlesByTag(TagArticlesParams(slug: slug, offset: offset));

  @override
  TagArticlesState taxonomyLoadingState() => TagArticlesLoading();

  @override
  TagArticlesState taxonomyNotFoundState(String address) =>
      TagArticlesUnknown(tag: address);

  @override
  TagArticlesState taxonomySuccessState(
    TaxonomyRef taxonomy,
    List<Blog> articles,
    bool hasMore,
  ) => TagArticlesSuccess(
    tag: taxonomy as TagRef,
    articles: articles,
    hasMore: hasMore,
  );

  @override
  TagArticlesState taxonomyFailureState(Failure failure) =>
      TagArticlesFailure(failure: failure);

  @override
  TagArticlesState taxonomyLoadingMoreState(TagArticlesState current) =>
      (current as TagArticlesSuccess).copyWith(
        loadingMore: true,
        loadMoreFailure: null,
      );

  @override
  TagArticlesState taxonomyLoadedMoreState(
    TagArticlesState current,
    List<Blog> articles,
    bool hasMore,
  ) {
    final success = current as TagArticlesSuccess;
    return TagArticlesSuccess(
      tag: success.tag,
      articles: articles,
      hasMore: hasMore,
    );
  }

  @override
  TagArticlesState taxonomyLoadMoreFailedState(
    TagArticlesState current,
    Failure failure,
  ) => (current as TagArticlesSuccess).copyWith(
    loadingMore: false,
    loadMoreFailure: failure,
  );

  @override
  String taxonomySlugOf(TagArticlesState current) =>
      (current as TagArticlesSuccess).tag.slug;

  @override
  List<Blog> taxonomyArticlesOf(TagArticlesState current) =>
      (current as TagArticlesSuccess).articles;

  Future<void> _onRequested(
    TagArticlesRequested event,
    Emitter<TagArticlesState> emit,
  ) async {
    final name = event.tag.trim();
    if (name.isEmpty) {
      emit(TagArticlesUnknown(tag: event.tag));
      return;
    }
    _tagName = name;
    await loadTaxonomyFirstPage(emit, name, null);
  }

  Future<void> _onRefreshed(
    TagArticlesRefreshed event,
    Emitter<TagArticlesState> emit,
  ) async {
    final name = _tagName;
    if (name == null) return;
    // Reuse the resolved taxonomy on refresh; a tag's slug never changes for
    // a given name, and re-resolving would cost a round trip per pull.
    await loadTaxonomyFirstPage(emit, name, resolvedTaxonomy);
  }

  Future<void> _onMoreRequested(
    TagArticlesMoreRequested event,
    Emitter<TagArticlesState> emit,
  ) async {
    final current = state;
    if (current is! TagArticlesSuccess) return;
    if (!current.hasMore || current.loadingMore) return;
    await loadTaxonomyMore(emit, current);
  }
}
