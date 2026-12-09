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
/// The page is the shared taxonomy browser - see [TaxonomyArticlesBody]. What
/// stays here is the wording and the title: a category is "not found" rather
/// than "unknown", and its title can show a name the caller already had, so
/// a deep link does not have to wait for the lookup before the reader sees
/// where they are.
class CategoryArticlesPage extends StatefulWidget {
  const CategoryArticlesPage({super.key, required this.slug, this.knownName});

  /// The category's slug, the only address the route accepts.
  final String slug;

  /// The name the caller already had, so the title does not have to wait for
  /// the lookup. Null for a deep link.
  final String? knownName;

  @override
  State<CategoryArticlesPage> createState() => _CategoryArticlesPageState();
}

class _CategoryArticlesPageState extends State<CategoryArticlesPage> {
  @override
  void initState() {
    super.initState();
    _request();
  }

  void _request() {
    context.read<CategoryArticlesBloc>().add(
      CategoryArticlesRequested(slug: widget.slug),
    );
  }

  Future<void> _refresh() async {
    final bloc = context.read<CategoryArticlesBloc>();
    // The gesture ends when the page has an answer, not when it starts
    // looking again.
    final settled = bloc.stream.firstWhere(
      (state) => state.view.isSettled,
    );
    bloc.add(CategoryArticlesRefreshed());
    await settled;
  }

  void _loadMore() {
    context.read<CategoryArticlesBloc>().add(CategoryArticlesMoreRequested());
  }

  /// The reader asked for the page that failed again.
  ///
  /// A failed page is not asked for by the list itself - that would hammer
  /// a server that has already failed once - so the retry is its own ask.
  void _retryMore() {
    context.read<CategoryArticlesBloc>().add(CategoryArticlesMoreRetried());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final known = widget.knownName?.trim() ?? '';
    return BlocBuilder<CategoryArticlesBloc, CategoryArticlesState>(
      builder: (context, state) {
        final view = state.view;
        return Scaffold(
          appBar: AppBar(
            // A category is addressed by an opaque slug, so its title is the
            // name the server uses - and the name the caller already had
            // stands in until that name is known.
            title: TaxonomyArticlesTitle(
              state: view,
              pending: (context) => Text(
                known.isNotEmpty ? known : l10n.categoryArticlesTitle,
              ),
              resolved: (context, name) => Text(name),
            ),
          ),
          body: TaxonomyArticlesBody(
            state: view,
            wording: TaxonomyArticlesWording(
              notFound: (_) => l10n.categoryNotFound,
              empty: (name) => l10n.categoryArticlesEmpty(name),
            ),
            onRetry: _request,
            onRefresh: _refresh,
            onLoadMore: _loadMore,
            onRetryMore: _retryMore,
          ),
        );
      },
    );
  }
}
