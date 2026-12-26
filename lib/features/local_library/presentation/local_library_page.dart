import 'dart:async';

import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/domain/local_backup_plan_applier.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:belog/features/local_library/presentation/anthology_export_sheet.dart';
import 'package:belog/features/local_library/presentation/backup_import_preview_sheet.dart';
import 'package:belog/features/local_library/presentation/conflict_resolution_sheet.dart';
import 'package:belog/features/local_library/presentation/duplicate_review_sheet.dart';
import 'package:belog/features/local_library/presentation/local_intelligence_l10n.dart';
import 'package:belog/features/local_library/presentation/local_library_cubit.dart';
import 'package:belog/features/local_library/presentation/local_library_export_sheet.dart';
import 'package:belog/features/local_library/presentation/local_library_filter_bar.dart';
import 'package:belog/features/local_library/presentation/local_library_import_sheet.dart';
import 'package:belog/features/local_library/presentation/local_library_markdown_import_sheet.dart';
import 'package:belog/features/local_library/presentation/local_library_source_line.dart';
import 'package:belog/l10n/app_localizations.dart';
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
    required this.importer,
    required this.markdownImporter,
    this.sourceStatus = ContentSourceStatus.deviceOnly,
    this.onOpenNotionSource,
  });

  /// Supplied by the router: the page itself never looks anything up.
  final LocalArticleRepository repository;

  /// Writing the library out and opening the share sheet. A port, supplied the
  /// same way as [repository], so a test can record the export instead of
  /// touching the file system - and so the Local-only container can offer it
  /// with no client registered at all.
  final LocalArticleExporter exporter;

  /// Asking the author for a file and reading it back. The mirror of
  /// [exporter], for the same three reasons: no file system in a test, no
  /// client or session in the Local-only container, and a cancellation that is
  /// an answer rather than an error.
  final LocalArticleImporter importer;

  /// Asking the author for Markdown files and reading them back.
  ///
  /// A second port rather than a method on [importer]: reading one backup and
  /// reading a batch of loose files answer different questions, and the page has to
  /// be able to say which one the author asked for. Required for the same reason
  /// [importer] is - a test drives a whole batch through this, with no file system
  /// in the process, and a route that cannot supply it should not build the screen
  /// that offers it.
  final LocalArticleMarkdownImporter markdownImporter;

  /// Which content sources this build has, for the one row that says so.
  ///
  /// Defaulted to [ContentSourceStatus.deviceOnly] because the Local-only
  /// router can only be built for a launch without an API origin - for that
  /// router the default is not a fallback, it is the whole truth. A build that
  /// does have a remote source gets the real status from `createAppRouter`.
  final ContentSourceStatus sourceStatus;

  /// Optional callback to open Notion workspace settings directly from the
  /// Local library when running without a no-wave backend.
  final VoidCallback? onOpenNotionSource;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => LocalLibraryCubit(repository)..load(),
      child: _LocalLibraryView(
        repository: repository,
        exporter: exporter,
        importer: importer,
        markdownImporter: markdownImporter,
        sourceStatus: sourceStatus,
        onOpenNotionSource: onOpenNotionSource,
      ),
    );
  }
}

class _LocalLibraryView extends StatefulWidget {
  const _LocalLibraryView({
    required this.repository,
    required this.exporter,
    required this.importer,
    required this.markdownImporter,
    required this.sourceStatus,
    this.onOpenNotionSource,
  });

  /// Handed to the import flow directly, the way the view already holds
  /// [exporter]: a write this deliberate is not a cubit event, and the
  /// repository is the only thing that can refuse it.
  final LocalArticleRepository repository;
  final LocalArticleExporter exporter;
  final LocalArticleImporter importer;
  final LocalArticleMarkdownImporter markdownImporter;
  final ContentSourceStatus sourceStatus;
  final VoidCallback? onOpenNotionSource;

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

  void _clearSearch() {
    _search.clear();
    _reload('');
  }

