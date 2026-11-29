import 'dart:async';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/sources/local_article_store.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// The device's editor state: text, autosave, and recovery of a session that
/// ended without a save.
///
/// Autosave is a real write, not a memory snapshot: after [AppDurations
/// .editorAutoSave] of quiet typing the article row is updated, so closing the
/// app (or the process dying) never costs more than the last couple of
/// seconds. That is what makes airplane-mode writing and criterion B true.
///
/// Every write carries the editor's generation. A save that completes after the
/// author already switched article, or after a newer keystroke scheduled
/// another save, is discarded as a *write* but its failure is still reported if
/// it was the last one for that text - silently losing a storage error would be
/// worse than a stale "saved" label.
class LocalEditorCubit extends Cubit<LocalEditorState> {
  LocalEditorCubit({
    required this.store,
    ArticleSourceId source = ArticleSourceId.local,
    this.autoSaveDelay = AppDurations.editorAutoSave,
  }) : _source = source,
       super(LocalEditorState(source: source));

  final LocalArticleStore store;
  final ArticleSourceId _source;

  /// How long typing must pause before a save. Injectable so a test does not
  /// wait two seconds per assertion.
  final Duration autoSaveDelay;

  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

  /// Opens [articleId] for editing, or starts a new article when null.
  ///
  /// Loading a new article cancels the pending save of the previous one: the
  /// text belongs to the old id and writing it now would attach one article's
  /// text to another's row.
  Future<void> open(String? articleId) async {
    _timer?.cancel();
    _generation += 1;
    if (articleId == null) {
      emit(
        LocalEditorState(
          source: _source,
          title: '',
          body: '',
          isDraft: true,
          isNew: true,
          lastSavedAt: null,
        ),
      );
      return;
    }
    emit(
      LocalEditorState(
        source: _source,
        articleId: articleId,
        isLoading: true,
        isDraft: true,
      ),
    );
    final loaded = await store.read(articleId);
    if (isClosed) return;
    loaded.match(
      (failure) => emit(
        state.copyWith(
          isLoading: false,
          failure: failure,
          hasUnsavedChanges: false,
        ),
      ),
      (article) => emit(
        LocalEditorState(
          source: _source,
          articleId: articleId,
          title: article.title,
          body: article.body,
          summary: article.summary,
          tags: article.tags,
          folder: article.folder,
          isDraft: article.isDraft,
          lastSavedAt: article.updatedAt,
          savedTitle: article.title,
          savedBody: article.body,
        ),
      ),
    );
  }

  void titleChanged(String value) => _edited(title: value);

  void bodyChanged(String value) => _edited(body: value);

  void summaryChanged(String value) => _edited(summary: value);

  void folderChanged(String value) =>
      _edited(folder: value.replaceAll('\u0000', ''));

  void tagsChanged(List<String> tags) => _edited(
    tagsList: tags
        .map((tag) => tag.trim().replaceAll(',', ''))
        .where((tag) => tag.isNotEmpty)
        .toList(),
  );

  void statusChanged({required bool isDraft}) => _edited(isDraft: isDraft);

  void _edited({
    String? title,
    String? body,
    String? summary,
    String? folder,
    List<String>? tagsList,
    bool? isDraft,
  }) {
    emit(
      state.copyWith(
        title: title,
        body: body,
        summary: summary,
        folder: folder,
        tags: tagsList,
        isDraft: isDraft,
        hasUnsavedChanges: true,
        clearFailure: true,
      ),
    );
    _timer?.cancel();
    _timer = Timer(autoSaveDelay, () {
      // A pending autosave that the author has already asked to save explicitly
      // would be a duplicate write; flush() cancels the timer first.
      unawaited(save(isAuto: true));
    });
  }

  /// Writes the article now.
  ///
  /// A new article gets its id from this call; after it, [LocalEditorState
  /// .articleId] is set and later edits update the same row. [isAuto] marks the
  /// write as the timer's, which only changes the state label while it runs.
  Future<Article?> save({bool isAuto = false}) async {
    _timer?.cancel();
    if (state.isLoading) return null;
    if (state.title.trim().isEmpty) {
      if (!isAuto) {
        emit(
          state.copyWith(
            failure: const Failure(
              '标题不能为空',
              kind: FailureKind.validation,
              code: 'local.title_required',
            ),
          ),
        );
      }
      return null;
    }
    if (!isAuto && !state.hasUnsavedChanges && state.articleId != null) {
      return null;
    }
    final generation = ++_generation;
    emit(
      state.copyWith(isSaving: true, isAutoSaving: isAuto, clearFailure: true),
    );
    final draft = ArticleDraft(
      title: state.title.trim(),
      body: state.body,
      summary: state.summary.trim(),
      tags: state.tags,
      folder: state.folder.trim().isEmpty ? null : state.folder.trim(),
      isDraft: state.isDraft,
      contentFormat: ArticleContentFormat.markdown,
    );
    final existingId = state.articleId;
    final result = existingId == null
        ? await store.insert(draft: draft)
        : await store.save(id: existingId, draft: draft);
    if (_disposed) return null;
    final stale = generation != _generation;
    result.match(
      (failure) => emit(
        state.copyWith(
          isSaving: false,
          isAutoSaving: false,
          failure: failure,
          // The text is still unsaved; leaving the flag set is what makes the
          // page warn before it closes.
          hasUnsavedChanges: true,
        ),
      ),
      (article) {
        if (stale) {
          // A newer edit arrived while this write was in flight. The write did
          // land; the label must keep saying "unsaved" for the newer text.
          return;
        }
        emit(
          state.copyWith(
            articleId: article.ref.id,
            isSaving: false,
            isAutoSaving: false,
            hasUnsavedChanges: false,
            lastSavedAt: article.updatedAt,
            savedTitle: article.title,
            savedBody: article.body,
            isNew: false,
          ),
        );
      },
    );
    return result.getRight().toNullable();
  }

