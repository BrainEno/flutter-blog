import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_section_heading.dart';
import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_list_note.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:belog/features/blog/presentation/sources/article_source_labels.dart';
import 'package:belog/features/blog/presentation/sources/local_library_tile.dart';
import 'package:belog/router/route_paths.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// The device's own articles: write, search, import, export, back up, restore,
/// publish, and delete — every operation local or explicitly addressed to a
/// connected source, none requiring a no-wave account.
class LocalLibraryPage extends StatefulWidget {
  const LocalLibraryPage({super.key});

  @override
  State<LocalLibraryPage> createState() => _LocalLibraryPageState();
}

class _LocalLibraryPageState extends State<LocalLibraryPage> {
  final TextEditingController _search = TextEditingController();
  late final LocalLibraryCubit _cubit = context.read<LocalLibraryCubit>();

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<LocalLibraryCubit, LocalLibraryState>(
      listenWhen: (previous, current) =>
          previous.failure != current.failure ||
          previous.lastImported != current.lastImported ||
          previous.lastPublish != current.lastPublish ||
          previous.restoredCount != current.restoredCount ||
          previous.backedUpCount != current.backedUpCount,
      listener: _listen,
      builder: (context, state) => Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.localLibraryTitle),
          actions: [
            IconButton(
              tooltip: context.l10n.localImport,
              onPressed: state.isBusy ? null : _import,
              icon: const Icon(Icons.file_open_outlined),
            ),
            PopupMenuButton<_LibraryMenuAction>(
              tooltip: context.l10n.localEditorMore,
              enabled: !state.isBusy,
              onSelected: (action) => _onMenu(context, state, action),
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: _LibraryMenuAction.backup,
                  child: Text(context.l10n.localBackupJson),
                ),
                PopupMenuItem(
                  value: _LibraryMenuAction.restore,
                  child: Text(context.l10n.localRestoreJson),
                ),
              ],
            ),
            const SizedBox(width: NoWaveSpacing.small),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => context.push(RoutePaths.newLocalArticle),
          icon: const Icon(Icons.add),
          label: Text(context.l10n.localLibraryNew),
        ),
        body: NoWaveRefresh(
          onRefresh: _cubit.load,
          child: _body(context, state),
        ),
      ),
    );
  }

  void _listen(BuildContext context, LocalLibraryState state) {
    final failure = state.failure;
    if (failure != null) {
      showSnackBar(context, failure.message);
      return;
    }
    final imported = state.lastImported;
    if (imported != null) {
      showSnackBar(context, context.l10n.localImportDone(imported));
      _cubit.clearAnnouncement();
      return;
    }
    final published = state.lastPublish;
    if (published != null) {
      final target = published.target.label(context);
      showSnackBar(
        context,
        published.updatedExisting
            ? context.l10n.publishAlreadyPublished(target)
            : context.l10n.publishSucceeded(target),
      );
      _cubit.clearAnnouncement();
      return;
    }
    final restored = state.restoredCount;
    if (restored != null) {
      showSnackBar(
        context,
        restored == 0
            ? context.l10n.localRestoreNothing
            : context.l10n.localRestoreDone('$restored'),
      );
      _cubit.clearAnnouncement();
      return;
    }
    final backedUp = state.backedUpCount;
    if (backedUp != null) {
      showSnackBar(context, context.l10n.localBackupDone('$backedUp'));
      _cubit.clearAnnouncement();
    }
  }

  Widget _body(BuildContext context, LocalLibraryState state) {
    final l10n = context.l10n;
    if (state.isLoading && state.articles.isEmpty) {
      return _centered(
        NoWaveLoadingLabel(semanticLabel: l10n.localLibraryTitle),
      );
    }
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: NoWaveColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                NoWaveSpacing.page,
                NoWaveSpacing.large,
                NoWaveSpacing.page,
                NoWaveSpacing.medium,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NoWaveSectionHeading(title: l10n.localLibraryTitle),
                  const SizedBox(height: NoWaveSpacing.small),
                  Text(
                    l10n.localLibrarySubtitle(
                      '${state.articles.length}',
                      l10n.sourceLocalOnlyHint,
                    ),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: NoWaveSpacing.medium),
                  TextField(
                    controller: _search,
                    decoration: InputDecoration(
                      hintText: l10n.localLibrarySearch,
                      prefixIcon: const Icon(Icons.search),
                    ),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (value) => unawaited(_cubit.setQuery(value)),
                  ),
                  const SizedBox(height: NoWaveSpacing.small),
                  Wrap(
                    spacing: NoWaveSpacing.small,
                    runSpacing: NoWaveSpacing.small,
                    children: [
                      FilterChip(
                        label: Text(l10n.localLibraryDraftsOnly),
                        selected: state.draftsOnly,
                        onSelected: (value) =>
                            unawaited(_cubit.setDraftsOnly(value)),
                      ),
                      if (state.folders.isNotEmpty)
                        for (final folder in state.folders)
                          FilterChip(
                            label: Text(folder),
                            selected: state.folder == folder,
                            onSelected: (selected) => unawaited(
                              _cubit.setFolder(selected ? folder : null),
                            ),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        if (state.articles.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _centered(
              state.hasFilters
                  ? NoWaveStatus(
                      message: l10n.localLibraryNoResults,
                      actionLabel: l10n.actionClear,
                      onAction: () => unawaited(_clearFilters()),
                    )
                  : NoWaveStatus(
                      message: l10n.localLibraryEmpty,
                      detail: l10n.localLibraryEmptyDetail,
                      actionLabel: l10n.localLibraryNew,
                      onAction: () => context.push(RoutePaths.newLocalArticle),
                    ),
            ),
          )
        else
          SliverList.builder(
            itemCount: state.articles.length,
            itemBuilder: (context, index) {
              final article = state.articles[index];
              return NoWaveColumn(
                child: LocalLibraryTile(
                  article: article,
                  isPublishing: state.publishingKey == article.ref.key,
                  publishTargets: state.publishTargets,
                  onOpen: () =>
                      context.push(RoutePaths.localEditor(article.ref.id)),
                  onDelete: () => _confirmDelete(article),
                  exportFormats: _exportFormats,
                  onExport: (format) =>
                      unawaited(_cubit.exportArticle(article, format)),
                  onPublish: (target, copyOnly) =>
                      unawaited(_publish(article, target, copyOnly)),
                ),
              );
            },
          ),
        if (!state.isComplete)
          SliverToBoxAdapter(
            child: NoWaveColumn(
              child: NoWaveListNote(
                message: l10n.localLibrarySubtitle(
                  '${state.articles.length}',
                  l10n.sourceLocalOnlyHint,
                ),
              ),
            ),
          ),
        const SliverToBoxAdapter(
          child: SizedBox(height: NoWaveSpacing.section),
        ),
      ],
    );
  }

  Widget _centered(Widget child) => Padding(
    padding: const EdgeInsets.all(NoWaveSpacing.page),
    child: Center(child: child),
  );

  Future<void> _clearFilters() async {
    _search.clear();
    await _cubit.setQuery('');
    await _cubit.setFolder(null);
    await _cubit.setDraftsOnly(false);
  }

  Future<void> _confirmDelete(Article article) async {
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: context.l10n.localLibraryDeleteTitle,
      message: context.l10n.localLibraryDeleteBody(article.title),
      cancelLabel: context.l10n.actionCancel,
      confirmLabel: context.l10n.actionDelete,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    final deleted = await _cubit.delete(article);
    if (!mounted) return;
    if (deleted) {
      showSnackBar(context, context.l10n.localLibraryDeleted);
    }
  }

  Future<void> _publish(
    Article article,
    ArticleSourceId target,
    bool copyOnly,
  ) async {
    final result = await _cubit.publish(article, target, copyOnly: copyOnly);
    if (!mounted || result != null) return;
    final failure = _cubit.state.failure;
    if (failure == null) return;
    if (failure.code == 'publish.conflict') {
      final targetName = target.label(context);
      final overwrite = await showNoWaveConfirmDialog(
        context,
        title: context.l10n.publishConflictTitle,
        message: context.l10n.publishConflictBody(article.title, targetName),
        cancelLabel: context.l10n.publishConflictCancel,
        confirmLabel: context.l10n.publishConflictOverwrite,
      );
      if (!mounted || !overwrite) return;
      await _cubit.publish(article, target, confirmedOverwrite: true);
      return;
    }
    showSnackBar(context, context.l10n.publishFailedKept);
  }

  Future<void> _import() async {
    const typeGroup = XTypeGroup(
      label: 'articles',
      extensions: ['md', 'markdown', 'txt', 'docx', 'json'],
    );
    final file = await openFile(acceptedTypeGroups: const [typeGroup]);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    await _cubit.importFile(fileName: file.name, bytes: bytes);
  }

  Future<void> _onMenu(
    BuildContext context,
    LocalLibraryState state,
    _LibraryMenuAction action,
  ) async {
    switch (action) {
      case _LibraryMenuAction.backup:
        await _cubit.exportBackup();
      case _LibraryMenuAction.restore:
        await _restore();
    }
  }

  Future<void> _restore() async {
    const typeGroup = XTypeGroup(label: 'backup', extensions: ['json']);
    final file = await openFile(acceptedTypeGroups: const [typeGroup]);
    if (file == null || !mounted) return;
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: context.l10n.localRestoreTitle,
      message: context.l10n.localRestoreBody,
      cancelLabel: context.l10n.actionCancel,
      confirmLabel: context.l10n.actionRestore,
    );
    if (!mounted || !confirmed) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    await _cubit.restoreBackup(bytes);
  }
}

enum _LibraryMenuAction { backup, restore }

/// The export formats offered from a row's menu. DOCX and Markdown are the two
/// that carry structure; plain text is offered because it is what a person
/// pastes into a place that has no formatting.
const List<ArticleFileFormat> _exportFormats = [
  ArticleFileFormat.markdown,
  ArticleFileFormat.text,
  ArticleFileFormat.docx,
];
