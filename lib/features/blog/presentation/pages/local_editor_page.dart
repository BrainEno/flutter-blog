import 'dart:async';

import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/blog/presentation/blocs/local_editor/local_editor_cubit.dart';
import 'package:belog/features/blog/presentation/editor/editor_body_field.dart';
import 'package:belog/features/blog/presentation/editor/markdown_text_controller.dart';
import 'package:belog/features/blog/presentation/widgets/editor_field.dart';
import 'package:belog/features/blog/presentation/sources/article_source_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// Writes one device article.
///
/// The body is the *same* [EditorBodyField] the no-wave editor uses - same
/// Markdown highlighting, same edit/preview toggle, same word count - because
/// the brief asks for the existing editor rather than a second one. What is
/// different is only the storage behind it: every keystroke is autosaved to
/// SQLite, and nothing here can reach a server.
///
/// Leaving the page flushes the pending save. If the flush fails the page asks
/// before discarding anything, so a storage error can never silently throw away
/// text the author typed.
class LocalEditorPage extends StatefulWidget {
  const LocalEditorPage({super.key, this.articleId});

  /// Null for a new article.
  final String? articleId;

  @override
  State<LocalEditorPage> createState() => _LocalEditorPageState();
}

class _LocalEditorPageState extends State<LocalEditorPage> {
  late final LocalEditorCubit _cubit = context.read<LocalEditorCubit>();
  final TextEditingController _title = TextEditingController();
  final TextEditingController _summary = TextEditingController();
  final TextEditingController _tags = TextEditingController();
  final TextEditingController _folder = TextEditingController();
  final MarkdownTextController _body = MarkdownTextController();
  final FocusNode _bodyFocus = FocusNode();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    await _cubit.open(widget.articleId);
    if (!mounted) return;
    final state = _cubit.state;
    _title.text = state.title;
    _body.text = state.body;
    _summary.text = state.summary;
    _tags.text = state.tags.join(', ');
    _folder.text = state.folder;
    _title.addListener(_titleChanged);
    _body.addListener(_bodyChanged);
    _summary.addListener(_summaryChanged);
    _tags.addListener(_tagsChanged);
    _folder.addListener(_folderChanged);
  }

  void _titleChanged() => _cubit.titleChanged(_title.text);

  void _bodyChanged() => _cubit.bodyChanged(_body.text);

  void _summaryChanged() => _cubit.summaryChanged(_summary.text);

  void _tagsChanged() => _cubit.tagsChanged(_tags.text.split(','));

  void _folderChanged() => _cubit.folderChanged(_folder.text);

  @override
  void dispose() {
    _title.dispose();
    _summary.dispose();
    _tags.dispose();
    _folder.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<LocalEditorCubit, LocalEditorState>(
      listenWhen: (previous, current) => previous.failure != current.failure,
      listener: (context, state) {
        final failure = state.failure;
        if (failure == null) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.localEditorSaveFailed)),
        );
      },
      builder: (context, state) => PopScope(
        canPop: !state.hasRecoverableEdit,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          await _leave();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              state.isNew
                  ? context.l10n.localEditorNewTitle
                  : context.l10n.localLibraryTitle,
            ),
            actions: [
              if (!state.isNew)
                IconButton(
                  tooltip: context.l10n.actionDelete,
                  onPressed: () => unawaited(_delete(state)),
                  icon: const Icon(Icons.delete_outline),
                ),
              Padding(
                padding: const EdgeInsets.only(right: NoWaveSpacing.small),
                child: NoWaveButton(
                  label: context.l10n.actionSave,
                  isLoading: _saving || state.isSaving,
                  onPressed: state.canSave ? () => unawaited(_save()) : null,
                ),
              ),
            ],
          ),
          body: state.isLoading
              ? Center(
                  child: NoWaveLoadingLabel(
                    semanticLabel: context.l10n.localLibraryTitle,
                  ),
                )
              : _form(context, state),
        ),
      ),
    );
  }

  Widget _form(BuildContext context, LocalEditorState state) {
    final l10n = context.l10n;
    return SingleChildScrollView(
      child: NoWaveColumn(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            NoWaveSpacing.page,
            NoWaveSpacing.large,
            NoWaveSpacing.page,
            NoWaveSpacing.section,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              EditorField(
                controller: _title,
                hintText: l10n.fieldTitle,
                placeholder: l10n.localEditorTitleHint,
                contentType: BlogEditorContentType.title,
                maxLines: null,
                grows: true,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => _bodyFocus.requestFocus(),
              ),
              const SizedBox(height: NoWaveSpacing.medium),
              EditorBodyField(
                controller: _body,
                focusNode: _bodyFocus,
              ),
              const SizedBox(height: NoWaveSpacing.large),
              EditorField(
                controller: _summary,
                hintText: l10n.fieldSummary,
                placeholder: l10n.localEditorSummaryHint,
                maxLines: 3,
                minLines: 2,
              ),
              const SizedBox(height: NoWaveSpacing.medium),
              EditorField(
                controller: _tags,
                hintText: l10n.fieldTags,
                placeholder: l10n.localEditorTagsHint,
              ),
              const SizedBox(height: NoWaveSpacing.medium),
              EditorField(
                controller: _folder,
                hintText: l10n.localLibraryFolders,
                placeholder: l10n.localEditorFolderHint,
              ),
              const SizedBox(height: NoWaveSpacing.medium),
              Row(
                children: [
                  FilterChip(
                    label: Text(l10n.localLibraryDraftBadge),
                    selected: state.isDraft,
                    onSelected: (value) =>
                        _cubit.statusChanged(isDraft: value),
                  ),
                ],
              ),
              const SizedBox(height: NoWaveSpacing.medium),
              ArticleStatusStrip(
                source: state.source,
                isSaved: !state.hasUnsavedChanges,
                isOnline: true,
              ),
              const SizedBox(height: NoWaveSpacing.xs),
              Text(
                state.isAutoSaving
                    ? l10n.localEditorAutosaving
                    : state.lastSavedAt == null
                    ? l10n.localEditorNotSaved
                    : l10n.localEditorAutosavedAt(
                        TimeOfDay.fromDateTime(
                          state.lastSavedAt!.toLocal(),
                        ).format(context),
                      ),
                style: NoWaveTypography.meta(context),
              ),
              if (state.failure != null) ...[
                const SizedBox(height: NoWaveSpacing.medium),
                NoWaveNotice(
                  message: l10n.localEditorSaveFailed,
                  tone: NoWaveNoticeTone.error,
                  isLive: true,
                  actionLabel: l10n.actionRetry,
                  onAction: () => unawaited(_save()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await _cubit.save();
    if (!mounted) return;
    setState(() => _saving = false);
    if (_cubit.state.failure == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.localEditorSaved)),
      );
    }
  }

  /// Pops, or asks first when text is still unsaved.
  Future<void> _leave() async {
    final saved = await _cubit.flush();
    if (!mounted) return;
    if (saved) {
      context.pop();
      return;
    }
    final discard = await showNoWaveConfirmDialog(
      context,
      title: context.l10n.localEditorDiscardTitle,
      message: context.l10n.localEditorDiscardBody,
      cancelLabel: context.l10n.localEditorDiscardKeepEditing,
      confirmLabel: context.l10n.localEditorDiscard,
    );
    if (!mounted || !discard) return;
    _cubit.discard();
    context.pop();
  }

  Future<void> _delete(LocalEditorState state) async {
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: context.l10n.localLibraryDeleteTitle,
      message: context.l10n.localLibraryDeleteBody(state.title),
      cancelLabel: context.l10n.actionCancel,
      confirmLabel: context.l10n.actionDelete,
    );
    if (!mounted || !confirmed) return;
    final deleted = await _cubit.delete();
    if (!mounted) return;
    if (deleted) context.pop();
  }
}
