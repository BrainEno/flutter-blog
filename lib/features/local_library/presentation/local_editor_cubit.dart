import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/utils/app_logger.dart';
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
///   left by a crash is restored on the next open, if it still applies. A
///   buffer that no longer applies - typed against a revision that has moved
///   on - is kept and reported, never written over and never silently dropped.
/// * **A new article's first characters are durable before it has a row.** It
///   gets that row on the first keystroke, before the debounce elapses, and the
///   window in front of it is covered by [LocalArticleIds.newDraftSlot]: every
///   unsaved change to a never-created article is written there first, so a
///   refused create, a kill, or a relaunch into a different launch shape (ADR
///   0009) costs nothing the author typed. Opening a new article reads the slot
///   back and says so. Leaving the page the usual way flushes; a page torn
///   down without one still keeps its text through [bufferOnExit].
/// * **Delete wins.** After [deleteArticle], queued and scheduled saves do
///   nothing, and the repository refuses to revive the row.
class LocalEditorCubit extends Cubit<LocalEditorState> {
  LocalEditorCubit({
    required LocalArticleRepository repository,
    required String? articleId,
    required Duration debounce,
    DateTime Function() now = DateTime.now,
    String Function()? newId,
  }) : _repository = repository,
       _debounce = debounce,
       _now = now,
       _newId = newId ?? _defaultNewId,
       super(LocalEditorState(articleId: articleId));

  final LocalArticleRepository _repository;
  final Duration _debounce;
  final DateTime Function() _now;
  final String Function() _newId;

  /// The last row the repository confirmed (or read). Null for a new article
  /// that has not been written yet.
  LocalArticle? _base;
  int _revision = 0;
  String _latestTitle = '';
  String _latestBody = '';
  bool _dirty = false;
  bool _deleted = false;

  /// The id handed to a brand-new article the moment the author starts typing.
  /// Kept apart from `state.articleId` so the page still knows the article has
  /// no saved row yet until the create actually lands.
  String? _pendingId;

  /// One leading-edge create per editor session, whether it succeeded or not:
  /// after a failure the debounced save owns the retry, so a broken database
  /// must not turn every keystroke into another write attempt.
  bool _leadCreateDone = false;
  Timer? _timer;
  Future<void> _queue = Future<void>.value();

  static String _defaultNewId() =>
      LocalArticleIds.fromRandomHex(const Uuid().v4().replaceAll('-', ''));

