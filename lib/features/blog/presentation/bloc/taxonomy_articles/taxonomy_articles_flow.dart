import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/taxonomy_ref.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import 'taxonomy_paging.dart';

/// The paging half of browsing a taxonomy, shared by the tag browser and
/// the category browser.
///
/// "Browse one tag" and "browse one category" are the same user action: take
/// a name, show the articles filed under it. Two implementations of that
/// action had drifted - one of them knew a title before its lookup
/// returned, one of them did not, and the two "there may be more" checks
/// used two numbers that happened to be equal and would not have stayed
/// equal. A change to the empty state, the loading skeleton or the retry
/// had to be made twice, and the one that was missed was the one a reader
/// saw.
///
/// This mixin is the part that is genuinely the same: resolve the address
/// once, walk the list by offset, drop the rows that were already shown,
/// and decide from the page size whether there is more. What differs - how
/// an address is resolved, which failure code means "no such thing", what
/// the states are called - is left to the two browsers.
///
/// The states stay separate on purpose, and so does the way they are built.
/// A tag that does not exist and a category that does not exist are the
/// same *situation*, but they are different words, and the pages say
/// different things: a category is "not found" and a tag is "unknown", with
/// the tag's name in the sentence. Collapsing them would mean one page
/// saying the other's sentence, and the reviewer who notices would be
/// right. So the mixin asks each browser to build its own states rather
/// than building them itself.
///
/// The taxonomy type is a parameter too: a tag browser resolves a tag and a
/// category browser resolves a category, and neither has to cast the other's
/// answer.
mixin TaxonomyArticlesFlow<TState, TTaxonomy extends TaxonomyRef> {
  /// The taxonomy the current address resolved to.
  ///
  /// A refresh reuses it: a slug only changes if an editor renames the
  /// thing, and a pull-to-refresh is not the moment to check. Re-resolving
  /// would cost a round trip per pull for no answer.
  TTaxonomy? get resolvedTaxonomy => _resolvedTaxonomy;
  TTaxonomy? _resolvedTaxonomy;

  /// The failure code that means "this address names nothing".
  ///
  /// A taxonomy that vanishes between reading its name and reading its
  /// articles is the same situation as one that never existed, and the
  /// page says so rather than showing an empty list that looks like
  /// "there is nothing here".
  String get taxonomyNotFoundCode;

  /// Turns the address the page was opened with into something the server
  /// addresses.
  ///
  /// A tag is opened by the name an article stores and has to be resolved;
  /// a category is opened by its slug and is fetched. Both answer `null`
  /// when nothing is there.
  Future<Either<Failure, TTaxonomy?>> resolveTaxonomyAddress(String address);

  /// One page of the articles filed under a resolved slug.
  Future<Either<Failure, List<Blog>>> fetchTaxonomyArticles(
    String slug,
    int offset,
  );

  /// The states this browser emits.
  TState taxonomyLoadingState();

  TState taxonomyNotFoundState(String address);

  TState taxonomyFailureState(Failure failure);

  /// The success state: the taxonomy, the articles shown, and where the
  /// list stands.
  ///
  /// Every step of the walk produces this one state - the first page, the
  /// page on its way, the page that came back, the page that failed - so
  /// the rules for moving between them are written once, here, and each
  /// browser only says what its success state looks like.
  TState taxonomyListState(
    TTaxonomy taxonomy,
    List<Blog> articles,
    TaxonomyPaging paging,
  );

  /// The articles the current state is showing.
  List<Blog> taxonomyArticlesOf(TState current);

  /// Where the list the current state is showing stands.
  TaxonomyPaging taxonomyPagingOf(TState current);

  /// Loads the first page for an address.
  ///
  /// The resolved taxonomy is passed back in so that a refresh does not pay
  /// for another lookup: a slug only changes if an editor renames the
  /// thing, and a pull-to-refresh is not the moment to check.
  Future<void> loadTaxonomyFirstPage(
    Emitter<TState> emit,
    String address,
    TTaxonomy? resolved,
  ) async {
    emit(taxonomyLoadingState());

    // The taxonomy is a `final` local rather than a `var` that is assigned
    // in a branch: a variable that may hold null is not narrowed by the
    // code that assigns it, so the two would have to be read apart.
    final TTaxonomy taxonomy;
    if (resolved != null) {
      taxonomy = resolved;
    } else {
      final answer = await resolveTaxonomyAddress(address);
      Failure? resolveFailure;
      TTaxonomy? found;
      answer.fold((failure) => resolveFailure = failure, (value) {
        found = value;
      });
      // The values were written inside the fold, so they are read out into
      // locals before they are checked - a closure does not narrow a
      // variable for the code around it.
      final failure = resolveFailure;
      if (failure != null) {
        emit(taxonomyFailureState(failure.forPresentation()));
        return;
      }
      final foundTaxonomy = found;
      if (foundTaxonomy == null) {
        emit(taxonomyNotFoundState(address));
        return;
      }
      taxonomy = foundTaxonomy;
    }
    _resolvedTaxonomy = taxonomy;

    // The walk starts again from the beginning, so the count of what the
    // server has sent starts again too.
    final res = await fetchTaxonomyArticles(taxonomy.slug, 0);
    res.fold(
      (failure) => emit(taxonomyFailureOrNotFound(failure, address)),
      (articles) => emit(_firstPageState(taxonomy, articles)),
    );
  }

  /// The state after the first page came back.
  ///
  /// The count of what the server has sent starts again with the walk: the
  /// first page is all the server has sent so far.
  TState _firstPageState(TTaxonomy taxonomy, List<Blog> articles) {
    return taxonomyListState(
      taxonomy,
      articles,
      TaxonomyPaging(
        offset: articles.length,
        hasMore: _mayHaveMore(articles),
      ),
    );
  }

  /// Walks to the next page, because the list asked for it.
  ///
  /// The list asks by itself when its footer is built, and it only does
  /// that while there is no failure on screen: a server that has already
  /// failed once is not asked twice without being asked to. A page that
  /// failed therefore waits for the reader - see [retryTaxonomyMore].
  Future<void> loadTaxonomyMore(Emitter<TState> emit, TState current) async {
    await _loadTaxonomyMore(emit, current, explicit: false);
  }

  /// Walks to the next page again, because the reader asked for it.
  ///
  /// This is the only way a failed page is asked for again. The rows on
  /// screen stay, the list keeps saying there may be more, and the reader
  /// decides whether to try once more.
  Future<void> retryTaxonomyMore(Emitter<TState> emit, TState current) async {
    await _loadTaxonomyMore(emit, current, explicit: true);
  }

  /// The one walk, told apart by who asked for it.
  Future<void> _loadTaxonomyMore(
    Emitter<TState> emit,
    TState current, {
    required bool explicit,
  }) async {
    final paging = taxonomyPagingOf(current);
    if (!paging.canRequestMore) return;
    // A failed page waits for the reader: the list does not ask again by
    // itself, because the reader is the one who means it.
    if (!explicit && paging.loadMoreFailure != null) return;

    final taxonomy = _resolvedTaxonomy;
    if (taxonomy == null) return;

    final articles = taxonomyArticlesOf(current);
    emit(taxonomyListState(taxonomy, articles, paging.loadingNext));

    // The offset is the count of what the server has sent, not the count of
    // what is on screen: a repeated row is dropped from the list, and the
    // server still counts it.
    final offset = paging.offset;
    final res = await fetchTaxonomyArticles(taxonomy.slug, offset);
    res.fold(
      (failure) => emit(
        taxonomyListState(
          taxonomy,
          articles,
          paging.failed(failure.forPresentation()),
        ),
      ),
      (more) {
        // Offset paging can repeat a row when something is published while
        // the reader scrolls; ids are stable, so drop what is already shown.
        final seen = articles.map((blog) => blog.id).toSet();
        final added = more.where((blog) => seen.add(blog.id)).toList();
        emit(
          taxonomyListState(taxonomy, [
            ...articles,
            ...added,
          ], paging.loadedMore(
            offset: offset + more.length,
            hasMore: _mayHaveMore(more),
          )),
        );
      },
    );
  }

  /// Whether the server may have more after a page of this size.
  ///
  /// The endpoint offers one signal for it: a page that comes back shorter
  /// than the size asked for is the end of the list.
  bool _mayHaveMore(List<Blog> articles) =>
      articles.length >= AppLimits.taxonomyPageSize;

  /// A taxonomy that vanished between reading its name and reading its
  /// articles is the same situation as one that never existed.
  TState taxonomyFailureOrNotFound(Failure failure, String address) {
    if (failure.code == taxonomyNotFoundCode) {
      return taxonomyNotFoundState(address);
    }
    return taxonomyFailureState(failure.forPresentation());
  }
}
