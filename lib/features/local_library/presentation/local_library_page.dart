import 'dart:async';

import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_library_cubit.dart';
import 'package:belog/features/local_library/presentation/local_library_export_sheet.dart';
import 'package:belog/features/local_library/presentation/local_library_source_line.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// The Local article list: works signed out, offline, and on a Local-only
/// launch. It reads the device library only.
class LocalLibraryPage extends StatelessWidget {
  const LocalLibraryPage({
    super.key,
    required this.repository,
    required this.exporter,
    this.sourceStatus = ContentSourceStatus.deviceOnly,
  });

  /// Supplied by the router: the page itself never looks anything up.
  final LocalArticleRepository repository;

  /// Writing the library out and opening the share sheet. A port, supplied the
  /// same way as [repository], so a test can record the export instead of
  /// touching the file system - and so the Local-only container can offer it
  /// with no client registered at all.
  final LocalArticleExporter exporter;

  /// Which content sources this build has, for the one row that says so.
  ///
  /// Defaulted to [ContentSourceStatus.deviceOnly] because the Local-only
  /// router can only be built for a launch without an API origin - for that
  /// router the default is not a fallback, it is the whole truth. A build that
  /// does have a remote source gets the real status from `createAppRouter`.
  final ContentSourceStatus sourceStatus;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => LocalLibraryCubit(repository)..load(),
      child: _LocalLibraryView(
        exporter: exporter,
        sourceStatus: sourceStatus,
      ),
    );
  }
}

class _LocalLibraryView extends StatefulWidget {
  const _LocalLibraryView({required this.exporter, required this.sourceStatus});

  final LocalArticleExporter exporter;
  final ContentSourceStatus sourceStatus;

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

  /// True while a file is being written and the share sheet is open. The
  /// action disables itself rather than queueing a second export: two files
  /// with the same second in their names would overwrite each other.
  bool _exporting = false;

  /// What the last export could not carry. Shown as a notice under the bar
  /// rather than in a snackbar, because it describes a file the author may
  /// still be sending while they read it.
  List<String> _exportNotes = const [];

  /// Asks for a format, writes it, and hands the file to the share sheet.
  Future<void> _export() async {
    if (_exporting) return;
    final l10n = context.l10n;
    final state = context.read<LocalLibraryCubit>().state;
    if (state.status == LocalLibraryStatus.failed) {
      // A failed read is not an empty library: the rows may all still be on
      // disk. Saying "nothing to export yet" would be a second lie on top of
      // the first one, so the existing load-failure wording is reused.
      showSnackBar(context, l10n.localLibraryLoadFailed);
      return;
    }
    final articles = state.articles;
    if (articles.isEmpty) {
      // Not a failure, and not silence either: an export that writes nothing
      // and says nothing reads as a broken button.
      showSnackBar(context, l10n.localExportEmpty);
      return;
    }
    final format = await showLocalLibraryExportSheet(context);
    if (format == null || !mounted) return;
    setState(() {
      _exporting = true;
      _exportNotes = const [];
    });
    try {
      final file = await widget.exporter.exportLibrary(
        articles: articles,
        format: format,
        shareTitle: l10n.localExportShareTitle,
      );
      if (!mounted) return;
      setState(() {
        _exportNotes = [
          for (final note in file.notes)
            localLibraryExportNote(l10n, note.code),
        ].whereType<String>().toList();
      });
      showSnackBar(context, l10n.localExportDone);
    } catch (error, stackTrace) {
      // Logged with the reason, shown without it: a file-system message names
      // paths, and this screen is read on a phone.
      AppLogger.error(
        'the Local library export failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) showSnackBar(context, l10n.localExportFailed);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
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
      appBar: AppBar(
        title: Text(l10n.localLibraryTitle),
        actions: [
          IconButton(
            key: const ValueKey('local-library-export'),
            tooltip: l10n.localLibraryExportAction,
            icon: const Icon(Icons.ios_share),
            onPressed: _exporting ? null : () => unawaited(_export()),
          ),
        ],
      ),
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
              const SizedBox(height: NoWaveSpacing.small),
              LocalLibrarySourceLine(status: widget.sourceStatus),
              const SizedBox(height: NoWaveSpacing.medium),
              if (_exportNotes.isNotEmpty) ...[
                NoWaveNotice(
                  key: const ValueKey('local-export-notes'),
                  tone: NoWaveNoticeTone.warning,
                  isLive: true,
                  message: [
                    l10n.localExportLossHeader,
                    for (final line in _exportNotes) line,
                  ].join('\n'),
                ),
                const SizedBox(height: NoWaveSpacing.medium),
              ],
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
              ],
              if (state.status != LocalLibraryStatus.failed &&
                  state.articles.isEmpty)
                Text(l10n.localLibraryEmpty),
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