  /// Reads the article and restores a pending buffer if one still applies.
  Future<void> load() async {
    final id = state.articleId;
    if (id == null) {
      await _loadNewDraft();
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
    _base = article;
    _revision = article.revision;
    _latestTitle = article.title;
    _latestBody = article.body;

    var title = article.title;
    var body = article.body;
    var recovered = false;
    final buffered = await _repository.getAutosave(id);
    if (isClosed) return;
    final buffer = buffered.fold<LocalAutosave?>((_) => null, (b) => b);
    if (buffer != null &&
        buffer.baseRevision == article.revision &&
        (buffer.title != article.title || buffer.body != article.body)) {
      title = buffer.title;
      body = buffer.body;
      _latestTitle = title;
      _latestBody = body;
      _dirty = true;
      recovered = true;
    }
    final staleBuffer =
        buffer != null && !recovered && buffer.baseRevision != article.revision;
    _set(
      state.copyWith(
        loading: false,
        title: title,
        body: body,
        recovered: recovered,
        status: recovered ? LocalSaveStatus.unsaved : LocalSaveStatus.saved,
        // A buffer typed against a revision that is no longer current cannot be
        // told apart from text someone else replaced, so it is not written over
        // the row and not deleted either - it is named. Silence here used to
        // mean the author found an old buffer gone on their next open.
        error: staleBuffer ? LocalEditorError.conflict : null,
        clearError: !staleBuffer,
      ),
    );
    if (recovered) _scheduleSave();
  }

  /// Opens a brand-new article: no row to read, so the only thing it can have
  /// is the device slot's text.
  ///
  /// The text goes into the fields and is called what it is - unsaved, restored
  /// - and nothing is written yet, because opening a screen is not the author's
  /// decision to have an article. An author who opens the new-article screen,
  /// reads their draft back, and decides against it must not find a row in the
  /// library. The draft becomes an article on the next keystroke, which is the
  /// same rule the untouched editor already follows.
  ///
  /// A slot read that fails is reported as nothing being there, because that is
  /// what the author can still do about it: the fields open empty and typing
  /// writes the slot again. The failure itself goes to the log, since a storage
  /// error is a diagnosis and not a sentence about their text.
  Future<void> _loadNewDraft() async {
    final buffered = await _repository.getAutosave(
      LocalArticleIds.newDraftSlot,
    );
    if (isClosed) return;
    final failure = buffered.fold<Failure?>((f) => f, (_) => null);
    if (failure != null) {
      AppLogger.debug(
        'local editor: new-draft slot unread (${failure.code}); opening blank',
      );
      _set(state.copyWith(loading: false));
      return;
    }
    final buffer = buffered.fold<LocalAutosave?>((_) => null, (b) => b);
    if (buffer == null ||
        (buffer.title.trim().isEmpty && buffer.body.trim().isEmpty)) {
      _set(state.copyWith(loading: false));
      return;
    }
    // `_dirty` stays false on purpose, and it is the difference between a
    // recovery and a resurrection: the row this text becomes has to be the
    // author's decision, not the screen's. A resumed draft therefore saves on
    // the next keystroke like any other new article, and an author who reads it
    // and leaves finds it waiting in the slot again - not duplicated in the
    // library.
    _latestTitle = buffer.title;
    _latestBody = buffer.body;
    _set(
      state.copyWith(
        loading: false,
        title: buffer.title,
        body: buffer.body,
        recovered: true,
        status: LocalSaveStatus.unsaved,
      ),
    );
  }

  /// Records the author's latest text and schedules a save.
  void edit({required String title, required String body}) {
    if (_deleted || state.missing || state.loading) return;
    _latestTitle = title;
    _latestBody = body;
    _dirty = true;
    _set(state.copyWith(status: LocalSaveStatus.unsaved, clearError: true));
    _leadCreate();
    _scheduleSave();
  }

  /// Gives a brand-new article a row on the first keystroke.
  ///
  /// The autosave buffer is keyed by an existing article, so before the first
  /// write there is nothing a buffer can attach to: without this, text typed
  /// into a new article lived only in memory, and a crash - or a save that
  /// fails - cost the whole article. The debounced commit still follows with
  /// the latest text, so a burst of typing stays one update per save cycle.
  void _leadCreate() {
    if (_leadCreateDone || state.articleId != null) return;
    if (_latestTitle.trim().isEmpty && _latestBody.trim().isEmpty) return;
    _leadCreateDone = true;
    final run = _queue.then((_) async {
      if (_deleted || state.articleId != null) return;
      final id = _pendingId ??= _newId();
      final now = _now();
      // Durable first, then the row. The order is the whole point: a create
      // that never lands - a full disk, a handle that will not open, a process
      // killed in this instant - used to leave nothing to come back to.
      await _keepNewDraft(now: now);
      if (isClosed || _deleted) return;
      // The text as it stands when this run starts, not as it was on the first
      // keystroke: typing that happened while the queue was busy is written too,
      // so the row is never left holding a strictly older draft than the buffer.
      final created = await _repository.create(
        LocalArticle(
          id: id,
          title: _latestTitle,
          body: _latestBody,
          createdAt: now,
          updatedAt: now,
        ),
      );
      if (isClosed || _deleted) return;
      final failure = created.fold<Failure?>((f) => f, (_) => null);
      if (failure != null) {
        // The article is not on disk yet; say so instead of showing `saved`.
        _fail(failure);
        return;
      }
      _base = created.fold<LocalArticle?>((_) => null, (a) => a);
      _revision = _base?.revision ?? 0;
      _set(state.copyWith(articleId: id));
    });
    _queue = run.then<void>((_) {}, onError: (_) {});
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

  /// Best-effort durable copy of the pending text for a teardown that never
  /// reached [flush] - a router replacing the page, a view discarded by the
  /// system. Only the buffer is written, never the article row, and no state is
  /// emitted, so it is safe (and pointless to await) after the cubit is closed.
  ///
  /// A failure here is logged rather than shown: the page is going away and
  /// there is no author to read a banner. The text is still in the article row
  /// if any save succeeded, and the next open restores this buffer if it did
  /// not.
  Future<void> bufferOnExit() async {
    if (_deleted || !_dirty || state.missing) return;
    // An article that never got its row writes to the slot instead of giving
    // up, which is the case this method exists for: a teardown is exactly the
    // moment there is no later save to report anything.
    final id = state.articleId ?? LocalArticleIds.newDraftSlot;
    final result = await _repository.putAutosave(
      LocalAutosave(
        articleId: id,
        title: _latestTitle,
        body: _latestBody,
        baseRevision: _revision,
        savedAt: _now(),
      ),
    );
    result.fold<void>(
      (failure) => AppLogger.debug(
        'local editor: unsaved buffer not kept (${failure.code})',
      ),
      (_) {},
    );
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
    if (_deleted || state.missing || state.loading || !_dirty) return;
    final title = _latestTitle;
    final body = _latestBody;
    final now = _now();
    _set(state.copyWith(status: LocalSaveStatus.saving, clearError: true));

    final id = state.articleId;
    if (id == null) {
      if (title.trim().isEmpty && body.trim().isEmpty) {
        // Nothing worth keeping: an untouched new article is not written. The
        // slot is told the same thing, which is how a draft the author emptied
        // on purpose stops being offered back on the next open.
        await _keepNewDraft(now: now, blank: true);
        if (isClosed) return;
        _dirty = false;
        _set(state.copyWith(status: LocalSaveStatus.idle));
        return;
      }
      await _keepNewDraft(now: now);
      if (isClosed) return;
      final newId = _pendingId ??= _newId();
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

      // `now` is the timestamp this cycle gave its own buffer, so the clear
      // covers exactly the text that is now in the row. A buffer written later
      // belongs to somebody else - it stays, and the next open offers it back.
      final committed = await _repository.commit(
        base.copyWith(title: title, body: body, updatedAt: now),
        expectedRevision: _revision,
        absorbsAutosaveSavedAtOrBefore: now,
      );
      if (isClosed) return;
      final failure = committed.fold<Failure?>((f) => f, (_) => null);
      if (failure != null) {
        _fail(failure);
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

  /// Keeps the text of an article that has no row yet in the device slot.
  ///
  /// It stops the moment a row exists, because from then on the article itself
  /// is the durable place and the slot has been handed over (the store drops it
  /// in the insert's transaction). Failures are not reported here: the callers
  /// are a keystroke and a teardown, and neither has an author left to read a
  /// banner - the save path reports on its own.
  Future<void> _keepNewDraft({
    required DateTime now,
    bool blank = false,
  }) async {
    if (state.articleId != null) return;
    await _repository.putAutosave(
      LocalAutosave(
        articleId: LocalArticleIds.newDraftSlot,
        title: blank ? '' : _latestTitle,
        body: blank ? '' : _latestBody,
        baseRevision: 0,
        savedAt: now,
      ),
    );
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
    if (id == null) {
      // The delete button is offered for a brand-new article too, and there the
      // only thing to remove is the slot's copy. Leaving it behind would mean
      // an author who chose 「删除」 finds the same text waiting on the next
      // open - a refusal to obey the one instruction that was unambiguous.
      await _keepNewDraft(now: _now(), blank: true);
      if (isClosed) return false;
    } else {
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
    return super.close();
  }
}
