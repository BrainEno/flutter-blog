import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_end_mark.dart';
import 'package:belog/core/design/components/no_wave_entrance.dart';
import 'package:belog/core/design/components/no_wave_list_note.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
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
    required this.scrollController,
  });

  final List<Blog> articles;
  final bool hasMore;
  final bool loadingMore;

  /// A failed next page keeps the rows already on screen and offers a retry.
  final Failure? loadMoreFailure;

  final VoidCallback onLoadMore;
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
                  onAction: onLoadMore,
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
            // Ask for the next page once the footer is actually built.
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