  void _resetFilters() {
    _search.clear();
    unawaited(context.read<LocalLibraryCubit>().resetFilters());
  }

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
            localArticleConversionNote(l10n, note.code),
        ];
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

  /// True while a file is being read and the confirmation sheet is open. The
  /// import disables itself the way the export does: two overlapping imports
  /// would each be answering a preview of a library the other has already
  /// changed, and the second one's write conditions are then known-stale.
  bool _importing = false;

  /// What the last import could not do, and what it did without proof. Shown as
  /// a notice rather than a snackbar for the same reason the export notes are:
  /// it describes the library the author is about to keep reading, and a
  /// snackbar leaves before they have.
  List<String> _importNotes = const [];

  /// Reads a backup file, says what it would do, and writes only what the
  /// author confirmed - nothing else, and nothing retried.
  Future<void> _import() async {
    if (_importing) return;
    final l10n = context.l10n;
    final state = context.read<LocalLibraryCubit>().state;
    if (state.status == LocalLibraryStatus.failed) {
      // Same rule as the export, and for a sharper reason here: the plan is
      // built *against* the list on screen, so comparing a file with a failed
      // read would call existing articles "new" and offer to add duplicates.
      showSnackBar(context, l10n.localLibraryLoadFailed);
      return;
    }
    setState(() {
      _importing = true;
      _importNotes = const [];
    });
    try {
      final backup = await _readBackup(l10n);
      if (backup == null) return;
      if (!mounted) return;
      // Read the library again rather than reusing `state`: the plan is a claim
      // about what is on disk *now*, and the author could have gone to the
      // editor and back while the picker was open.
      final current = context.read<LocalLibraryCubit>().state;
      final plan = buildLocalArticleImportPlan(
        backup: backup,
        current: current.articles,
      );
      if (plan.entries.isEmpty) {
        // A valid file with nothing in it. Not a failure, and not a reason to
        // show a confirm sheet whose buttons would both do the same thing.
        showSnackBar(context, l10n.localImportEmptyFile);
        return;
      }
      if (!plan.writesAnything) {
        showSnackBar(context, l10n.localImportNothingToWrite);
        return;
      }
      if (!await showLocalLibraryImportSheet(context, plan)) return;
      if (!mounted) return;
      final report = await applyLocalArticleImport(
        plan: plan,
        repository: widget.repository,
      );
      if (!mounted) return;
      if (!report.clean) {
        // The stable codes say which refusal each row met - a newer revision,
        // a row deleted while the sheet was open, storage refusing the write.
        // The screen states the outcome instead, because all three share one:
        // nothing of the author's was overwritten.
        AppLogger.debug(
          'local library import refusals: '
          '${[for (final refusal in report.failures) refusal.code].join(', ')}',
        );
      }
      setState(() {
        _importNotes = [
          if (backup.checksumState == LocalArticleBackupChecksum.absent)
            l10n.localImportUnproven,
          if (!report.clean) ...[
            l10n.localImportRefusedHeader,
            for (final refusal in report.failures) refusal.article.title,
          ],
        ];
      });
      showSnackBar(context, l10n.localImportDone(report.added, report.updated));
      // The list is reloaded last, so the rows the author reads under the
      // snackbar are already the ones the import wrote.
      await context.read<LocalLibraryCubit>().load(query: current.query);
    } catch (error, stackTrace) {
      AppLogger.error(
        'the Local library import failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) showSnackBar(context, l10n.localImportFailed);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// Asks for a file, and turns "the file is not importable" into the one
  /// sentence that says what to do about it. `null` is the author's own cancel,
  /// which needs no reply at all.
  Future<LocalArticleBackup?> _readBackup(AppLocalizations l10n) async {
    try {
      return await widget.importer.requestBackup();
    } on LocalArticleFormatException catch (error) {
      // Logged with the codec's reason, answered with the author's: the reason
      // names fields and offsets, and a phone is not where that is read.
      AppLogger.debug('Local library import refused: ${error.message}');
      if (mounted) {
        showSnackBar(context, localLibraryImportIssue(l10n, error.issue));
      }
      return null;
    }
  }

  /// Asks for Markdown files, says what the batch would do, and writes only the
  /// rows the author confirmed.
  ///
  /// Same three-beat shape as [_import] - read, preview, write - because the
  /// author's protection is the preview, and a second screen that imports without
  /// one would be the app writing a library nobody agreed to. What differs is what
  /// can happen to a row: a Markdown id is a digest of the article's own content,
  /// so this flow can create rows and cannot replace one.
  Future<void> _importMarkdown() async {
    if (_importing) return;
    final l10n = context.l10n;
    final state = context.read<LocalLibraryCubit>().state;
    if (state.status == LocalLibraryStatus.failed) {
      showSnackBar(context, l10n.localLibraryLoadFailed);
      return;
    }
    setState(() {
      _importing = true;
      _importNotes = const [];
    });
    try {
      final selection = await _readMarkdown(l10n);
      if (selection == null) return;
      if (!mounted) return;
      // Re-read the library rather than reusing `state`: the plan is a claim about
      // what is on disk now, and the picker is a window in which the author could
      // have written something.
      final current = context.read<LocalLibraryCubit>().state;
      final reading = readMarkdownImportBatch(
        files: selection.files,
        now: DateTime.now(),
        unread: selection.refusals,
      );
      final plan = buildLocalArticleMarkdownPlan(
        reading: reading,
        current: current.articles,
      );
      if (!plan.writesAnything) {
        // Two different silences, and saying which one matters: files that were
        // all refused are not files the library already holds, and one sentence
        // for both would tell the author their notes are in here when none of
        // them were read at all. Neither is a reason to show a sheet whose two
        // buttons would do the same thing.
        if (reading.hasAnythingToImport) {
          showSnackBar(context, l10n.localImportNothingToWrite);
        } else {
          setState(() {
            _importNotes = [
              for (final refusal in reading.refusals)
                localMarkdownRefusalLine(l10n, refusal),
            ];
          });
          showSnackBar(
            context,
            l10n.localMarkdownImportRefused(reading.refusals.length),
          );
        }
        return;
      }
      if (!await showLocalLibraryMarkdownImportSheet(context, plan)) return;
      if (!mounted) return;
      final report = await applyLocalArticleImport(
        plan: plan.import,
        repository: widget.repository,
      );
      if (!mounted) return;
      if (!report.clean) {
        AppLogger.debug(
          'markdown import refusals: '
          '${[for (final refusal in report.failures) refusal.code].join(', ')}',
        );
      }
      setState(() {
        _importNotes = [
          if (plan.collisions.isNotEmpty)
            l10n.localMarkdownImportCollisions(plan.collisions.length),
          if (!report.clean) ...[
            l10n.localImportRefusedHeader,
            for (final refusal in report.failures) refusal.article.title,
          ],
        ];
      });
      showSnackBar(context, l10n.localMarkdownImportDone(report.added));
      await context.read<LocalLibraryCubit>().load(query: current.query);
    } catch (error, stackTrace) {
      AppLogger.error(
        'the Markdown import failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) showSnackBar(context, l10n.localImportFailed);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// Asks for the batch, and turns a refusal that names no file into the sentence
  /// that says what to do about it. `null` is the author's own cancel.
  Future<LocalMarkdownSelection?> _readMarkdown(AppLocalizations l10n) async {
    try {
      return await widget.markdownImporter.requestMarkdownFiles();
    } on LocalArticleMarkdownBatchLimit catch (error) {
      AppLogger.debug('markdown import refused: ${error.issue.name}');
      if (mounted) {
        showSnackBar(context, localMarkdownIssue(l10n, error.issue));
      }
      return null;
    }
  }

  Future<void> _compileAnthology() async {
    if (_exporting) return;
    final l10n = context.l10n;
    final state = context.read<LocalLibraryCubit>().state;
    if (state.status == LocalLibraryStatus.failed) {
      showSnackBar(context, l10n.localLibraryLoadFailed);
      return;
    }
    if (state.articles.isEmpty) {
      showSnackBar(context, l10n.localExportEmpty);
      return;
    }
    final compiled = await showAnthologyExportSheet(
      context,
      articles: state.articles,
      anthologyTitle: state.selectedFolder ?? l10n.localLibraryTitle,
      labels: anthologyExportLabels(l10n),
    );
    if (compiled == null || !mounted) return;
    setState(() {
      _exporting = true;
      _exportNotes = const [];
    });
    try {
      final file = buildAnthologyExportFile(
        markdown: compiled.markdown,
        now: DateTime.now(),
      );
      await widget.exporter.exportFile(
        file: file,
        shareTitle: l10n.localExportShareTitle,
      );
      if (!mounted) return;
      showSnackBar(
        context,
        l10n.localLibraryAnthologyDone(compiled.articleCount),
      );
    } catch (error, stackTrace) {
      AppLogger.error(
        'the Local anthology export failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) showSnackBar(context, l10n.localExportFailed);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _reviewDuplicates() async {
    final l10n = context.l10n;
    final state = context.read<LocalLibraryCubit>().state;
    if (state.status == LocalLibraryStatus.failed) {
      showSnackBar(context, l10n.localLibraryLoadFailed);
      return;
    }
    final articles = state.articles;
    final report = LocalCollectionOrganizer.detectDuplicates(articles);
    final byId = {for (final article in articles) article.id: article};
    await showDuplicateReviewSheet(
      context,
      report: report,
      articlesById: byId,
      labels: duplicateReviewLabels(l10n),
      onInspectPair: (firstId, secondId) {
        Navigator.of(context).pop();
        unawaited(_inspectDuplicatePair(firstId, secondId));
      },
    );
  }

  Future<void> _inspectDuplicatePair(String firstId, String secondId) async {
    final l10n = context.l10n;
    final firstResult = await widget.repository.get(firstId);
    final secondResult = await widget.repository.get(secondId);
    if (!mounted) return;

    final first = firstResult.fold<LocalArticle?>((_) => null, (row) => row);
    final second = secondResult.fold<LocalArticle?>((_) => null, (row) => row);
    if (first == null || second == null) {
      showSnackBar(context, l10n.localEditorErrorNotFound);
      return;
    }

    final conflict = LocalConflictResolver.analyze(
      persisted: first,
      incoming: second,
    );
    final selection = await showLocalConflictResolutionSheet(
      context,
      conflict: conflict,
      labels: conflictResolutionLabels(l10n),
    );
    if (selection == null || !mounted) return;

    final now = DateTime.now();
    final plan = LocalConflictResolver.resolve(
      conflict: conflict,
      choice: selection.choice,
      now: now,
      copyId: LocalArticleIds.fromDigest(
        '${first.id}|conflict-copy|${now.toUtc().microsecondsSinceEpoch}|${second.body}',
      ),
      hunkSelections: selection.hunkSelections,
      takeIncomingField: selection.takeIncomingField,
    );
    final failure = await applyConflictResolutionPlan(
      conflict: conflict,
      plan: plan,
      repository: widget.repository,
    );
    if (!mounted) return;
    if (failure != null) {
      showSnackBar(context, localizedFailure(l10n, failure));
      return;
    }
    if (plan.choice == ConflictResolutionChoice.keepBothAsCopy) {
      showSnackBar(context, l10n.localLibraryConflictCopied);
    } else if (plan.choice != ConflictResolutionChoice.keepPersisted) {
      showSnackBar(context, l10n.localLibraryConflictResolved);
    }
    await context.read<LocalLibraryCubit>().load();
  }

  Future<void> _smartBackupImport() async {
    if (_importing) return;
    final l10n = context.l10n;
    final state = context.read<LocalLibraryCubit>().state;
    if (state.status == LocalLibraryStatus.failed) {
      showSnackBar(context, l10n.localLibraryLoadFailed);
      return;
    }
    setState(() {
      _importing = true;
      _importNotes = const [];
    });
    try {
      final backup = await _readBackup(l10n);
      if (backup == null || !mounted) return;
      if (backup.articles.isEmpty) {
        showSnackBar(context, l10n.localImportEmptyFile);
        return;
      }
      final current = context.read<LocalLibraryCubit>().state;
      final plan = await showBackupImportPreviewSheet(
        context,
        backup: backup,
        existingArticles: current.articles,
        labels: backupImportPreviewLabels(l10n),
      );
      if (plan == null || !mounted) return;
      final report = await applyBackupImportPlan(
        plan: plan,
        repository: widget.repository,
      );
      if (!mounted) return;
      setState(() {
        _importNotes = [
          if (backup.checksumState == LocalArticleBackupChecksum.absent)
            l10n.localImportUnproven,
          if (report.pendingReview > 0)
            l10n.localLibrarySmartImportPendingReview(report.pendingReview),
          if (!report.clean) ...[
            l10n.localImportRefusedHeader,
            for (final refusal in report.failures) refusal.article.title,
          ],
        ];
      });
      showSnackBar(
        context,
        l10n.localLibrarySmartImportDone(report.added, report.updated),
      );
      await context.read<LocalLibraryCubit>().load(query: current.query);
    } catch (error, stackTrace) {
      AppLogger.error(
        'the Local smart backup import failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) showSnackBar(context, l10n.localImportFailed);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _handleLibraryTool(_LibraryToolAction action) {
    switch (action) {
      case _LibraryToolAction.anthology:
        unawaited(_compileAnthology());
      case _LibraryToolAction.duplicates:
        unawaited(_reviewDuplicates());
      case _LibraryToolAction.smartImport:
        unawaited(_smartBackupImport());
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
          if (widget.onOpenNotionSource != null)
            IconButton(
              key: const ValueKey('local-library-notion-source'),
              tooltip: l10n.notionSourceTitle,
              icon: const Icon(Icons.description_outlined),
              onPressed: widget.onOpenNotionSource,
            ),
          IconButton(
            key: const ValueKey('local-library-import'),
            tooltip: l10n.localLibraryImportAction,
            icon: const Icon(Icons.file_download_outlined),
            onPressed: _importing ? null : () => unawaited(_import()),
          ),
          IconButton(
            key: const ValueKey('local-library-import-markdown'),
            tooltip: l10n.localMarkdownImportAction,
            icon: const Icon(Icons.article_outlined),
            onPressed: _importing ? null : () => unawaited(_importMarkdown()),
          ),
          IconButton(
            key: const ValueKey('local-library-export'),
            tooltip: l10n.localLibraryExportAction,
            icon: const Icon(Icons.ios_share),
            onPressed: _exporting ? null : () => unawaited(_export()),
          ),
          PopupMenuButton<_LibraryToolAction>(
            key: const ValueKey('local-library-tools-menu'),
            tooltip: l10n.localLibraryToolsTooltip,
            icon: const Icon(Icons.more_vert),
            onSelected: _handleLibraryTool,
            itemBuilder: (menuContext) => [
              PopupMenuItem(
                key: const ValueKey('local-library-tool-anthology'),
                value: _LibraryToolAction.anthology,
                enabled: !_exporting,
                child: Text(l10n.localLibraryAnthologyAction),
              ),
              PopupMenuItem(
                key: const ValueKey('local-library-tool-duplicates'),
                value: _LibraryToolAction.duplicates,
                child: Text(l10n.localLibraryDuplicatesAction),
              ),
              PopupMenuItem(
                key: const ValueKey('local-library-tool-smart-import'),
                value: _LibraryToolAction.smartImport,
                enabled: !_importing,
                child: Text(l10n.localLibrarySmartImportAction),
              ),
            ],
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
              LocalLibrarySourceLine(
                status: widget.sourceStatus,
                onTap: widget.onOpenNotionSource,
              ),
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
              // The import's own notice, kept separate from the export's
              // because they describe two different things: a file the author
              // may still be sending, and the library they are standing in.
              if (_importNotes.isNotEmpty) ...[
                NoWaveNotice(
                  key: const ValueKey('local-import-notes'),
                  tone: NoWaveNoticeTone.warning,
                  isLive: true,
                  message: _importNotes.join('\n'),
                ),
                const SizedBox(height: NoWaveSpacing.medium),
              ],
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  hintText: l10n.localLibrarySearchHint,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: state.query.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey('local-library-search-clear'),
                          tooltip: l10n.localLibraryClearSearch,
                          icon: const Icon(Icons.close),
                          onPressed: _clearSearch,
                        ),
                ),
                onChanged: _reload,
              ),
              if (state.articles.isNotEmpty ||
                  state.availableFolders.isNotEmpty ||
                  state.hasActiveFilter) ...[
                const SizedBox(height: NoWaveSpacing.small),
                LocalLibraryFilterBar(
                  folders: state.availableFolders,
                  selectedFolder: state.selectedFolder,
                  sortOrder: state.sortOrder,
                  articleCount: state.articles.length,
                  onSelectFolder: (folder) => unawaited(
                    context.read<LocalLibraryCubit>().selectFolder(folder),
                  ),
                  onSelectSortOrder: (order) =>
                      context.read<LocalLibraryCubit>().setSortOrder(order),
                ),
              ],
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
                if (state.hasActiveFilter) ...[
                  Text(l10n.localLibraryFilteredEmpty),
                  const SizedBox(height: NoWaveSpacing.small),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: NoWaveButton(
                      key: const ValueKey('local-library-reset-filters'),
                      label: l10n.localLibraryResetFilters,
                      variant: NoWaveButtonVariant.secondary,
                      onPressed: _resetFilters,
                    ),
                  ),
                ] else
                  Text(l10n.localLibraryEmpty),
              for (final article in state.articles)
                _ArticleTile(
                  article: article,
                  subtitle: formatDate(locale, article.updatedAt),
                  snippet: state.snippets[article.id],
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

enum _LibraryToolAction { anthology, duplicates, smartImport }

class _ArticleTile extends StatelessWidget {
  const _ArticleTile({
    required this.article,
    required this.subtitle,
    this.snippet,
    required this.onOpen,
    required this.onDelete,
  });

  final LocalArticle article;
  final String subtitle;
  final String? snippet;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final title = article.title.trim().isEmpty
        ? l10n.localEditorUntitled
        : article.title;
    final folder = article.folder?.trim();
    final metaLine = (folder != null && folder.isNotEmpty)
        ? '$subtitle · $folder'
        : subtitle;
    final trimmedSnippet = snippet?.trim();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: (trimmedSnippet != null && trimmedSnippet.isNotEmpty)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(metaLine, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: NoWaveSpacing.xs),
                Text(
                  trimmedSnippet,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: NoWaveTypography.meta(
                    context,
                  ).copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            )
          : Text(metaLine, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onOpen,
      trailing: IconButton(
        tooltip: l10n.actionDelete,
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
    );
  }
}
