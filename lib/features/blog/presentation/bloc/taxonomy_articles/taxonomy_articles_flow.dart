import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/taxonomy_ref.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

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
mixin TaxonomyArticlesFlow<TState> {
  /// The taxonomy the current address resolved to.
  ///
  /// A refresh reuses it: a slug only changes if an editor renames the
  /// thing, and a pull-to-refresh is not the moment to check. Re-resolving
  /// would cost a round trip per pull for no answer.
  TaxonomyRef? get resolvedTaxonomy => _resolvedTaxonomy;
  TaxonomyRef? _resolvedTaxonomy;

  /// How many articles one page holds.
  ///
  /// The endpoint offers one signal for "there may be more" - a page that
  /// comes back shorter than the size asked for is the end of the list.
  int get taxonomyPageSize;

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
  Future<Either<Failure, TaxonomyRef?>> resolveTaxonomyAddress(String address);

  /// One page of the articles filed under a resolved slug.
  Future<Either<Failure, List<Blog>>> fetchTaxonomyArticles(
    String slug,
    int offset,
  );

  /// The states this browser emits.
  TState taxonomyLoadingState();

  TState taxonomyNotFoundState(String address);

  TState taxonomySuccessState(
    TaxonomyRef taxonomy,
    List<Blog> articles,
    bool hasMore,
  );

  TState taxonomyFailureState(Failure failure);

  /// The same success state, with the "loading the next page" flag raised.
  TState taxonomyLoadingMoreState(TState current);

  /// The success state after the next page came back.
  TState taxonomyLoadedMoreState(
    TState current,
    List<Blog> articles,
    bool hasMore,
  );

  /// The success state after the next page failed.
  TState taxonomyLoadMoreFailedState(TState current, Failure failure);

  /// Loads the first page for an address.
  ///
  /// The resolved taxonomy is passed back in so that a refresh does not pay
  /// for another lookup: a slug only changes if an editor renames the
  /// thing, and a pull-to-refresh is not the moment to check.
  Future<void> loadTaxonomyFirstPage(
    Emitter<TState> emit,
    String address,
    TaxonomyRef? resolved,
  ) async {
    emit(taxonomyLoadingState());

    // The taxonomy is a `final` local rather than a `var` that is assigned
    // in a branch: a variable that may hold null is not narrowed by the
    // code that assigns it, so the two would have to be read apart.
    final TaxonomyRef taxonomy;
    if (resolved != null) {
      taxonomy = resolved;
    } else {
      final answer = await resolveTaxonomyAddress(address);
      Failure? resolveFailure;
      TaxonomyRef? found;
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

    final res = await fetchTaxonomyArticles(taxonomy.slug, 0);
    res.fold(
      (failure) => emit(taxonomyFailureOrNotFound(failure, address)),
      (articles) => emit(
        taxonomySuccessState(
          taxonomy,
          articles,
          articles.length >= taxonomyPageSize,
        ),
      ),
    );
  }

  /// Walks to the next page.
  ///
  /// The caller has already established that the current state is a success
  /// state with more to come.
  Future<void> loadTaxonomyMore(Emitter<TState> emit, TState current) async {
    emit(taxonomyLoadingMoreState(current));
    final res = await fetchTaxonomyArticles(
      taxonomySlugOf(current),
      taxonomyArticlesOf(current).length,
    );
    res.fold(
      (failure) =>
          emit(taxonomyLoadMoreFailedState(current, failure.forPresentation())),
      (more) {
        // Offset paging can repeat a row when something is published while
        // the reader scrolls; ids are stable, so drop what is already shown.
        final seen = taxonomyArticlesOf(current).map((blog) => blog.id).toSet();
        final added = more.where((blog) => seen.add(blog.id)).toList();
        emit(
          taxonomyLoadedMoreState(current, [
            ...taxonomyArticlesOf(current),
            ...added,
          ], more.length >= taxonomyPageSize),
        );
      },
    );
  }

  /// A taxonomy that vanished between reading its name and reading its
  /// articles is the same situation as one that never existed.
  TState taxonomyFailureOrNotFound(Failure failure, String address) {
    if (failure.code == taxonomyNotFoundCode) {
      return taxonomyNotFoundState(address);
    }
    return taxonomyFailureState(failure.forPresentation());
  }

  /// The slug the current state's articles are filed under.
  String taxonomySlugOf(TState current);

  /// The articles the current state is showing.
  List<Blog> taxonomyArticlesOf(TState current);
}
