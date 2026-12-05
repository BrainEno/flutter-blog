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

/// What this editor is allowed to do with the new-draft slot (ADR 0011).
///
/// The axis is *knowledge*, not health: a write may only replace text the
/// editor has seen. 「The read came back empty」 and 「the read failed」 are
/// different answers, and only the first one licenses writing over the slot -
/// which is the whole reason a failed read is not treated as no draft.
enum LocalDraftSlotAccess {
  /// The slot has been read, so the editor knows what a write would replace.
  writable,

  /// Nothing is known about the slot: the read failed, or a write to it could
  /// not be confirmed. While it is in this state the editor writes nothing at
  /// all - not the slot, and not a row whose create would be asked to hand over
  /// a buffer nobody has seen. [LocalEditorCubit.retrySlotRead] is the way out.
  unknown,

  /// The slot holds a draft this editor did not write, and the text in its
  /// fields differs from it. The two cannot be merged into one text, so neither
  /// is written over: the slot keeps its draft for the next open, and the
  /// author's own text is protected by the row it becomes instead.
  elsewhere,
}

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
    this.slotAccess = LocalDraftSlotAccess.writable,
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

  /// Whether the new-draft slot may be written; see [LocalDraftSlotAccess].
  /// Only meaningful for an article that has no row yet.
  final LocalDraftSlotAccess slotAccess;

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
    LocalDraftSlotAccess? slotAccess,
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
    slotAccess: slotAccess ?? this.slotAccess,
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
    slotAccess,
  ];
}

/// Whether a row-less draft is now durable where it has to be. See
/// [LocalEditorCubit._keepNewDraft], the only thing that produces it.
enum _DraftKeep {
  /// The slot holds exactly the text that was handed to it, confirmed.
  kept,

  /// The slot was not this editor's to write - a row already holds the text, or
  /// the draft in the slot belongs to another draft's author. Nothing to keep,
  /// nothing refused.
  notNeeded,

  /// The slot could not be written or its write could not be confirmed. A row
  /// must not be created on top of this: that is the moment a draft disappears.
  blocked,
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
/// * **A slot nobody has read is a slot nothing is written to.** A failed read
///   (or a write that could not be confirmed) puts the editor in
///   [LocalDraftSlotAccess.unknown]: the author keeps typing, but neither the
///   slot nor a row is written, because a create would be asked to hand over a
///   buffer nobody has seen. [retrySlotRead] is the way out, and it reads only.
/// * **One save cycle is one text and one instant.** The slot write and the row
///   write take the same snapshot and the same clock reading, so the handover
///   inside the insert is exact and a draft is never recovered twice; and no
///   row is created until the slot write has reported the text as kept.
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

