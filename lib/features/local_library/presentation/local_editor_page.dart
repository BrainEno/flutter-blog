import 'dart:async';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:belog/features/local_library/domain/local_editorial_checklist.dart';
import 'package:belog/features/local_library/presentation/document_outline_sheet.dart';
import 'package:belog/features/local_library/presentation/document_stats_sheet.dart';
import 'package:belog/features/local_library/presentation/editorial_readiness_sheet.dart';
import 'package:belog/features/local_library/presentation/local_editor_cubit.dart';
import 'package:belog/features/local_library/presentation/local_intelligence_l10n.dart';
import 'package:belog/features/local_library/presentation/local_library_source_line.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// Sends one saved device row back to the source it was copied from.
///
/// Declared here rather than imported from the write-back's own feature: this library
/// needs to *offer* the action and must not learn how a Notion agreement is built. The
/// router supplies the implementation, which is the only place both features are
/// already visible to each other.
typedef LocalArticleWriteBack =
    Future<void> Function(BuildContext context, LocalArticle article);

/// Writes one Local article. Autosaves after a short pause and flushes when
/// the author leaves or the app is backgrounded.
///
/// A new article has no [articleId] until its first save. A missing or
/// deleted article shows a message instead of an empty editor, so a late
/// autosave can never bring it back.
class LocalEditorPage extends StatelessWidget {
  const LocalEditorPage({
    super.key,
    required this.repository,
    this.articleId,
    this.sourceStatus = ContentSourceStatus.deviceOnly,
    this.writeBack,
  });

  /// Sends the saved row back to the Notion page it was copied from, or null when
  /// nothing can receive it.
  ///
  /// A thunk returning a nullable action, resolved while the page builds: whether a
  /// workspace is connected changes during a session (the reader points the app at one,
  /// then switches away), and a flag captured when the router was created would keep
  /// offering a button that can only fail - which ADR 0003 refuses. The action itself
  /// lives in the blog feature, so this page stays free of another feature's
  /// presentation layer and the router does the wiring.
  final LocalArticleWriteBack? Function()? writeBack;

  final LocalArticleRepository repository;
  final String? articleId;

  /// Which sources exist in this build, printed beside the status of the row
  /// being written. The list screen says it once; the question "will this go
  /// to the server?" is asked here, with the cursor in the body, so the answer
  /// has to be on this screen too. Same default and reasoning as
  /// `LocalLibraryPage.sourceStatus`.
  final ContentSourceStatus sourceStatus;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => LocalEditorCubit(
        repository: repository,
        articleId: articleId,
        debounce: AppDurations.localAutosaveDebounce,
      )..load(),
      child: _LocalEditorView(
        repository: repository,
        sourceStatus: sourceStatus,
        writeBack: writeBack?.call(),
      ),
    );
  }
}

class _LocalEditorView extends StatefulWidget {
  const _LocalEditorView({
    required this.repository,
    required this.sourceStatus,
    this.writeBack,
  });

  /// The row store, handed down rather than looked up: the view's rule is that it reads
  /// nothing from the container, and the write-back needs the store for one specific
  /// reason - it sends the row **as saved**, so it has to read it back after the flush.
  final LocalArticleRepository repository;

  /// Handed down by the page: which sources this build wired. Kept as a field
  /// on the view (not read from the container) because the editor's rule is
  /// that nothing inside it looks anything up - the same rule the list view
  /// follows for its exporter.
  final ContentSourceStatus sourceStatus;

  /// Handed down by the page for the same reason the repository is: the view does not
  /// look anything up.
  final LocalArticleWriteBack? writeBack;

  @override
  State<_LocalEditorView> createState() => _LocalEditorViewState();
}

