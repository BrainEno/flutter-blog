import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

/// What the save indicator shows. `failed` means the last write did not
/// land; the text is still in the editor and the next edit or leave retries.
enum LocalSaveStatus { idle, unsaved, saving, saved, failed }

/// The reason a save or load failed, mapped from the repository's stable
/// failure codes. The page turns it into an ARB message.
enum LocalEditorError { conflict, notFound, storage }

class LocalEditorState extends Equatable {
  const LocalEditorState({
    this.loading = true,
    this.articleId,
    this.title = '',
    this.body = '',
    this.status = LocalSaveStatus.idle,
    this.error,
    this.recovered = false,
    this.missing = false,
    this.deleted = false,
    this.savedAsCopy = false,
    this.detached = false,
    this.openElsewhere = false,
  });

  final bool loading;
  final String? articleId;

  /// The text the editor starts from. Only meaningful once [loading] is false.
  final String title;
  final String body;
  final LocalSaveStatus status;
  final LocalEditorError? error;

  /// True when an unsaved buffer from before the last close was restored.
  final bool recovered;

  /// True when the article id does not exist (deleted elsewhere).
  final bool missing;
  final bool deleted;

  /// True when text the author typed was kept as a separate article instead
  /// of being written over this one (a stale buffer, or a conflict).
  final bool savedAsCopy;

  /// True when this editor no longer writes its article: the author's text
  /// went to a copy, and the original must be reopened to edit again.
  final bool detached;

  /// True when another editor in this app already writes the article, so
  /// this one shows it read-only.
  final bool openElsewhere;

  LocalEditorState copyWith({
    bool? loading,
    String? articleId,
    String? title,
    String? body,
    LocalSaveStatus? status,
    LocalEditorError? error,
    bool clearError = false,
    bool? recovered,
    bool? missing,
    bool? deleted,
    bool? savedAsCopy,
    bool? detached,
    bool? openElsewhere,
  }) => LocalEditorState(
    loading: loading ?? this.loading,
    articleId: articleId ?? this.articleId,
    title: title ?? this.title,
    body: body ?? this.body,
    status: status ?? this.status,
    error: clearError ? null : (error ?? this.error),
    recovered: recovered ?? this.recovered,
    missing: missing ?? this.missing,
    deleted: deleted ?? this.deleted,
    savedAsCopy: savedAsCopy ?? this.savedAsCopy,
    detached: detached ?? this.detached,
    openElsewhere: openElsewhere ?? this.openElsewhere,
  );

  @override
  List<Object?> get props => [
    loading,
    articleId,
    title,
    body,
    status,
    error,
    recovered,
    missing,
    deleted,
    savedAsCopy,
    detached,
    openElsewhere,
  ];
}

/// The article editor's state machine: autosave, recovery and delete.
///
/// Guarantees (tested in `local_editor_cubit_test.dart`):
///
/// * **Debounce.** An edit schedules one save after [debounce]; a burst of
///   keystrokes is one write.
/// * **Serial writes.** Saves run one at a time on a queue. Each run takes the
///   *latest* text when it starts, so an older run can never write over newer
///   text, and two writes never race for the same row.
/// * **Optimistic concurrency.** A save names the revision it read; a second
///   writer that saved first yields `conflict`, and nothing is overwritten.
/// * **Honest status.** `saved` is shown only after the repository confirmed
///   the write. A failure shows `failed` and keeps the text dirty.
/// * **Recovery.** Each debounced save first keeps the text as an autosave
///   buffer; a successful save clears it in the same transaction. A buffer
///   left by a crash is restored on the next open, if it still applies.
/// * **Delete wins.** After [deleteArticle], queued and scheduled saves do
///   nothing, and the repository refuses to revive the row.
class LocalEditorCubit extends Cubit<LocalEditorState> {
  LocalEditorCubit({
    required LocalArticleRepository repository,
    required String? articleId,
    required Duration debounce,
    DateTime Function() now = DateTime.now,
    String Function()? newId,
    String Function(String title)? copyTitleOf,
  }) : _repository = repository,
       _debounce = debounce,
       _now = now,
       _newId = newId ?? _defaultNewId,
       _copyTitleOf = copyTitleOf ?? _defaultCopyTitle,
       super(LocalEditorState(articleId: articleId));

  final LocalArticleRepository _repository;
  final Duration _debounce;
  final DateTime Function() _now;
  final String Function() _newId;
  final String Function(String title) _copyTitleOf;

  /// The last row the repository confirmed (or read). Null for a new article
  /// that has not been written yet.
  LocalArticle? _base;
  int _revision = 0;
  String _latestTitle = '';
  String _latestBody = '';
  bool _dirty = false;
  bool _deleted = false;

  /// Set for good once the author's text has been moved to a copy: this
  /// editor then writes nothing to its article.
  bool _detached = false;

  /// The article this editor holds the single-writer lease for, if any.
  String? _leasedId;
  Timer? _timer;
  Future<void> _queue = Future<void>.value();

  static String _defaultNewId() =>
      LocalArticleIds.fromRandomHex(const Uuid().v4().replaceAll('-', ''));

