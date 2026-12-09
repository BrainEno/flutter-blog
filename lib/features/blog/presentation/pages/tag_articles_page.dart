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
/// The page is the shared taxonomy browser - see [TaxonomyArticlesBody]. What
/// stays here is the wording: a tag that the server does not know is
/// "unknown", with the name in the sentence, because a tag is addressed by
/// the name an article stored and the reader may well have mistyped it.
class TagArticlesPage extends StatefulWidget {
  const TagArticlesPage({super.key, required this.tag});

  /// The tag as the article stored it.
  final String tag;

  @override
  State<TagArticlesPage> createState() => _TagArticlesPageState();
}

class _TagArticlesPageState extends State<TagArticlesPage> {
  @override
  void initState() {
    super.initState();
    _request();
  }

  void _request() {
    context.read<TagArticlesBloc>().add(TagArticlesRequested(tag: widget.tag));
  }

  Future<void> _refresh() async {
    final bloc = context.read<TagArticlesBloc>();
    // The gesture ends when the page has an answer, not when it starts
    // looking again.
    final settled = bloc.stream.firstWhere(
      (state) => state.view.isSettled,
    );
    bloc.add(TagArticlesRefreshed());
    await settled;
  }

  void _loadMore() {
    context.read<TagArticlesBloc>().add(TagArticlesMoreRequested());
  }

  /// The reader asked for the page that failed again.
  ///
  /// A failed page is not asked for by the list itself - that would hammer
  /// a server that has already failed once - so the retry is its own ask.
  void _retryMore() {
    context.read<TagArticlesBloc>().add(TagArticlesMoreRetried());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final displayName = localizedTag(l10n, widget.tag);
    return BlocBuilder<TagArticlesBloc, TagArticlesState>(
      builder: (context, state) {
        final view = state.view;
        return Scaffold(
          appBar: AppBar(
            // A tag is addressed by its name, so the title never waits for
            // the lookup.
            title: TaxonomyArticlesTitle(
              state: view,
              pending: (context) => Text('#$displayName'),
            ),
          ),
          body: TaxonomyArticlesBody(
            state: view,
            wording: TaxonomyArticlesWording(
              notFound: (address) => l10n.tagUnknown(
                localizedTag(l10n, address.isEmpty ? widget.tag : address),
              ),
              empty: (name) => l10n.tagArticlesEmpty(localizedTag(l10n, name)),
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
