import 'dart:async';

import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:belog/features/blog/presentation/editor/auto_save_banner.dart';
import 'package:belog/features/blog/presentation/editor/editor_body_field.dart';
import 'package:belog/features/blog/presentation/editor/local_article_autosave.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

/// The editor for one article of the local library.
///
/// It reuses the app's real body field - the same markdown editor with the
/// preview toggle a no-wave draft gets - and adds nothing to it. What is local
/// is the write path: every change goes through [LocalArticleAutosave] into
/// [LocalArticleRepository], so there is no session that can have expired, no
/// queue that can be stuck, and no server that can disagree.
///
/// [articleId] is the local UUID of an existing article, or null for a new one.
/// It arrives from a route parameter, so it is validated here at the boundary:
/// a malformed id is reported as an unreadable article instead of being used to
/// address a row.
///
/// [repository] lets a test drive a fake store; the app resolves the one.
class LocalArticleEditorPage extends StatefulWidget {
  const LocalArticleEditorPage({
    super.key,
    this.articleId,
    this.repository,
    this.onExit,
  });

  final String? articleId;
  final LocalArticleRepository? repository;

  /// How to leave this page. Defaults to popping the router, and reports
  /// whether anything was stored that the list should re-read. A host that
  /// embeds the editor - or a test without a router - supplies its own.
  final void Function(bool changed)? onExit;

  @override
  State<LocalArticleEditorPage> createState() => _LocalArticleEditorPageState();
}

