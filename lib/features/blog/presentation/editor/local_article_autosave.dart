import 'dart:async';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/utils/search_debounce.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:belog/features/blog/presentation/editor/auto_save_banner.dart';
import 'package:flutter/foundation.dart';

/// Builds the text to save, stamped with the revision the write must match.
///
/// The editor owns the controllers; this controller owns when and how a
/// snapshot reaches the database. Keeping them apart is what lets the ordering
/// rules below be tested without pumping a widget tree.
typedef LocalArticleEditBuilder =
    LocalArticleEdit Function(int? expectedRevision);

/// Debounced, serialized, refusal-aware autosave for one local article.
///
/// Three properties the editor depends on, none of which a UI flag can give:
///
/// * **Coalescing.** A keystroke never writes. The edit is saved one quiet
///   moment later, and a save that was already in flight is followed by exactly
///   one more save covering everything typed since - so storage ends up with
///   the last thing the author typed, never a mid-typing snapshot.
/// * **Truth.** [status] reports `saved` only after the repository answered
///   with the row it now holds. A failed write says `failed`.
/// * **Retreat.** When the row is gone (deleted elsewhere) or has moved on, the
///   store refuses the write and this controller stops trying: a resurrected
///   article and an overwritten newer one are both worse than a visible
///   failure. [refused] tells the page to say so instead of retrying.
class LocalArticleAutosave extends ChangeNotifier {
  LocalArticleAutosave({
    required LocalArticleRepository repository,
    required LocalArticleEditBuilder buildEdit,
    Duration delay = AppDurations.editorAutoSave,
  }) : _repository = repository,
       _buildEdit = buildEdit,
       _debounce = SearchDebounce(delay: delay);

  final LocalArticleRepository _repository;
  final LocalArticleEditBuilder _buildEdit;
  final SearchDebounce _debounce;

  AutoSaveStatus _status = AutoSaveStatus.idle;
  LocalArticle? _saved;
  bool _dirty = false;
  bool _refused = false;
  bool _running = false;
  bool _again = false;
  int _version = 0;

  /// What to show in the status line.
  AutoSaveStatus get status => _status;

  /// The row as the database last confirmed it, or null while nothing of this
  /// article has been stored. Its id and revision drive every later write.
  LocalArticle? get saved => _saved;

  /// Whether typed text has not reached storage yet.
  bool get hasUnsavedEdits => _dirty;

  /// Whether storage refused this article, so no further autosave is scheduled.
  bool get refused => _refused;

  /// Whether storage holds exactly what the author is looking at.
  bool get isSynced => _saved != null && !_dirty;

  /// Starts watching an existing article, or a blank one when [article] is
  /// null. The status resets, because carrying `saved` across would claim the
  /// newly opened article was already stored.
  void adopt(LocalArticle? article) {
    _saved = article;
    _dirty = false;
    _refused = false;
    _again = false;
    _version = 0;
    _setStatus(AutoSaveStatus.idle);
  }

  /// Called for every change of the text. Schedules the save; writes nothing.
  void edited() {
    _version++;
    _dirty = true;
    if (_refused) return;
    _debounce(() => unawaited(saveNow()));
  }

  /// Saves now - what the explicit action calls, and what the debounce
  /// eventually reaches.
  ///
  /// Re-entrant by design: a call while a write is in flight marks another
  /// round instead of racing it, which is the whole difference between an
  /// autosave and two concurrent ones.
  Future<void> saveNow() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        final edit = _snapshot();
        if (edit == null) return;
        final covered = _version;
        _setStatus(AutoSaveStatus.saving);
        final result = await _repository.save(edit);
        result.fold<void>(
          (failure) {
            _dirty = true;
            if (failure.cause is LocalArticleSaveConflict) _refused = true;
            _setStatus(AutoSaveStatus.failed);
          },
          (article) {
            _saved = article;
            _dirty = covered != _version;
            if (!_dirty) _setStatus(AutoSaveStatus.saved);
          },
        );
      } while (_again && !_refused);
    } finally {
      _running = false;
    }
  }

  /// Runs before the page goes away: a pending debounce is folded into one
  /// final write and the caller awaits it, so "back" cannot drop the last
  /// sentence typed.
  Future<void> flushBeforeExit() {
    _debounce.cancel();
    if (!_dirty || _refused) return Future<void>.value();
    return saveNow();
  }

  /// Best-effort write when the widget is already being disposed - the case
  /// [flushBeforeExit] cannot cover (a system back gesture, a route removed
  /// from underneath). Must not touch `BuildContext`, and must not assume the
  /// controllers are still alive: reading a disposed controller throws, and a
  /// throw here would surface as an unhandled async error rather than as the
  /// lost keystroke it is. Call it before disposing the controllers.
  void flushAfterExit() {
    _debounce.cancel();
    if (!_dirty || _refused) return;
    _dirty = false;
    final edit = _snapshot();
    if (edit == null) return;
    unawaited(_repository.save(edit));
  }

  /// Takes the snapshot, or null when the editor is gone. Both the debounced
  /// path and the disposal path run here, so neither can raise out of a timer.
  LocalArticleEdit? _snapshot() {
    try {
      return _buildEdit(_saved?.revision);
    } catch (_) {
      return null;
    }
  }

  void _setStatus(AutoSaveStatus next) {
    if (_status == next) return;
    _status = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _debounce.dispose();
    super.dispose();
  }
}
