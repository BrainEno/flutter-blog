import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_end_mark.dart';
import 'package:belog/core/design/components/no_wave_entrance.dart';
import 'package:belog/core/design/components/no_wave_list_note.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/presentation/bloc/taxonomy_articles/taxonomy_articles_view_state.dart';
import 'package:belog/features/blog/presentation/tag_navigation.dart';
import 'package:belog/features/blog/presentation/widgets/blog_card.dart';
import 'package:belog/features/blog/presentation/widgets/blog_feed_skeleton.dart';
import 'package:belog/router/route_paths.dart';
import 'package:belog/router/shell_branch_location.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// The list of articles filed under one taxonomy, and the two pages around
/// it.
///
/// "Browse one tag" and "browse one category" show the same thing: a list
/// of article cards, a footer that asks for the next page while there is
/// one, an end mark when there is not, and a retry when the next page
/// fails. Two implementations of that had drifted - a change to the footer
/// or the retry had to be made twice, and the one that was missed was the
/// one a reader saw.
///
/// What is left to each page is its wording: what an unknown taxonomy is
/// called, what an empty one is called, and what the title says. Those
/// differ on purpose - a category is "not found" and a tag is "unknown" with
/// its name in the sentence - and they are passed in rather than shared.
class TaxonomyArticlesList extends StatelessWidget {
  const TaxonomyArticlesList({
    super.key,
    required this.articles,
    required this.hasMore,
    required this.loadingMore,
    required this.loadMoreFailure,
    required this.onLoadMore,
    required this.onRetryMore,
    required this.scrollController,
  });

  final List<Blog> articles;
  final bool hasMore;
  final bool loadingMore;

  /// A failed next page keeps the rows already on screen and offers a retry.
  final Failure? loadMoreFailure;

  /// Asks for the next page, because the list reached its end.
  final VoidCallback onLoadMore;

  /// Asks for the next page again, because the reader tapped the retry.
  ///
  /// The two are different calls on purpose: a failed page waits for the
  /// reader, and only the reader may ask for it again.
  final VoidCallback onRetryMore;

  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // The page is one list; its first screen sets in once, and a refresh or
    // next page holds still.
    return NoWaveEntranceScope(
      child: ListView.builder(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          NoWaveSpacing.page,
          NoWaveSpacing.large,
          NoWaveSpacing.page,
          NoWaveSpacing.section,
        ),
        // Always a footer: the next page, its failure, or - once the list
        // is complete - the end mark, so the last card reads as last.
        itemCount: articles.length + 1,
        itemBuilder: (context, index) {
          if (index == articles.length) {
            final failed = loadMoreFailure;
            if (failed != null) {
              return _contentWidth(
                NoWaveListNote(
                  message: localizedFailure(l10n, failed),
                  actionLabel: l10n.actionRetry,
                  onAction: onRetryMore,
                  live: true,
                ),
              );
            }
            if (loadingMore) {
              return Padding(
                padding: const EdgeInsets.all(NoWaveSpacing.medium),
                child: Center(
                  child: NoWaveLoadingLabel(
                    semanticLabel: l10n.loadingMoreArticles,
                    compact: true,
                  ),
                ),
              );
            }
            if (!hasMore) {
              return _contentWidth(
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: NoWaveSpacing.large,
                  ),
                  child: NoWaveEndMark(label: l10n.feedNoMore),
                ),
              );
            }
            // Ask for the next page once the footer is actually built. A
            // failed page never reaches here - it is rendered above, with
            // the reader's retry - so the list only asks by itself while
            // there is nothing to wait for.
            WidgetsBinding.instance.addPostFrameCallback((_) => onLoadMore());
            return const SizedBox(height: NoWaveSpacing.section);
          }
          final Blog blog = articles[index];
          return _contentWidth(
            NoWaveEntrance(
              index: index,
              child: BlogCard(
                blog: blog,
                index: index + 1,
                labelAuthor: true,
                onTagTap: (tag) => openTagArticles(context, tag),
                onTap: () => context.push(
                  shellBranchLocation(
                    GoRouterState.of(context).uri,
                    RoutePaths.view(blog.id),
                  ),
                  extra: blog,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _contentWidth(Widget child) => NoWaveColumn(child: child);
}

/// The page a taxonomy browser shows when it has nothing to list: an unknown
/// taxonomy, a failure, or a taxonomy with no articles under it.
///
/// The message is the page's own - a category and a tag say different
/// things - so it is passed in rather than derived here.
class TaxonomyStatusPage extends StatelessWidget {
  const TaxonomyStatusPage({super.key, required this.status});

  final Widget status;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.all(NoWaveSpacing.page),
    children: [
      const SizedBox(height: NoWaveSizes.emptyStateOffset),
      Center(child: status),
    ],
  );
}

/// The skeleton a taxonomy browser shows while it is looking the taxonomy
/// up.
class TaxonomyLoadingSkeleton extends StatelessWidget {
  const TaxonomyLoadingSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        NoWaveSpacing.page,
        NoWaveSpacing.large,
        NoWaveSpacing.page,
        NoWaveSpacing.section,
      ),
      children: [
        NoWaveColumn(
          child: BlogFeedSkeleton(
            showFeatured: false,
            semanticLabel: l10n.loadingArticles,
          ),
        ),
      ],
    );
  }
}