  /// Saves before the page closes. Returns false when the write failed, which
  /// the page uses to keep the sheet open instead of discarding text.
  Future<bool> flush() async {
    if (!state.hasUnsavedChanges) return true;
    await save();
    return !state.hasUnsavedChanges;
  }

  void discard() {
    _timer?.cancel();
    _generation += 1;
    emit(LocalEditorState(source: _source));
  }

  /// Deletes the article being edited. The caller must have confirmed first;
  /// this layer does not ask.
  Future<bool> delete() async {
    final id = state.articleId;
    if (id == null) return true;
    _timer?.cancel();
    final result = await store.delete(id);
    return result.match(
      (failure) {
        emit(state.copyWith(failure: failure));
        return false;
      },
      (_) {
        if (!_disposed) emit(LocalEditorState(source: _source));
        return true;
      },
    );
  }

  @override
  Future<void> close() async {
    _disposed = true;
    _timer?.cancel();
    return super.close();
  }
}

class LocalEditorState extends Equatable {
  const LocalEditorState({
    required this.source,
    this.articleId,
    this.title = '',
    this.body = '',
    this.summary = '',
    this.tags = const [],
    this.folder = '',
    this.isDraft = true,
    this.isNew = true,
    this.isLoading = false,
    this.isSaving = false,
    this.isAutoSaving = false,
    this.hasUnsavedChanges = false,
    this.lastSavedAt,
    this.savedTitle,
    this.savedBody,
    this.failure,
  });

  final ArticleSourceId source;

  /// The row this editor writes to; null until the first save of a new article.
  final String? articleId;
  final String title;
  final String body;
  final String summary;
  final List<String> tags;
  final String folder;
  final bool isDraft;
  final bool isNew;
  final bool isLoading;
  final bool isSaving;
  final bool isAutoSaving;
  final bool hasUnsavedChanges;
  final DateTime? lastSavedAt;

  /// The text as last written, used by [hasRecoverableEdit] to tell a real edit
  /// from a cursor move.
  final String? savedTitle;
  final String? savedBody;
  final Failure? failure;

  bool get isBusy => isLoading || isSaving;

  /// True when there is text that is not on disk yet: the "未保存" badge and the
  /// close confirmation both read this.
  bool get hasRecoverableEdit =>
      hasUnsavedChanges &&
      (savedTitle != title || savedBody != body || articleId == null);

  /// A save is only meaningful when there is a title; the button reflects that.
  bool get canSave => !isBusy && title.trim().isNotEmpty;

  LocalEditorState copyWith({
    String? articleId,
    String? title,
    String? body,
    String? summary,
    List<String>? tags,
    String? folder,
    bool? isDraft,
    bool? isNew,
    bool? isLoading,
    bool? isSaving,
    bool? isAutoSaving,
    bool? hasUnsavedChanges,
    DateTime? lastSavedAt,
    String? savedTitle,
    String? savedBody,
    Failure? failure,
    bool clearFailure = false,
  }) => LocalEditorState(
    source: source,
    articleId: articleId ?? this.articleId,
    title: title ?? this.title,
    body: body ?? this.body,
    summary: summary ?? this.summary,
    tags: tags ?? this.tags,
    folder: folder ?? this.folder,
    isDraft: isDraft ?? this.isDraft,
    isNew: isNew ?? this.isNew,
    isLoading: isLoading ?? this.isLoading,
    isSaving: isSaving ?? this.isSaving,
    isAutoSaving: isAutoSaving ?? this.isAutoSaving,
    hasUnsavedChanges: hasUnsavedChanges ?? this.hasUnsavedChanges,
    lastSavedAt: lastSavedAt ?? this.lastSavedAt,
    savedTitle: savedTitle ?? this.savedTitle,
    savedBody: savedBody ?? this.savedBody,
    failure: clearFailure ? null : (failure ?? this.failure),
  );

  @override
  List<Object?> get props => [
    source,
    articleId,
    title,
    body,
    summary,
    tags,
    folder,
    isDraft,
    isNew,
    isLoading,
    isSaving,
    isAutoSaving,
    hasUnsavedChanges,
    lastSavedAt,
    savedTitle,
    savedBody,
    failure,
  ];
}
