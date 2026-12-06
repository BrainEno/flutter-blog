import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/features/blog/presentation/bloc/category_articles/category_articles_bloc.dart';
import 'package:belog/features/blog/presentation/pages/taxonomy_articles_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Everything filed under one category.
///
/// The category arrives as a slug; the bloc resolves the name the server uses
/// in the current content language. A slug the server does not know is an
/// explicit state, never an unfiltered list.
///
/// The list, the footer and the skeleton are shared with the tag page - see
/// [TaxonomyArticlesList]. What stays here is the wording and the title: a
/// category is "not found" rather than "unknown", and its title can show a
/// name the caller already had, so a deep link does not have to wait for the
/// lookup before the reader sees where they are.
class CategoryArticlesPage extends StatefulWidget {
  const CategoryArticlesPage({super.key, required this.slug, this.knownName});

  final String slug;

  /// The name the caller already had, so the title does not have to wait for
  /// the lookup. Null for a deep link.
  final String? knownName;

  @override
  State<CategoryArticlesPage> createState() => _CategoryArticlesPageState();
}

class _CategoryArticlesPageState extends State<CategoryArticlesPage> {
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
    context.read<CategoryArticlesBloc>().add(
      CategoryArticlesRequested(slug: widget.slug),
    );
  }

  Future<void> _refresh() async {
    final bloc = context.read<CategoryArticlesBloc>();
    final settled = bloc.stream.firstWhere(
      (state) =>
          state is CategoryArticlesSuccess ||
          state is CategoryArticlesFailure ||
          state is CategoryArticlesNotFound,
    );
    bloc.add(CategoryArticlesRefreshed());
    await settled;
  }

  void _loadMore() {
    final state = context.read<CategoryArticlesBloc>().state;
    // A failed page waits for the reader to ask again: retrying from a
    // post-frame callback would hammer a server that is already unhappy.
    if (state is! CategoryArticlesSuccess) return;
    if (!state.hasMore || state.loadingMore || state.loadMoreFailure != null) {
      return;
    }
    if (_moreRequested) return;
    _moreRequested = true;
    context.read<CategoryArticlesBloc>().add(CategoryArticlesMoreRequested());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: BlocBuilder<CategoryArticlesBloc, CategoryArticlesState>(
          buildWhen: (previous, current) =>
              current is CategoryArticlesSuccess ||
              previous is CategoryArticlesSuccess,
          builder: (context, state) {
            final known = widget.knownName?.trim() ?? '';
            if (state is CategoryArticlesSuccess) {
              return Text(state.category.name);
            }
            if (known.isNotEmpty) return Text(known);
            return Text(l10n.categoryArticlesTitle);
          },
        ),
      ),
      body: BlocListener<CategoryArticlesBloc, CategoryArticlesState>(
        // Any settled page may be followed by another one; only a failure
        // needs the reader's consent first (see [_loadMore]).
        listenWhen: (previous, current) =>
            current is CategoryArticlesSuccess && !current.loadingMore,
        listener: (context, state) => _moreRequested = false,
        child: BlocBuilder<CategoryArticlesBloc, CategoryArticlesState>(
          builder: (context, state) {
            if (state is CategoryArticlesLoading ||
                state is CategoryArticlesInitial) {
              return const TaxonomyLoadingSkeleton();
            }
            if (state is CategoryArticlesNotFound) {
              return TaxonomyStatusPage(
                status: NoWaveStatus(
                  message: l10n.categoryNotFound,
                  actionLabel: l10n.actionRetry,
                  onAction: _request,
                ),
              );
            }
            if (state is CategoryArticlesFailure) {
              return TaxonomyStatusPage(
                status: NoWaveStatus(
                  message: localizedFailure(l10n, state.failure),
                  actionLabel: l10n.actionRetry,
                  onAction: _request,
                ),
              );
            }
            if (state is CategoryArticlesSuccess) {
              if (state.isEmpty) {
                return TaxonomyStatusPage(
                  status: NoWaveStatus(
                    message: l10n.categoryArticlesEmpty(state.category.name),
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