class _LocalEditorViewState extends State<_LocalEditorView>
    with WidgetsBindingObserver {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _bodyFocus = FocusNode();
  bool _filled = false;
  bool _leaving = false;

  /// The cubit is captured once: `dispose()` runs while the provider above is
  /// still mounted, but `context` must not be read from there.
  late final LocalEditorCubit _cubit;

  @override
  void initState() {
    super.initState();
    _cubit = context.read<LocalEditorCubit>();
    WidgetsBinding.instance.addObserver(this);
  }

  /// Seeds the fields from the state exactly once, when the first read settles.
  ///
  /// The editor owns its `TextEditingController`s, so whoever fills them is the
  /// only thing the author can type into. Doing it only from the `BlocConsumer`
  /// listener missed the common case: `load()` finishes before this view is
  /// built (the page is pushed with the repository already resolved), so there
  /// was no later change to listen for, the fields stayed empty - and the first
  /// keystroke then sent an almost-empty article to the store, overwriting the
  /// text on disk with one character. `didChangeDependencies` covers the state
  /// that is already settled; the listener covers the one still arriving.
  void _fillFrom(LocalEditorState state) {
    if (_filled || state.loading) return;
    _filled = true;
    _title.text = state.title;
    _body.text = state.body;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fillFrom(context.read<LocalEditorCubit>().state);
  }

  @override
  void dispose() {
    // Not every way out of this page goes through `_leave`: a router that
    // replaces the stack or a discarded view just unmounts it. The buffer write
    // is the cheap safety net for that path - it never touches the article row,
    // so a late completion cannot overwrite anything the author did next.
    unawaited(_cubit.bufferOnExit());
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  /// Backgrounding is the last reliable moment on mobile: save now rather
  /// than wait for the debounce to fire after the process is suspended.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(context.read<LocalEditorCubit>().flush());
    }
  }

  /// Re-reading the slot is the only repair this screen has, and it is the
  /// author's press rather than a timer of ours. Re-arming [_filled] is what
  /// lets a draft the retry finds actually reach the fields: the fill is
  /// one-shot, and the state it fired on was the empty, failed one.
  void _retrySlotRead() {
    _filled = false;
    unawaited(context.read<LocalEditorCubit>().retrySlotRead());
  }

  void _onEdit() {
    context.read<LocalEditorCubit>().edit(title: _title.text, body: _body.text);
  }

  /// Leaves only when the text is on disk, or when the author accepts losing
  /// it after being told so.
  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    try {
      final saved = await context.read<LocalEditorCubit>().flush();
      if (!mounted) return;
      if (!saved) {
        final l10n = context.l10n;
        final discard = await showNoWaveConfirmDialog(
          context,
          title: l10n.localEditorLeaveTitle,
          message: l10n.localEditorLeaveMessage,
          cancelLabel: l10n.actionCancel,
          confirmLabel: l10n.localEditorLeaveAnyway,
        );
        if (!discard || !mounted) return;
      }
      _close();
    } finally {
      _leaving = false;
    }
  }

  void _close() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(RoutePaths.localLibrary);
    }
  }

  bool _writeBackBusy = false;

  /// Flushes, reads the row back off disk, and hands *that* to the write-back.
  ///
  /// In that order, and not with the editor's in-memory text: the confirmation screen
  /// quotes a price computed from the article as it exists on this device, and an
  /// agreement built from unsaved keystrokes would be a quote for words the device
  /// does not hold - after which a crash loses them and the workspace was told they
  /// were written.
  Future<void> _writeBack() async {
    if (_writeBackBusy) return;
    // Painted as disabled, not merely refused: a button that stays bright while the row
    // is being flushed invites a second press, and the second press is the one that
    // would arrive at a screen already showing an agreement.
    setState(() => _writeBackBusy = true);
    final l10n = context.l10n;
    try {
      final cubit = context.read<LocalEditorCubit>();
      final saved = await cubit.flush();
      if (!mounted) return;
      if (!saved) {
        showSnackBar(context, l10n.localEditorWriteBackUnsaved);
        return;
      }
      final articleId = cubit.state.articleId;
      if (articleId == null) {
        showSnackBar(context, l10n.localEditorWriteBackNoRow);
        return;
      }
      // The row as the device stored it a moment ago - not the cubit's in-memory text.
      // `get` answers `LocalArticle?` because the row can have been deleted between the
      // flush and this read, and both halves of that (a failure, a missing row) have to
      // stop here rather than reach the write-back with a null.
      final loaded = await widget.repository.get(articleId);
      if (!mounted) return;
      final article = loaded.fold<LocalArticle?>((Failure failure) {
        showSnackBar(context, localizedFailure(l10n, failure));
        return null;
      }, (row) => row);
      if (article == null) {
        if (!mounted) return;
        showSnackBar(context, l10n.localEditorErrorNotFound);
        return;
      }
      await widget.writeBack?.call(context, article);
    } finally {
      if (mounted) {
        setState(() => _writeBackBusy = false);
      } else {
        _writeBackBusy = false;
      }
    }
  }

  LocalArticle _liveSnapshot(LocalEditorState state) {
    final now = DateTime.now();
    return LocalArticle(
      id: state.articleId ?? LocalArticleIds.newDraftSlot,
      title: _title.text,
      body: _body.text,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> _openOutline() async {
    final l10n = context.l10n;
    final outline = LocalDocumentAnalyzer.extractOutline(_body.text);
    final selected = await showLocalDocumentOutlineSheet(
      context,
      outline: outline,
      labels: documentOutlineLabels(l10n),
    );
    if (selected == null || !mounted) return;
    final offset = offsetForLineNumber(_body.text, selected.lineNumber);
    _body.selection = TextSelection.collapsed(offset: offset);
    _bodyFocus.requestFocus();
    showSnackBar(context, l10n.localEditorOutlineJumped(selected.lineNumber));
  }

  Future<void> _openStats(LocalEditorState state) async {
    final l10n = context.l10n;
    final analysis = LocalDocumentAnalyzer.analyzeArticle(_liveSnapshot(state));
    await showLocalDocumentStatsSheet(
      context,
      analysis: analysis,
      labels: documentStatsLabels(l10n),
    );
  }

  Future<void> _openReadiness(LocalEditorState state) async {
    final l10n = context.l10n;
    final report = LocalEditorialChecklist.evaluate(_liveSnapshot(state));
    await showEditorialReadinessSheet(
      context,
      report: report,
      labels: editorialReadinessLabels(l10n),
      onApplyAutoFixes: (formattedBody) {
        if (!mounted) return;
        _applyFormattedBody(formattedBody);
        Navigator.of(context).pop();
        showSnackBar(context, l10n.localEditorTypographyApplied);
      },
    );
  }

  void _applyFormattedBody(String formattedBody) {
    final previousOffset = _body.selection.baseOffset;
    final clampedOffset = previousOffset < 0
        ? formattedBody.length
        : previousOffset.clamp(0, formattedBody.length);
    _body.value = TextEditingValue(
      text: formattedBody,
      selection: TextSelection.collapsed(offset: clampedOffset),
    );
    _onEdit();
  }

  void _handleEditorTool(_EditorToolAction action, LocalEditorState state) {
    switch (action) {
      case _EditorToolAction.outline:
        unawaited(_openOutline());
      case _EditorToolAction.stats:
        unawaited(_openStats(state));
      case _EditorToolAction.readiness:
        unawaited(_openReadiness(state));
    }
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: l10n.localEditorDeleteTitle,
      message: l10n.localEditorDeleteMessage,
      cancelLabel: l10n.actionCancel,
      confirmLabel: l10n.actionDelete,
    );
    if (!confirmed || !mounted) return;
    final deleted = await context.read<LocalEditorCubit>().deleteArticle();
    if (!mounted) return;
    if (deleted) {
      _close();
    } else {
      showSnackBar(context, l10n.localEditorDeleteFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlocConsumer<LocalEditorCubit, LocalEditorState>(
      listenWhen: (previous, current) => !_filled && !current.loading,
      listener: (context, state) {
        // The first text the cubit settles on (stored or recovered) goes into
        // the fields once; after that the fields are the author's own input.
        _fillFrom(state);
      },
      builder: (context, state) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_leave());
          },
          child: Scaffold(
            appBar: AppBar(
              title: Text(l10n.localEditorTitle),
              leading: IconButton(
                tooltip: l10n.actionBack,
                icon: const BackButtonIcon(),
                onPressed: _leave,
              ),
              actions: [
                if (!state.loading &&
                    !state.missing &&
                    state.articleId != null &&
                    widget.writeBack != null) ...[
                  // Sending this draft to Notion, offered only when a workspace can receive
                  // it. It sits beside save-and-delete because it is the third thing a
                  // row can do: stay here, go away, or go to the workspace - back into
                  // the row its provenance names, or as a new one when nothing on this
                  // device says it came from anywhere. Which of the two, and the page id
                  // a create earns, are decided in the write-back flow and not here.
                  //
                  // Absent rather than greyed out. A dead button says "this exists and
                  // you may not have it", which ADR 0003 rejects as worse than silence:
                  // the local-only build has no Notion scope at all, and a permanently
                  // disabled control there is a standing invitation to file a bug.
                  IconButton(
                    key: const ValueKey('local-editor-write-back'),
                    tooltip: l10n.localEditorWriteBackTooltip,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    onPressed: _writeBackBusy ? null : _writeBack,
                  ),
                ],
                if (!state.loading && !state.missing)
                  PopupMenuButton<_EditorToolAction>(
                    key: const ValueKey('local-editor-tools-menu'),
                    tooltip: l10n.localEditorToolsTooltip,
                    icon: const Icon(Icons.auto_stories_outlined),
                    onSelected: (action) => _handleEditorTool(action, state),
                    itemBuilder: (menuContext) => [
                      PopupMenuItem(
                        key: const ValueKey('local-editor-tool-outline'),
                        value: _EditorToolAction.outline,
                        child: Text(l10n.localEditorOutlineAction),
                      ),
                      PopupMenuItem(
                        key: const ValueKey('local-editor-tool-stats'),
                        value: _EditorToolAction.stats,
                        child: Text(l10n.localEditorStatsAction),
                      ),
                      PopupMenuItem(
                        key: const ValueKey('local-editor-tool-readiness'),
                        value: _EditorToolAction.readiness,
                        child: Text(l10n.localEditorReadinessAction),
                      ),
                    ],
                  ),
                if (!state.loading && !state.missing)
                  IconButton(
                    tooltip: l10n.actionDelete,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _delete,
                  ),
              ],
            ),
            body: _content(context, state),
          ),
        );
      },
    );
  }

  Widget _content(BuildContext context, LocalEditorState state) {
    final l10n = context.l10n;
    if (state.loading) {
      return const Center(child: NoWaveLoadingLabel());
    }
    if (state.missing) {
      return Center(child: Text(l10n.localEditorErrorNotFound));
    }
    return Padding(
      padding: const EdgeInsets.all(NoWaveSpacing.large),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SaveStatus(state: state),
          LocalLibrarySourceLine(status: widget.sourceStatus),
          if (state.recovered) ...[
            const SizedBox(height: NoWaveSpacing.small),
            Text(l10n.localEditorRecovered),
          ],
          if (state.slotAccess != LocalDraftSlotAccess.writable &&
              state.articleId == null) ...[
            const SizedBox(height: NoWaveSpacing.small),
            // An empty slot and an unreadable one are different facts, and the
            // author is told which one they are looking at - the alternative is
            // a screen that quietly agrees that their draft is gone.
            NoWaveNotice(
              key: const ValueKey('local-editor-slot'),
              tone: state.slotAccess == LocalDraftSlotAccess.unknown
                  ? NoWaveNoticeTone.error
                  : NoWaveNoticeTone.warning,
              isLive: true,
              message: state.slotAccess == LocalDraftSlotAccess.unknown
                  ? l10n.localEditorSlotUnreadable
                  : l10n.localEditorSlotElsewhere,
              actionLabel: state.slotAccess == LocalDraftSlotAccess.unknown
                  ? l10n.actionRetry
                  : null,
              onAction: state.slotAccess == LocalDraftSlotAccess.unknown
                  ? _retrySlotRead
                  : null,
            ),
          ],
          const SizedBox(height: NoWaveSpacing.medium),
          TextField(
            controller: _title,
            onChanged: (_) => _onEdit(),
            decoration: InputDecoration(hintText: l10n.localEditorTitleHint),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: NoWaveSpacing.medium),
          Expanded(
            child: TextField(
              controller: _body,
              focusNode: _bodyFocus,
              onChanged: (_) => _onEdit(),
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              decoration: InputDecoration(
                hintText: l10n.localEditorBodyHint,
                border: InputBorder.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _EditorToolAction { outline, stats, readiness }

/// The honest save indicator: `saved` appears only after the repository
/// confirmed the write, and a failure is shown as a failure.
class _SaveStatus extends StatelessWidget {
  const _SaveStatus({required this.state});

  final LocalEditorState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = switch (state.status) {
      LocalSaveStatus.idle => '',
      LocalSaveStatus.unsaved => l10n.localEditorStatusUnsaved,
      LocalSaveStatus.saving => l10n.localEditorStatusSaving,
      LocalSaveStatus.saved => l10n.localEditorStatusSaved,
      LocalSaveStatus.failed => l10n.localEditorStatusFailed,
    };
    final error = switch (state.error) {
      LocalEditorError.conflict => l10n.localEditorErrorConflict,
      LocalEditorError.notFound => l10n.localEditorErrorNotFound,
      LocalEditorError.storage => l10n.localEditorErrorStorage,
      null => null,
    };
    return Semantics(
      liveRegion: true,
      child: Text(
        error == null ? text : '$text\n$error',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