  static String _defaultCopyTitle(String title) => '$title (copy)';

  /// Reads the article and restores a pending buffer if one still applies.
  Future<void> load() async {
    final id = state.articleId;
    if (id == null) {
      _set(state.copyWith(loading: false));
      return;
    }
    final result = await _repository.get(id);
    if (isClosed) return;
    final failure = result.fold<Failure?>((f) => f, (_) => null);
    if (failure != null) {
      _set(
        state.copyWith(
          loading: false,
          status: LocalSaveStatus.failed,
          error: _errorOf(failure),
        ),
      );
      return;
    }
    final article = result.fold<LocalArticle?>((_) => null, (a) => a);
    if (article == null) {
      _set(state.copyWith(loading: false, missing: true));
      return;
    }
    if (!_repository.tryLeaseArticle(id)) {
      // Another editor already writes this article. Two writers would race
      // for one autosave buffer, so this one only shows the article.
      _detached = true;
      _set(
        state.copyWith(
          loading: false,
          title: article.title,
          body: article.body,
          detached: true,
          openElsewhere: true,
        ),
      );
      return;
    }
    _leasedId = id;
    _base = article;
    _revision = article.revision;
    _latestTitle = article.title;
    _latestBody = article.body;

    var title = article.title;
    var body = article.body;
    var recovered = false;
    var savedAsCopy = false;
    var copyFailed = false;
    final buffered = await _repository.getAutosave(id);
    if (isClosed) return;
    final buffer = buffered.fold<LocalAutosave?>((_) => null, (b) => b);
    if (buffer != null &&
        (buffer.title != article.title || buffer.body != article.body)) {
      if (buffer.baseRevision == article.revision) {
        title = buffer.title;
        body = buffer.body;
        _latestTitle = title;
        _latestBody = body;
        _dirty = true;
        recovered = true;
      } else {
        // Typed against an older revision: the article has moved on, so
        // restoring the buffer would write over newer text. Keep the buffer's
        // text as a copy and open the article as it is now.
        savedAsCopy = await _keepAsCopy(
          id,
          copyTitle: buffer.title,
          copyBody: buffer.body,
          bufferTitle: buffer.title,
          bufferBody: buffer.body,
        );
        if (isClosed) return;
        copyFailed = !savedAsCopy;
      }
    }
    _set(
      state.copyWith(
        loading: false,
        title: title,
        body: body,
        recovered: recovered,
        savedAsCopy: savedAsCopy,
        status: recovered
            ? LocalSaveStatus.unsaved
            : copyFailed
            ? LocalSaveStatus.failed
            : LocalSaveStatus.saved,
        error: copyFailed ? LocalEditorError.storage : null,
      ),
    );
    if (recovered) _scheduleSave();
  }

  /// Records the author's latest text and schedules a save.
  void edit({required String title, required String body}) {
    if (_deleted || _detached || state.missing || state.loading) return;
    _latestTitle = title;
    _latestBody = body;
    _dirty = true;
    _set(state.copyWith(status: LocalSaveStatus.unsaved, clearError: true));
    _scheduleSave();
  }

  void _scheduleSave() {
    _timer?.cancel();
    _timer = Timer(_debounce, () => unawaited(save()));
  }

