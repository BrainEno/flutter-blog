import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/l10n/tag_l10n.dart';
import 'package:belog/features/blog/presentation/bloc/tag_articles/tag_articles_bloc.dart';
import 'package:belog/features/blog/presentation/pages/taxonomy_articles_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Everything filed under one tag (#106).
///
/// The tag arrives as the name the article stored; the bloc resolves it to
/// the server taxonomy. A name the server does not know is an explicit state,
/// never an unfiltered list.
///
/// The list, the footer and the skeleton are shared with the category page -
/// see [TaxonomyArticlesList]. What stays here is the wording: a tag that
/// the server does not know is "unknown", with the name in the sentence,
/// because a tag is addressed by the name an article stored and the reader
/// may well have mistyped it.
class TagArticlesPage extends StatefulWidget {
  const TagArticlesPage({super.key, required this.tag});

  final String tag;

  @override
  State<TagArticlesPage> createState() => _TagArticlesPageState();
}

class _TagArticlesPageState extends State<TagArticlesPage> {
  final ScrollController _scrollController = ScrollController();
  bool _moreRequested = false;

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _request() {
    _moreRequested = false;
    context.read<TagArticlesBloc>().add(TagArticlesRequested(tag: widget.tag));
  }

  Future<void> _refresh() async {
    final bloc = context.read<TagArticlesBloc>();
    final settled = bloc.stream.firstWhere(
      (state) =>
          state is TagArticlesSuccess ||
          state is TagArticlesFailure ||
          state is TagArticlesUnknown,
    );
    bloc.add(TagArticlesRefreshed());
    await settled;
  }

  void _loadMore() {
    final state = context.read<TagArticlesBloc>().state;
    // A failed page waits for the reader to ask again: retrying from a
    // post-frame callback would hammer a server that is already unhappy.
    if (state is! TagArticlesSuccess) return;
    if (!state.hasMore || state.loadingMore || state.loadMoreFailure != null) {
      return;
    }
    if (_moreRequested) return;
    _moreRequested = true;
    context.read<TagArticlesBloc>().add(TagArticlesMoreRequested());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final displayName = localizedTag(l10n, widget.tag);
    return Scaffold(
      appBar: AppBar(title: Text('#$displayName')),
      body: BlocListener<TagArticlesBloc, TagArticlesState>(
        // Any settled page may be followed by another one; only a failure
        // needs the reader's consent first (see [_loadMore]).
        listenWhen: (previous, current) =>
            current is TagArticlesSuccess && !current.loadingMore,
        listener: (context, state) => _moreRequested = false,
        child: BlocBuilder<TagArticlesBloc, TagArticlesState>(
          builder: (context, state) {
            if (state is TagArticlesLoading || state is TagArticlesInitial) {
              return const TaxonomyLoadingSkeleton();
            }
            if (state is TagArticlesUnknown) {
              return TaxonomyStatusPage(
                status: NoWaveStatus(
                  message: l10n.tagUnknown(
                    localizedTag(
                      l10n,
                      state.tag.isEmpty ? widget.tag : state.tag,
                    ),
                  ),
                  actionLabel: l10n.actionRetry,
                  onAction: _request,
                ),
              );
            }
            if (state is TagArticlesFailure) {
              return TaxonomyStatusPage(
                status: NoWaveStatus(
                  message: localizedFailure(l10n, state.failure),
                  actionLabel: l10n.actionRetry,
                  onAction: _request,
                ),
              );
            }
            if (state is TagArticlesSuccess) {
              if (state.isEmpty) {
                return TaxonomyStatusPage(
                  status: NoWaveStatus(
                    message: l10n.tagArticlesEmpty(
                      localizedTag(l10n, state.tag.name),
                    ),
                  ),
                );
              }
              return NoWaveRefresh(
                onRefresh: _refresh,
                child: TaxonomyArticlesList(
                  articles: state.articles,
                  hasMore: state.hasMore,
                  loadingMore: state.loadingMore,
                  loadMoreFailure: state.loadMoreFailure,
                  onLoadMore: _loadMore,
                  scrollController: _scrollController,
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }
}