class _LocalArticleEditorPageState extends State<LocalArticleEditorPage> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _body = TextEditingController();
  final TextEditingController _tags = TextEditingController();
  final FocusNode _bodyFocus = FocusNode();

  late final LocalArticleRepository _repository;
  late final LocalArticleAutosave _autosave;

  bool _loading = false;
  bool _leaving = false;
  Failure? _loadFailure;

  /// Whether this editor wrote at least one row: the list reloads only when
  /// there is something new or changed to show.
  bool get _everSaved => _autosave.saved != null;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? GetIt.instance<LocalArticleRepository>();
    _autosave = LocalArticleAutosave(
      repository: _repository,
      buildEdit: _buildEdit,
    );
    _autosave.addListener(_onAutosaveChanged);
    _title.addListener(_onTextChanged);
    _body.addListener(_onTextChanged);
    _tags.addListener(_onTextChanged);
    final articleId = widget.articleId;
    if (articleId == null) return;
    try {
      _open(LocalArticleId.parse(articleId));
    } on FormatException {
      _loadFailure = Failure(
        '这不是本机的文章编号',
        kind: FailureKind.validation,
        code: 'localArticle.badId',
      );
      _loading = false;
    }
  }

  /// The row to write. The id comes from storage - the id the last accepted
  /// save returned - so the first save creates the article and every later one
  /// updates that same row instead of minting a copy per keystroke.
  LocalArticleEdit _buildEdit(int? expectedRevision) => LocalArticleEdit(
    id: _autosave.saved?.id,
    title: _title.text,
    content: _body.text,
    tags: parseLocalArticleTags(_tags.text),
    expectedRevision: expectedRevision,
  );

  void _onTextChanged() => _autosave.edited();

  void _onAutosaveChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _open(LocalArticleId id) async {
    setState(() => _loading = true);
    final result = await _repository.read(id);
    if (!mounted) return;
    final article = result.fold<LocalArticle?>((_) => null, (value) => value);
    if (article == null) {
      setState(() {
        _loadFailure = result.fold<Failure?>((failure) => failure, (_) => null);
        _loading = false;
      });
      return;
    }
    _title.text = article.title;
    _body.text = article.content;
    _tags.text = article.tags.join(', ');
    // `adopt` only after the controllers are filled: filling them fires the
    // text listeners, and an autosave scheduled by that echo would write the
    // text it just read back as a fresh revision.
    _autosave.adopt(article);
    setState(() => _loading = false);
  }

  Future<void> _saveNow() async {
    await _autosave.flushBeforeExit();
    if (!mounted) return;
    if (_autosave.status == AutoSaveStatus.failed) {
      showSnackBar(context, context.l10n.localEditorSaveFailed);
    }
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    await _autosave.flushBeforeExit();
    if (!mounted) return;
    _leaving = false;
    _exit();
  }

  void _exit() {
    final onExit = widget.onExit;
    if (onExit != null) {
      onExit(_everSaved);
      return;
    }
    context.pop(_everSaved);
  }

  Future<void> _confirmDelete() async {
    final saved = _autosave.saved;
    if (saved == null) return;
    final l10n = context.l10n;
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: l10n.localLibraryDeleteTitle,
      message: l10n.localLibraryDeleteBody,
      cancelLabel: l10n.actionCancel,
      confirmLabel: l10n.actionDelete,
    );
    if (!confirmed || !mounted) return;
    final deleted = await _repository.delete(saved.id);
    // A refusal is a failed delete, not a successful no-op: fold reads it that
    // way so the editor only stops writing when the row really went away.
    final removed = deleted.fold<bool>((_) => false, (gone) => gone);
    if (!mounted) return;
    if (!removed && _everSaved) {
      showSnackBar(context, l10n.localLibraryDeleteFailed);
      return;
    }
    // The article is no longer this editor's to keep writing, whether a row
    // went or had already gone. Staying would let a later save write a
    // half-edited body back into a deleted article.
    _exit();
  }

  @override
  void dispose() {
    // Before the controllers go: the last flush still reads them.
    _autosave.flushAfterExit();
    _autosave.removeListener(_onAutosaveChanged);
    _title.removeListener(_onTextChanged);
    _body.removeListener(_onTextChanged);
    _tags.removeListener(_onTextChanged);
    _autosave.dispose();
    _title.dispose();
    _body.dispose();
    _tags.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final failure = _loadFailure;
    return PopScope(
      canPop: !_autosave.hasUnsavedEdits || _autosave.refused,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _everSaved ? l10n.localEditorTitle : l10n.localEditorNewTitle,
          ),
          actions: [
            IconButton(
              onPressed: _loading ? null : () => unawaited(_saveNow()),
              icon: const Icon(Icons.check),
              tooltip: l10n.saveDraft,
            ),
            if (_everSaved)
              IconButton(
                onPressed: () => unawaited(_confirmDelete()),
                icon: const Icon(Icons.delete_outline),
                tooltip: l10n.actionDelete,
              ),
          ],
        ),
        body: SafeArea(
          child: NoWaveColumn(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListenableBuilder(
                  listenable: _autosave,
                  builder: (context, _) =>
                      AutoSaveBanner(status: _autosave.status),
                ),
                if (_autosave.refused)
                  NoWaveNotice(
                    message: l10n.localEditorRefused,
                    tone: NoWaveNoticeTone.warning,
                  ),
                if (failure != null)
                  NoWaveNotice(
                    message: localizedFailure(l10n, failure),
                    tone: NoWaveNoticeTone.error,
                  )
                else if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: NoWaveSpacing.large),
                    child: NoWaveLoadingLabel(),
                  )
                else ...[
                  _titleField(l10n),
                  _tagsField(l10n),
                  const SizedBox(height: NoWaveSpacing.small),
                  Expanded(
                    child: EditorBodyField(
                      // Found by the tests that type a body: a key beats
                      // "whichever TextField happens to be second".
                      key: const Key('local-editor-body'),
                      controller: _body,
                      focusNode: _bodyFocus,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleField(AppLocalizations l10n) {
    return TextField(
      key: const Key('local-editor-title'),
      controller: _title,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: l10n.localEditorTitleLabel,
        hintText: l10n.localEditorTitleHint,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  Widget _tagsField(AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.only(top: NoWaveSpacing.small),
      child: TextField(
        key: const Key('local-editor-tags'),
        controller: _tags,
        decoration: InputDecoration(
          labelText: l10n.localEditorTagsLabel,
          hintText: l10n.localEditorTagsHint,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}