  /// True from the instant a slot write was refused until a read has been
  /// confirmed again. It exists so `failed` survives: a later cycle that is
  /// merely *held* (nothing attempted, so nothing newly failed) must not walk
  /// the report of a real write failure back to `unsaved`.
  bool _slotWriteFailed = false;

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
      await _readNewDraftSlot();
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
  /// **An unreadable slot is not an empty one.** A failed read used to open a
  /// blank editor and log at debug, which turned a storage hiccup into "your
  /// draft is gone" - and then the next autosave wrote over whatever the failed
  /// read could not see. A read that fails is now reported as what it is: a
  /// slot whose contents are unknown, with the editor refusing to write to it
  /// until somebody has read it. See [LocalDraftSlotAccess].
  Future<void> _readNewDraftSlot({bool afterTyping = false}) async {
    final buffered = await _repository.getAutosave(
      LocalArticleIds.newDraftSlot,
    );
    if (isClosed) return;
    final failure = buffered.fold<Failure?>((f) => f, (_) => null);
    if (failure != null) {
      AppLogger.error(
        'local editor: new-draft slot unread (${failure.code}); refusing to '
        'overwrite it until a read succeeds',
      );
      _set(
        state.copyWith(
          loading: false,
          status: LocalSaveStatus.failed,
          error: LocalEditorError.storage,
          slotAccess: LocalDraftSlotAccess.unknown,
        ),
      );
      return;
    }
    // From here the slot has been read, so a refused write is no longer the
    // last thing the editor knows about it.
    _slotWriteFailed = false;
    final buffer = buffered.fold<LocalAutosave?>((_) => null, (b) => b);
    if (buffer == null ||
        (buffer.title.trim().isEmpty && buffer.body.trim().isEmpty)) {
      _set(
        state.copyWith(
          loading: false,
          slotAccess: LocalDraftSlotAccess.writable,
          clearError: true,
        ),
      );
      return;
    }
    // Retrying after the author has typed is a different situation from opening:
    // now there are two drafts, the one in the slot and the one in front of the
    // author, and neither may be written over the other. So the slot keeps its
    // text - the row this editor creates is a new place, not the other draft's
    // place - and the screen says so instead of picking a winner.
    if (afterTyping &&
        (buffer.title != _latestTitle || buffer.body != _latestBody)) {
      _set(
        state.copyWith(
          loading: false,
          status: LocalSaveStatus.unsaved,
          // 「别处也有一份，你的内容保住了」正是这句话的意思，不必为它再造一句。
          error: LocalEditorError.conflict,
          slotAccess: LocalDraftSlotAccess.elsewhere,
        ),
      );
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
        slotAccess: LocalDraftSlotAccess.writable,
        clearError: true,
      ),
    );
  }

  /// Looks at the slot again after a read failed or a write went unconfirmed,
  /// which is the only way out of [LocalDraftSlotAccess.unknown].
  ///
  /// It reads and nothing else: a retry that also wrote would let the recovery
  /// path decide to overwrite the draft it is still trying to find out about.
  /// The author's own text stays in the fields either way, so a retry costs
  /// nothing and can be offered as many times as the storage needs one.
  Future<void> retrySlotRead() async {
    if (state.slotAccess == LocalDraftSlotAccess.writable) return;
    if (isClosed || state.articleId != null || _deleted) return;
    await _readNewDraftSlot(afterTyping: _dirty);
    // A retry is not only a look. Text typed while writes were held is still
    // owed its write, and now that the slot is known it can have one; without
    // this the author would have to press a key to unlock what they already
    // typed. `unknown` is left alone on purpose - a retry that failed again has
    // nothing to protect yet.
    if (_dirty && state.slotAccess != LocalDraftSlotAccess.unknown) {
      _scheduleSave();
    }
  }

  /// Records the author's latest text and schedules a save.
  void edit({required String title, required String body}) {
    if (_deleted || state.missing || state.loading) return;
    _latestTitle = title;
    _latestBody = body;
    _dirty = true;
    // Typing does not fix an unreadable slot, so it does not hide the message
    // about one either: `elsewhere` and `unknown` both outlive a keystroke.
    //
    // The state carries the text itself, not only the fact that it changed,
    // because the page seeds its fields from the state exactly once and a retry
    // re-arms that fill. A state still holding the empty read - while the
    // author's text lived only here - would then pour nothing into the fields,
    // the next keystroke would send that nothing back here, and an
    // 「unreadable」 would have become a lost draft through the side door.
    final slotUnknown = state.slotAccess != LocalDraftSlotAccess.writable;
    _set(
      state.copyWith(
        title: title,
        body: body,
        status: LocalSaveStatus.unsaved,
        clearError: !slotUnknown,
      ),
    );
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
    // No lead create while the slot is a mystery: it would hand over a buffer
    // nobody has read. The flag is left alone, so the keystroke that follows a
    // successful retry gets the row - nothing the author typed is lost, only
    // deferred until the storage can be trusted again.
    if (state.slotAccess == LocalDraftSlotAccess.unknown) return;
    _leadCreateDone = true;
    final run = _queue.then((_) async {
      if (_deleted || state.articleId != null) return;
      final id = _pendingId ??= _newId();
      final now = _now();
      // One snapshot, one clock reading, two writers. The text as it stands
      // when this run starts - not as it was on the first keystroke - goes to
      // the slot *and* to the row, which is what makes the handover inside the
      // insert exact: the row holds byte-for-byte what the slot held, so
      // dropping the slot cannot cost anything. Buffering one text and creating
      // another is how a create that lands leaves the slot holding text the row
      // already took over, and how the next open offers the same draft twice.
      final title = _latestTitle;
      final body = _latestBody;
      // Durable first, then the row. The order is the whole point: a create
      // that never lands - a full disk, a handle that will not open, a process
      // killed in this instant - used to leave nothing to come back to.
      final kept = await _keepNewDraft(now: now, title: title, body: body);
      if (isClosed || _deleted) return;
      if (kept == _DraftKeep.blocked) {
        // Nothing is protected, so nothing goes to a write that may also fail.
        return;
      }
      final created = await _repository.create(
        LocalArticle(
          id: id,
          title: title,
          body: body,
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
      _set(
        state.copyWith(
          articleId: id,
          // The row is the durable place from here on, slot rules included.
          slotAccess: LocalDraftSlotAccess.writable,
        ),
      );
    });
    // Nothing is left to report this to: no author awaits a leading create, and
    // the debounced save owns any retry. So an error that escapes the Either -
    // a port that threw instead of folding, which is the one way this text can
    // be lost without a word - is put in the log rather than dropped.
    _queue = run.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        AppLogger.error(
          'local editor: the first create of a new article threw',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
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
  /// system. Only the buffer is written, never the article row, so a late
  /// completion cannot overwrite anything the author did next; after the cubit
  /// is closed the write still goes, and the state update that comes with a
  /// failure is simply skipped.
  ///
  /// A failure here is reported, not swallowed, and not merely logged at debug:
  /// this is the one path with no later save to notice anything, and text that
  /// did not reach the disk is the app's news to tell, not a diagnostic.
  /// [AppLogger.error] is the level it gets, which is also what the diagnostics
  /// buffer keeps for support. And when the cubit outlives the page - a
  /// backgrounding that never tore anything down - the state says `failed`,
  /// because nothing that failed may be read as a save that succeeded.
  Future<void> bufferOnExit() async {
    if (_deleted || !_dirty || state.missing) return;
    // An article that never got its row writes to the slot instead of giving
    // up, which is the case this method exists for: a teardown is exactly the
    // moment there is no later save to report anything.
    final id = state.articleId;
    if (id == null) {
      final kept = await _keepNewDraft(
        now: _now(),
        title: _latestTitle,
        body: _latestBody,
      );
      if (kept == _DraftKeep.blocked) {
        // Text that never reached a row is leaving with this page, and there is
        // no later save left to notice. The log is the only record the draft
        // still has, so it is not a debug line: 「静默丢弃」 starts as a line that
        // only the writer of the code can read.
        AppLogger.error(
          'local editor: a draft with no row is being left behind unwritten',
        );
      }
      return;
    }
    final result = await _repository.putAutosave(
      LocalAutosave(
        articleId: id,
        title: _latestTitle,
        body: _latestBody,
        baseRevision: _revision,
        savedAt: _now(),
      ),
    );
    result.fold<void>((failure) {
      AppLogger.error(
        'local editor: unsaved buffer not kept (${failure.code})',
        error: failure,
      );
      if (!isClosed) {
        _set(
          state.copyWith(
            status: LocalSaveStatus.failed,
            error: _errorOf(failure),
          ),
        );
      }
    }, (_) {});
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
    _set(
      state.copyWith(
        status: LocalSaveStatus.saving,
        clearError: state.slotAccess == LocalDraftSlotAccess.writable,
      ),
    );

    final id = state.articleId;
    if (id == null) {
      if (title.trim().isEmpty && body.trim().isEmpty) {
        // Nothing worth keeping: an untouched new article is not written. The
        // slot is told the same thing, which is how a draft the author emptied
        // on purpose stops being offered back on the next open.
        final cleared = await _keepNewDraft(
          now: now,
          title: title,
          body: body,
          blank: true,
        );
        if (isClosed) return;
        if (cleared == _DraftKeep.blocked) {
          _holdWrites();
          return;
        }
        _dirty = false;
        _set(state.copyWith(status: LocalSaveStatus.idle));
        return;
      }
      final kept = await _keepNewDraft(now: now, title: title, body: body);
      if (isClosed) return;
      if (kept == _DraftKeep.blocked) {
        _holdWrites();
        return;
      }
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
      _set(
        state.copyWith(
          articleId: newId,
          slotAccess: LocalDraftSlotAccess.writable,
        ),
      );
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

  /// Keeps [title]/[body] in the device slot for an article that has no row yet.
  ///
  /// Stops the moment a row exists, because from then on the article itself is
  /// the durable place and the slot has been handed over (the store drops it in
  /// the insert's transaction). It also stops while the slot is
  /// [LocalDraftSlotAccess.elsewhere]: that text belongs to another draft, and
  /// this editor's callers all have somewhere else to put theirs.
  ///
  /// The result of the write is looked at, and it decides what the caller may
  /// do next: only [_DraftKeep.kept] means the text is on disk, which is what
  /// a create is allowed to be built on. A write that failed leaves the slot
  /// [LocalDraftSlotAccess.unknown] - after a write nobody confirmed, the editor
  /// does not know what the slot holds either way, which is the same position a
  /// failed read leaves it in - and says so through the state as well as the
  /// log, because "the buffer is not there" is a fact about the author's text.
  Future<_DraftKeep> _keepNewDraft({
    required DateTime now,
    required String title,
    required String body,
    bool blank = false,
  }) async {
    if (state.articleId != null) return _DraftKeep.notNeeded;
    switch (state.slotAccess) {
      case LocalDraftSlotAccess.elsewhere:
        return _DraftKeep.notNeeded;
      case LocalDraftSlotAccess.unknown:
        return _DraftKeep.blocked;
      case LocalDraftSlotAccess.writable:
        break;
    }
    final result = await _repository.putAutosave(
      LocalAutosave(
        articleId: LocalArticleIds.newDraftSlot,
        title: blank ? '' : title,
        body: blank ? '' : body,
        baseRevision: 0,
        savedAt: now,
      ),
    );
    final failure = result.fold<Failure?>((f) => f, (_) => null);
    if (failure == null) return _DraftKeep.kept;
    _slotWriteFailed = true;
    AppLogger.error(
      'local editor: new-draft slot not kept (${failure.code}); nothing will '
      'be written to it until a read succeeds',
      error: failure,
    );
    _set(
      state.copyWith(
        status: LocalSaveStatus.failed,
        error: _errorOf(failure),
        slotAccess: LocalDraftSlotAccess.unknown,
      ),
    );
    return _DraftKeep.blocked;
  }

  /// Ends a save cycle that the slot is holding up, and does one thing: nothing
  /// may sit on `saving` for a write that will not be attempted. The text stays
  /// dirty, so a retry still owes it a try.
  ///
  /// It steps aside when a write already reported itself. `_keepNewDraft` puts
  /// `failed` on the state when the slot refused the text, and a refusal to
  /// *attempt* anything must not walk that report back to `unsaved`: the
  /// author's last write really did fail, and that is the news.
  void _holdWrites() {
    if (state.status != LocalSaveStatus.saving) return;
    _set(
      state.copyWith(
        status: _slotWriteFailed
            ? LocalSaveStatus.failed
            : LocalSaveStatus.unsaved,
        error: LocalEditorError.storage,
        slotAccess: LocalDraftSlotAccess.unknown,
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
      final kept = await _keepNewDraft(
        now: _now(),
        title: _latestTitle,
        body: _latestBody,
        blank: true,
      );
      if (isClosed) return false;
      if (kept == _DraftKeep.blocked) {
        // The text is still in the slot, so the article is not gone and the
        // next open will hand it back. Reporting a delete that did not happen
        // would be worse than the failure the author can retry.
        _deleted = false;
        return false;
      }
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
