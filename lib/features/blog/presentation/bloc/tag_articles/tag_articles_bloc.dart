import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/tag_ref.dart';
import 'package:belog/features/blog/domain/usecases/get_articles_by_tag.dart';
import 'package:belog/features/blog/domain/usecases/resolve_tag.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import '../taxonomy_articles/taxonomy_articles_flow.dart';
import '../taxonomy_articles/taxonomy_articles_view_state.dart';
import '../taxonomy_articles/taxonomy_paging.dart';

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
    with TaxonomyArticlesFlow<TagArticlesState, TagRef> {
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
    on<TagArticlesMoreRetried>(_onMoreRetried);
  }

  @override
  String get taxonomyNotFoundCode => 'tag.notFound';

  @override
  Future<Either<Failure, TagRef?>> resolveTaxonomyAddress(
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
  TagArticlesState taxonomyFailureState(Failure failure) =>
      TagArticlesFailure(failure: failure);

  @override
  TagArticlesState taxonomyListState(
    TagRef taxonomy,
    List<Blog> articles,
    TaxonomyPaging paging,
  ) => TagArticlesSuccess(tag: taxonomy, articles: articles, paging: paging);

  @override
  List<Blog> taxonomyArticlesOf(TagArticlesState current) =>
      (current as TagArticlesSuccess).articles;

  @override
  TaxonomyPaging taxonomyPagingOf(TagArticlesState current) =>
      (current as TagArticlesSuccess).paging;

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

  /// The list reached its end and asked for the next page.
  Future<void> _onMoreRequested(
    TagArticlesMoreRequested event,
    Emitter<TagArticlesState> emit,
  ) async {
    final current = state;
    if (current is! TagArticlesSuccess) return;
    await loadTaxonomyMore(emit, current);
  }

  /// The reader asked for the page that failed again.
  Future<void> _onMoreRetried(
    TagArticlesMoreRetried event,
    Emitter<TagArticlesState> emit,
  ) async {
    final current = state;
    if (current is! TagArticlesSuccess) return;
    await retryTaxonomyMore(emit, current);
  }
}
