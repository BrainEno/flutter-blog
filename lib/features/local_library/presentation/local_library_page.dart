import 'dart:async';

import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_library_cubit.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// The Local article list: works signed out, offline, and on a Local-only
/// launch. It reads the device library only.
class LocalLibraryPage extends StatelessWidget {
  const LocalLibraryPage({super.key, required this.repository});

  /// Supplied by the router: the page itself never looks anything up.
  final LocalArticleRepository repository;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => LocalLibraryCubit(repository)..load(),
      child: const _LocalLibraryView(),
    );
  }
}

class _LocalLibraryView extends StatefulWidget {
  const _LocalLibraryView();

  @override
  State<_LocalLibraryView> createState() => _LocalLibraryViewState();
}

class _LocalLibraryViewState extends State<_LocalLibraryView> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload(String query) =>
      unawaited(context.read<LocalLibraryCubit>().load(query: query));

  /// Opens the editor and refreshes the list when the author comes back, so
  /// a new or edited article shows up without leaving the screen.
  Future<void> _openEditor(String path) async {
    await context.push<void>(path);
    if (!mounted) return;
    _reload(_search.text);
  }

  Future<void> _confirmDelete(LocalArticle article) async {
    final l10n = context.l10n;
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: l10n.localLibraryDeleteTitle,
      message: l10n.localLibraryDeleteMessage,
      cancelLabel: l10n.actionCancel,
      confirmLabel: l10n.actionDelete,
    );
    if (!confirmed || !mounted) return;
    await context.read<LocalLibraryCubit>().delete(article.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.localLibraryTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => unawaited(_openEditor(RoutePaths.localNew)),
        icon: const Icon(Icons.add),
        label: Text(l10n.localLibraryNew),
      ),
      body: BlocBuilder<LocalLibraryCubit, LocalLibraryState>(
        builder: (context, state) {
          return ListView(
            padding: const EdgeInsets.all(NoWaveSpacing.large),
            children: [
              Text(l10n.localLibraryAccountNote),
              const SizedBox(height: NoWaveSpacing.medium),
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  hintText: l10n.localLibrarySearchHint,
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: _reload,
              ),
              const SizedBox(height: NoWaveSpacing.medium),
              // A failed action is not an empty library: the rows below are what
              // is actually on disk, and hiding them made a refused delete look
              // like every article had been removed.
              if (state.status == LocalLibraryStatus.failed) ...[
                Text(l10n.localLibraryLoadFailed),
                const SizedBox(height: NoWaveSpacing.small),
                NoWaveButton(
                  label: l10n.actionRetry,
                  onPressed: () => _reload(state.query),
                ),
                if (state.articles.isNotEmpty)
                  const SizedBox(height: NoWaveSpacing.medium),
              ] else if (state.articles.isEmpty)
                Text(l10n.localLibraryEmpty)
              if (state.status != LocalLibraryStatus.failed ||
                  state.articles.isNotEmpty)
                for (final article in state.articles)
                  _ArticleTile(
                    article: article,
                    subtitle: formatDate(locale, article.updatedAt),
                    onOpen: () => unawaited(
                      _openEditor(RoutePaths.localArticle(article.id)),
                    ),
                    onDelete: () => _confirmDelete(article),
                  ),
            ],
          );
        },
      ),
    );
  }
}

class _ArticleTile extends StatelessWidget {
  const _ArticleTile({
    required this.article,
    required this.subtitle,
    required this.onOpen,
    required this.onDelete,
  });

  final LocalArticle article;
  final String subtitle;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = article.title.trim().isEmpty
        ? l10n.localEditorUntitled
        : article.title;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      onTap: onOpen,
      trailing: IconButton(
        tooltip: l10n.actionDelete,
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
    );
  }
}
