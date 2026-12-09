import 'package:belog/core/error/failures.dart';
import 'package:flutter/foundation.dart';

/// Where a taxonomy list stands: how far the walk has got, whether there may
/// be more, whether the next page is on its way, and how a next page that
/// failed went wrong.
///
/// The tag browser and the category browser both walk a list by offset, and
/// both had their own copy of these facts and their own rules for moving
/// between them - and the rules were where the two drifted, because a change
/// to one copy of a rule reaches one browser and misses the other. The rules
/// are written once here, so a reader of either browser reads the same facts
/// and the same moves.
@immutable
class TaxonomyPaging {
  const TaxonomyPaging({
    this.offset = 0,
    this.hasMore = false,
    this.loadingMore = false,
    this.loadMoreFailure,
  });

  /// How many articles the server has handed over, the repeated ones
  /// included.
  ///
  /// This is the offset the next page is asked for, and it is a count of
  /// what the *server* sent rather than a count of what is on screen. A
  /// server may repeat a row - something was published while the reader was
  /// scrolling - and the repeated row is dropped from the list, because ids
  /// are stable. Counting the rows on screen instead would make the offset
  /// walk backwards by the number of repeats, and the next page would ask
  /// for rows the reader has already seen.
  final int offset;

  /// Whether the server may have more articles under this taxonomy.
  final bool hasMore;

  /// Whether the next page is on its way.
  final bool loadingMore;

  /// The failure of a next page that did not arrive.
  ///
  /// The rows already on screen stay where they are; the reader is offered
  /// a retry rather than an empty list.
  final Failure? loadMoreFailure;

  /// Whether the list may be asked for another page at all.
  ///
  /// A list with nothing more to come is not asked, and a page that is on
  /// its way is not asked for twice.
  ///
  /// A failed page is *not* excluded here: the reader may ask for it again,
  /// and the reader is the one who decides. What the list must not do is
  /// ask by itself after a failure - that is the flow's rule, not this
  /// model's, because it needs to know who asked.
  bool get canRequestMore => hasMore && !loadingMore;

  /// The next page is on its way.
  ///
  /// A new attempt clears the failure of the previous one: the reader asked
  /// again, and the old reason no longer describes what is happening now.
  /// The offset does not move - the page has not come back yet.
  TaxonomyPaging get loadingNext =>
      TaxonomyPaging(offset: offset, hasMore: hasMore, loadingMore: true);

  /// The next page failed; the rows on screen stay.
  ///
  /// A failure is not an end of the list: there may still be more, and the
  /// reader is the one who decides to ask for it. The offset does not move
  /// either: the page that failed is the page the reader asks for again.
  TaxonomyPaging failed(Failure failure) => TaxonomyPaging(
    offset: offset,
    hasMore: hasMore,
    loadMoreFailure: failure,
  );

  /// The next page came back, and the list may have grown.
  ///
  /// The offset moves by the number of rows the server sent - the repeated
  /// ones included, because the server counted them.
  TaxonomyPaging loadedMore({required bool hasMore, required int offset}) =>
      TaxonomyPaging(offset: offset, hasMore: hasMore);
}
