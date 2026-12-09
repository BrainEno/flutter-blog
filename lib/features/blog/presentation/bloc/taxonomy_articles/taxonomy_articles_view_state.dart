import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';

import 'taxonomy_paging.dart';

/// What a taxonomy browser shows, in the words the page uses.
///
/// The two browsers keep their own states on purpose: a tag that does not
/// exist and a category that does not exist are the same *situation*, but
/// they are different words, and the pages say different things about them -
/// a category is "not found", a tag is "unknown" with the tag's name in the
/// sentence. So each browser maps its own state onto this one, and the page
/// renders this one.
///
/// The mapping is the last piece of the split. The skeleton, the failure, the
/// empty list and the list of articles are the same everywhere, and only the
/// sentence differs; a change to any of them now has to be made once, in the
/// page, instead of twice - and the one that was missed was the one a reader
/// saw.
sealed class TaxonomyArticlesViewState {
  const TaxonomyArticlesViewState();

  /// Whether this state is a finished answer rather than a wait.
  ///
  /// A pull to refresh waits for the next state that is one, so the gesture
  /// ends when the page has an answer rather than when it starts looking
  /// again.
  bool get isSettled => this is! TaxonomyArticlesViewLoading;

  /// The state for a page of articles.
  ///
  /// "The taxonomy is there and it is empty" is not "the taxonomy is gone",
  /// and the two say different things - so the decision is made once, here,
  /// and both browsers get the same answer.
  static TaxonomyArticlesViewState of({
    required String name,
    required List<Blog> articles,
    required TaxonomyPaging paging,
  }) {
    if (articles.isEmpty) return TaxonomyArticlesViewEmpty(name);
    return TaxonomyArticlesViewList(
      TaxonomyListing(name: name, articles: articles, paging: paging),
    );
  }
}

/// The browser is looking the taxonomy up.
final class TaxonomyArticlesViewLoading extends TaxonomyArticlesViewState {
  const TaxonomyArticlesViewLoading();
}

/// The server has no taxonomy under this address.
///
/// The address is kept, not the sentence: a tag says the name it was asked
/// for, a category says nothing but that the category is gone, and the two
/// sentences are the browser's own.
final class TaxonomyArticlesViewNotFound extends TaxonomyArticlesViewState {
  const TaxonomyArticlesViewNotFound(this.address);

  /// The address the page was opened with.
  final String address;
}

/// The request failed.
final class TaxonomyArticlesViewFailure extends TaxonomyArticlesViewState {
  const TaxonomyArticlesViewFailure(this.failure);

  /// Why it failed; the page localizes it.
  final Failure failure;
}

/// The taxonomy exists and nothing is filed under it.
///
/// This is not "not found": the taxonomy is there, and it is empty. The two
/// are different sentences and the browser keeps them apart.
final class TaxonomyArticlesViewEmpty extends TaxonomyArticlesViewState {
  const TaxonomyArticlesViewEmpty(this.name);

  /// The name the taxonomy is shown under.
  final String name;
}

/// The articles filed under the taxonomy.
final class TaxonomyArticlesViewList extends TaxonomyArticlesViewState {
  const TaxonomyArticlesViewList(this.listing);

  /// The articles, and where the list stands.
  final TaxonomyListing listing;
}

/// The articles of one taxonomy, and where the list stands.
///
/// The paging facts travel with the rows because they are read with them:
/// the footer of the list asks for the next page when there is one, shows
/// that it is on its way while it is, and offers a retry when it failed.
final class TaxonomyListing {
  const TaxonomyListing({
    required this.name,
    required this.articles,
    required this.paging,
  });

  /// The name the taxonomy is shown under.
  final String name;

  /// The articles shown so far.
  final List<Blog> articles;

  /// Where the list stands.
  final TaxonomyPaging paging;

  /// Whether the server may have more.
  bool get hasMore => paging.hasMore;

  /// Whether the next page is on its way.
  bool get loadingMore => paging.loadingMore;

  /// A failed next page keeps the rows already on screen and offers a retry.
  Failure? get loadMoreFailure => paging.loadMoreFailure;

  /// Whether the list may be asked for another page at all.
  bool get canRequestMore => paging.canRequestMore;
}