/// The sentences a taxonomy browser says.
///
/// A category is "not found" and a tag is "unknown", with the tag's name in
/// the sentence: a tag is addressed by the name an article stored, so the
/// reader may well have mistyped it. The sentences are the browser's own, so
/// they are passed in rather than derived here - the page is written once,
/// and the two browsers still say their own words.
class TaxonomyArticlesWording {
  const TaxonomyArticlesWording({required this.notFound, required this.empty});

  /// The sentence for a taxonomy that does not exist.
  ///
  /// The argument is the address the page was opened with: a tag says its
  /// name, a category says nothing but that the category is gone.
  final String Function(String address) notFound;

  /// The sentence for a taxonomy that exists with nothing filed under it.
  final String Function(String name) empty;
}

/// The title of a taxonomy browser.
///
/// Two policies, one widget. A tag is addressed by the name an article
/// stored, so its title is that name from the first frame and never waits
/// for a lookup. A category is addressed by an opaque slug, so its title is
/// the name the server uses - which is only known after the lookup, and
/// until then the name the caller already had stands in, so a deep link does
/// not leave the reader without a title.
///
/// The policy is passed in rather than written twice, so the difference is
/// visible in one place instead of hiding in two app bars.
class TaxonomyArticlesTitle extends StatelessWidget {
  const TaxonomyArticlesTitle({
    super.key,
    required this.state,
    required this.pending,
    this.resolved,
  });

  /// What the browser is showing; the title reads the resolved name from it.
  final TaxonomyArticlesViewState state;

  /// The title before the taxonomy has resolved.
  final Widget Function(BuildContext context) pending;

  /// The title once the taxonomy has resolved; null means the pending title
  /// is the title, and stays it.
  final Widget Function(BuildContext context, String name)? resolved;

  @override
  Widget build(BuildContext context) {
    final resolved = this.resolved;
    if (resolved == null) return pending(context);
    final name = switch (state) {
      TaxonomyArticlesViewList(:final listing) => listing.name,
      TaxonomyArticlesViewEmpty(:final name) => name,
      _ => null,
    };
    if (name == null) return pending(context);
    return resolved(context, name);
  }
}

/// The body of a taxonomy browser: the list, the empty state, the failure
/// and the skeleton.
///
/// The two browsers show the same thing, so the body is written once: what
/// the browser adds is its sentences ([TaxonomyArticlesWording]) and what it
/// does when the reader asks for something - start again, read the first
/// page again, read the next page.
class TaxonomyArticlesBody extends StatefulWidget {
  const TaxonomyArticlesBody({
    super.key,
    required this.state,
    required this.wording,
    required this.onRetry,
    required this.onRefresh,
    required this.onLoadMore,
    required this.onRetryMore,
  });

  /// What the browser is showing.
  final TaxonomyArticlesViewState state;

