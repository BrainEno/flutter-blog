import 'dart:async';

import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/mappers/local_article_mapper.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:belog/features/blog/presentation/widgets/blog_grid_item.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// The library of articles this device wrote itself.
///
/// It opens with no session, no configured backend and no network: every value
/// on screen comes from `LocalArticleRepository`, which reads SQLite and nothing
/// else. That is what makes the local source a source rather than a cache, and
/// why this route stays out of `RoutePaths.protectedPrefixes`.
///
/// A row opens the editor; holding a row asks to delete it. Delete is confirmed
/// because a local article exists only here - there is no server-side recycle
/// bin to recover it from.
class LocalLibraryPage extends StatefulWidget {
  const LocalLibraryPage({super.key, this.onCreate, this.onOpen});

  /// Overrides navigation, for a host that owns its own navigator (and for
  /// tests). Both default to the app router.
  final VoidCallback? onCreate;

  final void Function(LocalArticleId id)? onOpen;

  @override
  State<LocalLibraryPage> createState() => _LocalLibraryPageState();
}

class _LocalLibraryPageState extends State<LocalLibraryPage> {
  final TextEditingController _searchController = TextEditingController();

  LocalLibraryCubit get _cubit => context.read<LocalLibraryCubit>();

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onQueryChanged);
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_onQueryChanged)
      ..dispose();
    super.dispose();
  }

  void _onQueryChanged() => _cubit.setQuery(_searchController.text);

  void _clearQuery() {
    _searchController.clear();
    unawaited(_cubit.clearQuery());
  }

  Future<void> _confirmDelete(LocalArticleId id) async {
    final l10n = context.l10n;
    final cubit = _cubit;
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: l10n.localLibraryDeleteTitle,
      message: l10n.localLibraryDeleteBody,
      cancelLabel: l10n.actionCancel,
      confirmLabel: l10n.actionDelete,
    );
    if (!confirmed) return;
    if (!mounted) return;
    final removed = await cubit.remove(id);
    if (!mounted) return;
    if (removed) return;
    // The row is still there and the list said why: say it on screen too, so a
    // failed delete is not discovered later by opening the article again.
    showSnackBar(context, l10n.localLibraryDeleteFailed);
  }

  void _create() {
    final onCreate = widget.onCreate;
    if (onCreate != null) {
      onCreate();
      return;
    }
    context.push(RoutePaths.localArticle);
  }

  void _open(LocalArticleId id) {
    final onOpen = widget.onOpen;
    if (onOpen != null) {
      onOpen(id);
      return;
    }
    unawaited(
      context.push<bool>(RoutePaths.localArticleEdit(id.value)).then((changed) {
        if (changed == true && mounted) unawaited(_cubit.load());
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.localLibraryTitle),
        actions: [
          IconButton(
            onPressed: _create,
            icon: const Icon(Icons.edit_outlined),
            tooltip: l10n.localLibraryNewArticle,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: Text(l10n.localLibraryNewArticle),
      ),
      body: SafeArea(
        child: NoWaveColumn(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _searchField(l10n),
              Expanded(
                child: BlocBuilder<LocalLibraryCubit, LocalLibraryState>(
                  builder: (context, state) => _body(state),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(LocalLibraryState state) {
    final l10n = context.l10n;
    if (state.status == LocalLibraryStatus.loading) {
      return const Center(child: NoWaveLoadingLabel());
    }
    if (state.status == LocalLibraryStatus.failed) {
      return NoWaveNotice(
        message: l10n.localLibraryLoadFailed,
        actionLabel: l10n.actionRetry,
        onAction: () => unawaited(_cubit.load()),
      );
    }
    if (state.isEmpty) {
      return Center(
        child: NoWaveNotice(
          message: state.query.isEmpty
              ? l10n.localLibraryEmpty
              : l10n.localLibraryEmptySearch,
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: NoWaveSpacing.section),
      itemCount: state.articles.length,
      itemBuilder: (context, index) {
        final article = state.articles[index];
        return BlogGridItem(
          blog: localArticleToBlog(article),
          onTap: () => _open(article.id),
          onLongPress: () => unawaited(_confirmDelete(article.id)),
        );
      },
    );
  }

  Widget _searchField(AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.only(
        top: NoWaveSpacing.small,
        bottom: NoWaveSpacing.xs,
      ),
      child: TextField(
        key: const Key('local-library-search'),
        controller: _searchController,
        decoration: InputDecoration(
          labelText: l10n.localLibrarySearchLabel,
          hintText: l10n.localLibrarySearchHint,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _searchController,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    onPressed: _clearQuery,
                    icon: const Icon(Icons.close),
                    tooltip: l10n.clearSearch,
                  ),
          ),
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}
