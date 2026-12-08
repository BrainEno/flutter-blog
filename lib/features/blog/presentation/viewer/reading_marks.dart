import 'dart:async';

import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:flutter/foundation.dart';

/// The reading history as the article lists see it: how far the signed-in
/// reader got with each article they opened, so a row in the feed, a search
/// result or a saved article can say "42% read" or "Finished".
///
/// It is the app's [ReadingHistoryStore]: every write the reader, the
/// history page and sign-out make passes through here on its way to
/// [_history], so a mark changes the moment the position is saved, with no
/// polling and no second query per row. On an account change it drops the
/// old reader's marks at once and reads the new reader's most recent
/// history (the same bounded page the history page shows).
///
/// The account it follows is the device's own copy of the identity, not the
/// origin's - see [DeviceIdentity]. The marks are device-local and outlive
/// the origin they were written against (ADR 0012), so the half that keeps
/// them cannot be the half a runtime backend switch throws away.
///
/// Marks are a courtesy: a failed read leaves the lists unmarked, never
/// broken. Listeners hear only changes a list would show - a position that
/// moves within the same whole percentage is silent - so the rows under an
/// open article do not rebuild on every scroll.
class ReadingMarks extends ChangeNotifier
    implements ReadingHistoryStore, UnattributedHistoryMaintenance {
  ReadingMarks(this._history, {required DeviceIdentity identity}) {
    _identity = identity;
    _identity.addListener(_follow);
    _follow();
  }

  final ReadingHistoryStore _history;

  /// Whose marks this holds, as the *device* knows it.
  ///
  /// Not the origin's cubit: the marks are device-local and outlive the
  /// origin (ADR 0012), and a cubit that a runtime backend switch disposes
  /// would leave the marks following a closed stream. The device's own copy
  /// of the account is what survives the switch - and it is cleared when the
  /// origin goes, so the marks of an account the new origin does not know
  /// are dropped with it.
  late final DeviceIdentity _identity;

  /// Whose marks [_progress] holds; null for a guest, who has no history.
  String? _userId;

  /// Bumped on every account change, so a slow read for the previous
  /// account cannot land in the new one's marks.
  int _generation = 0;

  /// The marks, keyed by the article's identity.
  ///
  /// The key is the source and the id, not the bare id: a device article and
  /// a remote article may carry the same string, and one reader's position in
  /// the first says nothing about the second (ADR 0003's identity rule).
  final Map<String, double> _progress = {};
  bool _disposed = false;

  /// How far the signed-in reader got with [blogId] in [source], from 0 to 1;
  /// null when they never opened it (or no one is signed in).
  double? progressFor(
    String blogId, {
    ContentSourceId source = ContentSourceId.nowave,
  }) => _progress[_key(source, blogId)];

  /// The storage key of one article's mark.
  static String _key(ContentSourceId source, String blogId) =>
      '${source.wireName}:$blogId';

  void _follow() {
    final userId = _identity.userId;
    if (userId == _userId) return;
    _userId = userId;
    final generation = ++_generation;
    if (_progress.isNotEmpty) {
      _progress.clear();
      notifyListeners();
    }
    if (userId != null) unawaited(_load(userId, generation));
  }

  Future<void> _load(String userId, int generation) async {
    final List<ReadingHistoryEntry> entries;
    try {
      entries = await _history.list(userId: userId);
    } catch (_) {
      // The history page reports its own failures; here the lists simply
      // stay unmarked.
      return;
    }
    if (_disposed || generation != _generation) return;
    var changed = false;
    for (final entry in entries) {
      final progress = entry.progress;
      final key = _key(entry.source, entry.blogId);
      // A position saved while this read was in flight is newer.
      if (progress == null || _progress.containsKey(key)) continue;
      _progress[key] = progress;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void _mark(
    String userId,
    String blogId,
    double? progress,
    ContentSourceId source,
  ) {
    if (_disposed || userId != _userId) return;
    final key = _key(source, blogId);
    final before = _progress[key];
    if (progress == null) {
      _progress.remove(key);
    } else {
      _progress[key] = progress;
    }
    if (!_sameMark(before, progress)) notifyListeners();
  }

  /// Whether a list would show [a] and [b] the same way.
  static bool _sameMark(double? a, double? b) {
    final stage = ReadingProgress.stageOf(a);
    if (stage != ReadingProgress.stageOf(b)) return false;
    if (stage != ReadingStage.partway) return true;
    return (a! * 100).round() == (b! * 100).round();
  }

  @override
  Future<void> record({required String userId, required Blog blog}) =>
      _history.record(userId: userId, blog: blog);

  @override
  Future<List<ReadingHistoryEntry>> list({
    required String userId,
    int limit = AppLimits.readingHistoryPageSize,
  }) => _history.list(userId: userId, limit: limit);

  @override
  Future<void> saveProgress({
    required String userId,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    await _history.saveProgress(
      userId: userId,
      blogId: blogId,
      progress: progress,
      source: source,
    );
    _mark(userId, blogId, progress, source);
  }

  @override
  Future<double?> progressOf({
    required String userId,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) => _history.progressOf(
    userId: userId,
    blogId: blogId,
    source: source,
  );

  @override
  Future<void> remove({
    required String userId,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    await _history.remove(userId: userId, blogId: blogId, source: source);
    _mark(userId, blogId, null, source);
  }

  @override
  Future<void> clear({required String userId}) async {
    await _history.clear(userId: userId);
    if (_disposed || userId != _userId || _progress.isEmpty) return;
    _progress.clear();
    notifyListeners();
  }

  @override
  Future<bool> hasUnattributedHistory() async => switch (_history) {
    final UnattributedHistoryMaintenance history =>
      await history.hasUnattributedHistory(),
    _ => false,
  };

  @override
  Future<void> clearUnattributedHistory() async {
    if (_history case final UnattributedHistoryMaintenance history) {
      await history.clearUnattributedHistory();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _identity.removeListener(_follow);
    super.dispose();
  }
}