  /// The sentences this browser says.
  final TaxonomyArticlesWording wording;

  /// Starts the browse again, from the beginning.
  final VoidCallback onRetry;

  /// Reads the first page again.
  final Future<void> Function() onRefresh;

  /// Reads the next page, because the list reached its end.
  final VoidCallback onLoadMore;

  /// Reads the next page again, because the reader tapped the retry.
  final VoidCallback onRetryMore;

  @override
  State<TaxonomyArticlesBody> createState() => _TaxonomyArticlesBodyState();
}

class _TaxonomyArticlesBodyState extends State<TaxonomyArticlesBody> {
  final ScrollController _scrollController = ScrollController();

  /// Whether a next page has been asked for and has not come back yet.
  bool _moreRequested = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TaxonomyArticlesBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_moreRequested) return;
    final state = widget.state;
    // A page that is still on its way keeps the request outstanding; every
    // other state - the rows that came back, the page that failed, a
    // failure of the whole list - settles it.
    if (state is TaxonomyArticlesViewList && state.listing.loadingMore) return;
    _moreRequested = false;
  }

  /// Starts again, from the beginning.
  void _retry() {
    if (!mounted) return;
    _moreRequested = false;
    widget.onRetry();
  }

  /// Asks for the next page, because the list reached its end.
  ///
  /// The list asks for it by itself once its footer is built, and the reader
  /// asks for it by tapping the retry on a failed page. The two are told
  /// apart here: a failed page waits for the reader, because retrying from a
  /// post-frame callback would hammer a server that is already unhappy - and
  /// the reader who taps the retry means it.
  void _loadMore() {
    if (!mounted) return;
    final state = widget.state;
    if (state is! TaxonomyArticlesViewList) return;
    if (!state.listing.canRequestMore) return;
    // A failed page is asked for by the reader and by nobody else.
    if (state.listing.loadMoreFailure != null) return;
    if (_moreRequested) return;
    _moreRequested = true;
    widget.onLoadMore();
  }

  /// Asks for the failed page again, because the reader said so.
  void _retryMore() {
    if (!mounted) return;
    final state = widget.state;
    if (state is! TaxonomyArticlesViewList) return;
    if (state.listing.loadingMore) return;
    _moreRequested = true;
    widget.onRetryMore();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return switch (state) {
      TaxonomyArticlesViewLoading() => const TaxonomyLoadingSkeleton(),
      TaxonomyArticlesViewNotFound(:final address) => _notFound(address),
      TaxonomyArticlesViewFailure(:final failure) => _failure(failure),
      TaxonomyArticlesViewEmpty(:final name) => _empty(name),
      TaxonomyArticlesViewList(:final listing) => _list(listing),
    };
  }

  /// The taxonomy is not there.
  Widget _notFound(String address) {
    final l10n = context.l10n;
    return TaxonomyStatusPage(
      status: NoWaveStatus(
        message: widget.wording.notFound(address),
        actionLabel: l10n.actionRetry,
        onAction: _retry,
      ),
    );
  }

  /// The request failed.
  Widget _failure(Failure failure) {
    final l10n = context.l10n;
    return TaxonomyStatusPage(
      status: NoWaveStatus(
        message: localizedFailure(l10n, failure),
        actionLabel: l10n.actionRetry,
        onAction: _retry,
      ),
    );
  }

  /// The taxonomy is there, and nothing is filed under it.
  Widget _empty(String name) {
    return TaxonomyStatusPage(
      status: NoWaveStatus(message: widget.wording.empty(name)),
    );
  }

  /// The articles, with the footer that asks for the next page.
  Widget _list(TaxonomyListing listing) {
    return NoWaveRefresh(
      onRefresh: widget.onRefresh,
      child: TaxonomyArticlesList(
        articles: listing.articles,
        hasMore: listing.hasMore,
        loadingMore: listing.loadingMore,
        loadMoreFailure: listing.loadMoreFailure,
        onLoadMore: _loadMore,
        onRetryMore: _retryMore,
        scrollController: _scrollController,
      ),
    );
  }
}
