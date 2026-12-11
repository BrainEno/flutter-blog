import 'dart:async';

import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:flutter/foundation.dart';

/// The reading history as the article lists see it: how far the reader got
/// with each article they opened, so a row in the feed, a search result or a
/// saved article can say "42% read" or "Finished".
///
/// It is the app's [ReadingHistoryStore]: every write the reader, the
/// history page and sign-out make passes through here on its way to
/// [_history], so a mark changes the moment the position is saved, with no
/// polling and no second query per row. On an account change it drops the
/// old reader's marks at once and reads the new reader's most recent
/// history (the same bounded page the history page shows).
///
/// The audience it follows is the device's own copy of the identity, not the
/// origin's - see [DeviceIdentity]. The marks are device-local and outlive
/// the origin they were written against (ADR 0012), so the half that keeps
/// them cannot be the half a runtime backend switch throws away.
///
/// The audience is the account when one is signed in and the device when
/// none is (see [ReadingAudience]): a reader who is not signed in still
/// read something, and the marks of those reads are the device's. Which
/// rows exist is the source's decision - it says so with its
/// `guestReadingHistory` capability.
///
/// The marks follow the *source* as well as the account: a switch to
/// another source files the rows under another namespace, so the marks of
/// the source that was left must not answer for the source that is now
/// being read.
///
/// Marks are a courtesy: a failed read leaves the lists unmarked, never
/// broken. Listeners hear only changes a list would show - a position that
/// moves within the same whole percentage is silent - so the rows under an
/// open article do not rebuild on every scroll.
class ReadingMarks extends ChangeNotifier
    implements ReadingHistoryStore, UnattributedHistoryMaintenance {
  ReadingMarks(
    this._history, {
    required DeviceIdentity identity,
    required ContentSourceRegistry sources,
  }) {
    _identity = identity;
    _identity.addListener(_follow);
    _sources = sources;
    _sources.activeSourceChanges.addListener(_follow);
    _follow();
  }

  final ReadingHistoryStore _history;

  /// The sources this launch holds, and which one is active.
  ///
  /// The registry is the app's answer to "which source is this", and it is
  /// the only one: the marks belong to the source that is being read, and a
  /// source that keeps no history for this reader has no marks at all.
  late final ContentSourceRegistry _sources;

  /// Whose marks this holds, as the *device* knows it.
  ///
  /// Not the origin's cubit: the marks are device-local and outlive the
  /// origin (ADR 0012), and a cubit that a runtime backend switch disposes
  /// would leave the marks following a closed stream. The device's own copy
  /// of the account is what survives the switch - and it is cleared when the
  /// origin goes, so the marks of an account the new origin does not know
  /// are dropped with it.
  late final DeviceIdentity _identity;

  /// Whose marks [_progress] holds.
  ///
  /// The account that is signed in, or the device itself when nobody is.
  /// A guest has no account, but a guest's reads are still the device's -
  /// and a source that keeps a history for readers who are not signed in
  /// files them under the device's audience.
  ///
  /// Null means there is no history to hold: the source keeps none, or it
  /// keeps none for a reader who is not signed in.
  ReadingAudience? _audience;

  /// The namespace the rows below were read from.
  ///
  /// The namespace, not the source id: a backend switch changes the origin
  /// the rows are filed under without changing which source they belong to,
  /// and the marks of the old origin's rows must not answer for the new
  /// one's.
  String? _namespace;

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
    final source = _sources.activeSource;
    final namespace = source.namespace;
    final audience = _audienceFor(_identity.userId, source.capabilities);
    if (audience == _audience && namespace == _namespace) return;
    _audience = audience;
    _namespace = namespace;
    final generation = ++_generation;
    if (_progress.isNotEmpty) {
      _progress.clear();
      notifyListeners();
    }
    // A source that keeps no history for this reader has no rows to read:
    // the lists stay unmarked, which is the honest answer rather than rows
    // nobody can be shown again.
    if (audience == null) return;
    unawaited(_load(audience, source.id, generation));
  }

  /// The audience the device's own copy of the account names.
  ///
  /// The account when one is signed in, the device otherwise. The device's
  /// audience is not empty - it is where the reads of a reader who is not
  /// signed in go - but it is only *written* by a source that says it keeps
  /// a history for such a reader.
  ///
  /// Null means "no history at all": the source keeps none, or it keeps
  /// none for a reader who is not signed in. A guest's read then belongs
  /// nowhere, and the marks stay empty.
  static ReadingAudience? _audienceFor(
    String? userId,
    ContentSourceCapabilities capabilities,
  ) {
    if (!capabilities.readingHistory) return null;
    if (userId == null || userId.isEmpty) {
      return capabilities.guestReadingHistory ? ReadingAudience.device : null;
    }
    return ReadingAudience.account(userId);
  }

  Future<void> _load(
    ReadingAudience audience,
    ContentSourceId source,
    int generation,
  ) async {
    final List<ReadingHistoryEntry> entries;
    try {
      entries = await _history.list(audience: audience);
    } catch (_) {
      // The history page reports its own failures; here the lists simply
      // stay unmarked.
      return;
    }
    if (_disposed || generation != _generation) return;
    var changed = false;
    for (final entry in entries) {
      // The history holds every source's rows for the audience; keep only
      // the ones the source that is being read actually owns (ADR 0003's
      // identity rule). A row written for another source must not mark this
      // source's lists.
      if (entry.source != source) continue;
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
    ReadingAudience audience,
    String blogId,
    double? progress,
    ContentSourceId source,
  ) {
    if (_disposed || audience != _audience) return;
    // Only the source that is being read marks the lists the reader sees:
    // a position saved for another source belongs to that source's rows,
    // and must not surface here just because the same id is shared.
    if (source != _sources.activeSource.id) return;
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
  Future<void> record({
    required ReadingAudience audience,
    required Blog blog,
  }) => _history.record(audience: audience, blog: blog);

  @override
  Future<List<ReadingHistoryEntry>> list({
    required ReadingAudience audience,
    int limit = AppLimits.readingHistoryPageSize,
  }) => _history.list(audience: audience, limit: limit);

  @override
  Future<void> saveProgress({
    required ReadingAudience audience,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    await _history.saveProgress(
      audience: audience,
      blogId: blogId,
      progress: progress,
      source: source,
    );
    _mark(audience, blogId, progress, source);
  }

  @override
  Future<double?> progressOf({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) => _history.progressOf(audience: audience, blogId: blogId, source: source);

  @override
  Future<void> remove({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    await _history.remove(audience: audience, blogId: blogId, source: source);
    _mark(audience, blogId, null, source);
  }

  @override
  Future<void> clear({required ReadingAudience audience}) async {
    await _history.clear(audience: audience);
    if (_disposed || audience != _audience || _progress.isEmpty) return;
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
    _sources.activeSourceChanges.removeListener(_follow);
    super.dispose();
  }
}
