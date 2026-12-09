part of 'editor_session_coordinator.dart';

/// Local drafts: debounced auto-save, recovery on open, the explicit save,
/// and the best-effort flush when the page goes away. Drafts are written
/// only on this device and only for the account that opened the editor.
///
/// The editor is also a [PendingBufferWriter]: a runtime backend switch
/// (ADR 0012) asks every open editor to write its text down before it
/// changes what the app is talking to, because a switch that throws the
/// text away is worse than a switch that does not happen.
mixin _EditorDraftLifecycle on _EditorSessionBase
    implements PendingBufferWriter {
  void _dismissRecoveryDialog() {
    final route = _recoveryRoute;
    final navigator = _recoveryNavigator;
    _recoveryRoute = null;
    _recoveryNavigator = null;
    if (route == null || navigator == null) return;
    // Disposing the editor can happen while Navigator itself is locked.
    // Remove only our exact route after the current navigation frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (navigator.mounted && route.isActive) navigator.removeRoute(route);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _loadUnclaimedDraftNotice() async {
    try {
      final found = await _draftStore.hasUnclaimedDrafts();
      if (_isCurrentEditor && found) setState(() => _hasUnclaimedDrafts = true);
    } catch (_) {
      // This notice is informational; a failed check never exposes a draft.
    }
  }

  /// The title and body listener: only a change of the text is an edit.
  void _onEditorContentChanged() {
    final title = titleController.text;
    final body = contentController.text;
    final summary = summaryController.text;
    final changed =
        title != _seenTitle || body != _seenBody || summary != _seenSummary;
    _seenTitle = title;
    _seenBody = body;
    _seenSummary = summary;
    if (changed) _markEdited();
  }

  /// The summary a write sends: null while it is still the article's own
  /// (the server keeps it, or writes one for a new article), otherwise what
  /// the author typed - an empty string asks the server for a fresh one.
  String? get _summaryForWrite {
    final summary = summaryController.text.trim();
    final initial = _initialSummary;
    return initial != null && summary == initial.trim() ? null : summary;
  }

  /// Debounces the 2s background draft save. It only writes locally.
  void _markEdited() {
    if (!_isCurrentEditor || _restoringDraft) return;
    _draftRequestVersion++;
    _hasUnsavedEdits = true;
    if (_publishStartedAt != null) _editedDuringPublish = true;
    if (_draftsReady) _scheduleAutoSave();
  }

  void _scheduleAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(AppDurations.editorAutoSave, _autoSaveDraft);
  }

  Future<void> _autoSaveDraft() async {
    if (!_isCurrentEditor || _isBlankDraft()) return;
    final version = _draftRequestVersion;
    final draft = _currentDraft();
    setState(() => _autoSaveStatus = AutoSaveStatus.saving);
    try {
      await _draftStore.save(draft);
      if (!_isCurrentEditor) return;
      _hasUnsavedEdits = version != _draftRequestVersion;
      setState(() => _autoSaveStatus = AutoSaveStatus.saved);
    } catch (_) {
      if (_isCurrentEditor) {
        setState(() => _autoSaveStatus = AutoSaveStatus.failed);
      }
    }
  }

  bool _isBlankDraft() =>
      titleController.text.trim().isEmpty &&
      contentController.text.trim().isEmpty;

  BlogDraft _currentDraft({ArticleRevision? expectedRevision}) => BlogDraft(
    userId: _draftOwnerId!,
    blogId: _target?.id,
    title: titleController.text,
    content: contentController.text,
    tags: List.of(selectedTags),
    categoryIds: _categoryTouched ? List.of(_selectedCategoryIds) : null,
    summary: _summaryForWrite,
    expectedRevision: _target == null
        ? null
        : (expectedRevision ?? _expectedRevision),
    updatedAt: DateTime.now(),
  );

  /// Only delete the exact locally saved snapshot that was published. A
  /// concurrent edit, another editor, or a clock adjustment must never make
  /// a later draft look old enough to delete.
  Future<void> _clearPublishedDraft() async {
    final snapshot = _publishedDraftSnapshot;
    if (snapshot == null || _editedDuringPublish) return;
    try {
      await _draftStore.discardIfUnchanged(snapshot);
    } catch (_) {
      // Best-effort cleanup: a leftover draft is safer than lost work.
    }
  }

  /// Writes the unsaved text to the local draft store, now.
  ///
  /// Answers whether the write succeeded: a backend switch waits for this
  /// and refuses to go on when it failed, rather than dropping the text.
  @override
  Future<bool> flushPendingBuffers() async {
    _autoSaveTimer?.cancel();
    if (_draftOwnerId == null || !_hasUnsavedEdits || _isBlankDraft()) {
      return true;
    }
    final draft = _currentDraft();
    try {
      await _draftStore.save(draft);
      _hasUnsavedEdits = false;
      return true;
    } catch (_) {
      // The write failed: the text is still only here, and the switch must
      // not happen.
      return false;
    }
  }

  /// Best-effort save when the page is disposed mid-edit. Must not touch
  /// [context] - the widget is already unmounted.
  void _flushDraftOnDispose() {
    if (_draftOwnerId == null || !_hasUnsavedEdits || _isBlankDraft()) return;
    // A disposed or invalidated editor may have an unconfirmed publish. Keep
    // its text unless a success listener already marked those edits published.
    final draft = _currentDraft();
    _hasUnsavedEdits = false;
    unawaited(
      Future.sync(() => _draftStore.save(draft)).then((_) {}, onError: (_) {}),
    );
  }

  Future<void> loadDraft() async {
    final requestVersion = _draftRequestVersion;
    try {
      final draft = await _draftStore.load(_target?.id, userId: _draftOwnerId!);
      if (!mounted || !_isCurrentEditor) return;
      if (draft == null) {
        // Nothing in this namespace - which is what a launch pointing at a
        // different backend looks like from the inside. Ask before assuming the
        // author simply has nothing to recover.
        await _offerDraftFromOtherBackend(requestVersion);
        return;
      }
      if (requestVersion != _draftRequestVersion ||
          draft.userId != _draftOwnerId ||
          draft.blogId != _target?.id) {
        return;
      }

      _recoveryNavigator = Navigator.of(context, rootNavigator: true);
      final choice = await showDraftRecoveryDialog(
        context,
        isOlderThanPublished:
            _target != null && _target.updatedAt.isAfter(draft.updatedAt),
        onRouteCreated: (route) => _recoveryRoute = route,
      );
      _recoveryRoute = null;
      if (!mounted ||
          !_isCurrentEditor ||
          requestVersion != _draftRequestVersion) {
        return;
      }

      if (choice == DraftRecoveryChoice.restore) {
        _applyDraft(draft);
        showSnackBar(context, context.l10n.draftRestored);
      } else if (choice == DraftRecoveryChoice.discard) {
        final deleted = await _draftStore.discardIfUnchanged(draft);
        if (mounted && _isCurrentEditor) {
          showSnackBar(
            context,
            deleted ? context.l10n.draftDiscarded : context.l10n.draftChanged,
          );
        }
      }
    } catch (_) {
      if (mounted && _isCurrentEditor) {
        showSnackBar(context, context.l10n.draftReadFailed);
      }
    } finally {
      if (_isCurrentEditor) {
        _draftsReady = true;
        if (_hasUnsavedEdits) _scheduleAutoSave();
      }
    }
  }

  /// Puts a draft's text into the editor. [_restoringDraft] keeps the listeners
  /// from reading this as an edit, which would schedule an auto-save that
  /// rewrites the row we just read (and, for a recovered copy, would make the
  /// author's next keystroke the only thing distinguishing the two).
  void _applyDraft(BlogDraft draft) {
    _restoringDraft = true;
    try {
      setState(() {
        titleController.text = draft.title;
        contentController.text = draft.content;
        selectedTags = List.from(draft.tags);
        // The draft's own base wins even when a newly loaded list row has
        // a revision. Adopting the latter would authorize stale text.
        if (_target != null) _expectedRevision = draft.expectedRevision;
        final draftCategoryIds = draft.categoryIds;
        if (draftCategoryIds != null) {
          _categoryTouched = true;
          _selectedCategoryIds = List.of(draftCategoryIds);
        }
        if (draft.summary case final String draftSummary) {
          summaryController.text = draftSummary;
        }
      });
    } finally {
      _restoringDraft = false;
    }
  }

  /// Offer to copy a draft that was written while the app pointed at another
  /// backend into this one.
  ///
  /// ADR 0002 scopes every draft query by namespace, and it must: rows are not
  /// interchangeable between scopes. But the isolation was never the point of
  /// the scoping, and a launch that changes `API_BASE_URL` used to leave the
  /// previous text on disk with no way back to it - not deleted, just
  /// unreachable, which reads the same to the author. So this offers a copy,
  /// and the offer keeps three promises: it never moves or deletes the other
  /// namespace's row, it never lands on top of unsaved edits, and a probe that
  /// fails stays quiet, because an orphaned draft is not an error to dismiss.
  ///
  /// Declining is therefore not a permanent answer - the next editor opening
  /// asks again. That is the cost of refusing to destroy anything here, and it
  /// is the cheaper half of the trade.
  Future<void> _offerDraftFromOtherBackend(int requestVersion) async {
    final ownerId = _draftOwnerId;
    if (ownerId == null) return;
    OtherBackendDraft? found;
    try {
      found = await _draftStore.newestDraftFromOtherBackend(
        _target?.id,
        userId: ownerId,
      );
    } catch (_) {
      return;
    }
    // One version counter covers both races here: an account switch invalidates
    // the editor, and the first keystroke bumps it (`_markEdited`), so "the
    // author started typing while we were asking" cannot reach the prompt.
    if (!mounted ||
        !_isCurrentEditor ||
        requestVersion != _draftRequestVersion ||
        found == null) {
      return;
    }
    final draft = found.draft;
    // Same discipline as `loadDraft`: text the store cannot attribute to this
    // account and article is not this editor's to apply.
    if (draft.userId != ownerId || draft.blogId != _target?.id) return;

    _recoveryNavigator = Navigator.of(context, rootNavigator: true);
    final choice = await showDraftRecoveryDialog(
      context,
      fromOtherBackend: found.backend,
      onRouteCreated: (route) => _recoveryRoute = route,
    );
    _recoveryRoute = null;
    if (!mounted ||
        !_isCurrentEditor ||
        requestVersion != _draftRequestVersion ||
        choice != DraftRecoveryChoice.restore) {
      return;
    }

    try {
      // `saveIfAbsent`, because an auto-save can have landed while the prompt
      // was up: the author's newer text is not this copy's to replace.
      final copied = await _draftStore.saveIfAbsent(draft);
      if (!mounted || !_isCurrentEditor) return;
      if (!copied) {
        showSnackBar(context, context.l10n.draftChanged);
        return;
      }
      _applyDraft(draft);
      showSnackBar(context, context.l10n.draftCopiedFromOtherBackend);
    } catch (_) {
      if (mounted && _isCurrentEditor) {
        showSnackBar(context, context.l10n.draftSaveFailed);
      }
    }
  }

  Future<void> saveDraft() async {
    if (!_isCurrentEditor) return;
    final version = ++_draftRequestVersion;
    // Take a snapshot before the first await: controllers may be edited or
    // disposed while the database transaction waits for its turn.
    final draft = _currentDraft();
    try {
      await _draftStore.save(draft);
      if (!mounted || !_isCurrentEditor) return;
      _hasUnsavedEdits = version != _draftRequestVersion;
      showSnackBar(context, context.l10n.draftSaved);
    } catch (_) {
      if (mounted && _isCurrentEditor) {
        showSnackBar(context, context.l10n.draftSaveFailed);
      }
    }
  }
}