  /// Runs one save after everything already queued. Resolves when this run
  /// has finished, whether or not it wrote anything.
  Future<void> save() {
    _timer?.cancel();
    _timer = null;
    final run = _queue.then((_) => _saveOnce());
    _queue = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Saves any pending text and reports whether everything is on disk. The
  /// page leaves only when this returns true, so a failed write keeps the
  /// author in front of their text.
  Future<bool> flush() async {
    if (_timer != null || _dirty) {
      await save();
    } else {
      await _queue;
    }
    return !_dirty && state.status != LocalSaveStatus.failed;
  }

  Future<void> _saveOnce() async {
    if (_deleted || _detached || state.missing || state.loading || !_dirty) {
      return;
    }
    final title = _latestTitle;
    final body = _latestBody;
    final now = _now();
    _set(state.copyWith(status: LocalSaveStatus.saving, clearError: true));

    final id = state.articleId;
    if (id == null) {
      if (title.trim().isEmpty && body.trim().isEmpty) {
        // Nothing worth keeping: an untouched new article is not written.
        _dirty = false;
        _set(state.copyWith(status: LocalSaveStatus.idle));
        return;
      }
      final newId = _newId();
      final created = await _repository.create(
        LocalArticle(
          id: newId,
          title: title,
          body: body,
          createdAt: now,
          updatedAt: now,
        ),
      );
      if (isClosed) return;
      final failure = created.fold<Failure?>((f) => f, (_) => null);
      if (failure != null) {
        _fail(failure);
        return;
      }
      _base = created.fold<LocalArticle?>((_) => null, (a) => a);
      _revision = _base?.revision ?? 0;
      _set(state.copyWith(articleId: newId));
    } else {
      final base = _base;
      if (base == null) {
        _fail(const Failure('Local article has not been loaded'));
        return;
      }
      final buffered = await _repository.putAutosave(
        LocalAutosave(
          articleId: id,
          title: title,
          body: body,
          baseRevision: _revision,
          savedAt: now,
        ),
      );
      if (isClosed) return;
      final bufferFailure = buffered.fold<Failure?>((f) => f, (_) => null);
      if (bufferFailure != null) {
        _fail(bufferFailure);
        return;
      }

      final committed = await _repository.commit(
        base.copyWith(title: title, body: body, updatedAt: now),
        expectedRevision: _revision,
      );
      if (isClosed) return;
      final failure = committed.fold<Failure?>((f) => f, (_) => null);
      if (failure != null) {
        if (failure.code == LocalArticleFailureCodes.conflict) {
          await _detachToCopy(id, bufferTitle: title, bufferBody: body);
        } else {
          _fail(failure);
        }
        return;
      }
      _base = committed.fold<LocalArticle?>((_) => null, (a) => a);
      _revision = _base?.revision ?? _revision;
    }

    if (_deleted) return;
    if (title == _latestTitle && body == _latestBody) {
      _dirty = false;
      _set(state.copyWith(status: LocalSaveStatus.saved));
    } else {
      // The author kept typing while this write was in flight. Its text is
      // on disk, the newer text is still pending.
      _set(state.copyWith(status: LocalSaveStatus.unsaved));
      _scheduleSave();
    }
  }

  /// Another writer saved first. Nothing is overwritten: the pending text
  /// becomes a copy, and this editor stops writing to the article.
  Future<void> _detachToCopy(
    String id, {
    required String bufferTitle,
    required String bufferBody,
  }) async {
    _detached = true;
    _timer?.cancel();
    _timer = null;
    // Freeze first, so the copy holds exactly what was pending when the
    // conflict was seen; typing after this point is refused by `edit`.
    _set(state.copyWith(status: LocalSaveStatus.saving, detached: true));
    final kept = await _keepAsCopy(
      id,
      copyTitle: _latestTitle,
      copyBody: _latestBody,
      bufferTitle: bufferTitle,
      bufferBody: bufferBody,
    );
    if (isClosed) return;
    if (kept) {
      _dirty = false;
      _set(
        state.copyWith(
          status: LocalSaveStatus.idle,
          savedAsCopy: true,
          clearError: true,
        ),
      );
    } else {
      // The copy was not stored: unfreeze, so the text can be saved again.
      _detached = false;
      _set(
        state.copyWith(
          status: LocalSaveStatus.failed,
          detached: false,
          error: LocalEditorError.storage,
        ),
      );
    }
  }

  /// Stores [copyTitle]/[copyBody] as a new article, then drops the buffer
  /// that holds [bufferTitle]/[bufferBody] (the text the buffer was written
  /// with, which can be older than the copy). The original is never written
  /// here. If the copy is stored but the buffer cannot be dropped, the next
  /// open makes one more copy: a duplicate, never a loss.
  Future<bool> _keepAsCopy(
    String id, {
    required String copyTitle,
    required String copyBody,
    required String bufferTitle,
    required String bufferBody,
  }) async {
    final now = _now();
    final created = await _repository.create(
      LocalArticle(
        id: _newId(),
        title: _copyTitleOf(copyTitle),
        body: copyBody,
        createdAt: now,
        updatedAt: now,
      ),
    );
    if (created.fold<Failure?>((f) => f, (_) => null) != null) return false;
    final discarded = await _repository.discardAutosave(
      id,
      title: bufferTitle,
      body: bufferBody,
    );
    return discarded.isRight();
  }

  void _fail(Failure failure) {
    if (isClosed) return;
    _set(
      state.copyWith(status: LocalSaveStatus.failed, error: _errorOf(failure)),
    );
  }

  /// Deletes the article. Waits for a write already in progress, then makes
  /// every later save a no-op. Returns false (and keeps the article) when
  /// the delete itself fails.
  Future<bool> deleteArticle() async {
    _deleted = true;
    _timer?.cancel();
    _timer = null;
    await _queue;
    final id = state.articleId;
    if (id != null) {
      final result = await _repository.delete(id);
      if (isClosed) return false;
      final failure = result.fold<Failure?>((f) => f, (_) => null);
      if (failure != null) {
        // A failed delete is not a failed save: the text is untouched and the
        // page tells the author the article was not removed.
        _deleted = false;
        return false;
      }
    }
    _dirty = false;
    _set(state.copyWith(deleted: true, status: LocalSaveStatus.idle));
    return true;
  }

  static LocalEditorError _errorOf(Failure failure) => switch (failure.code) {
    LocalArticleFailureCodes.conflict => LocalEditorError.conflict,
    LocalArticleFailureCodes.notFound => LocalEditorError.notFound,
    _ => LocalEditorError.storage,
  };

  void _set(LocalEditorState next) {
    if (!isClosed) emit(next);
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _timer = null;
    final leased = _leasedId;
    if (leased != null) {
      _leasedId = null;
      _repository.releaseArticle(leased);
    }
    return super.close();
  }
}
