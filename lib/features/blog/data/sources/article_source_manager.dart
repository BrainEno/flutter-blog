import 'dart:async';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/domain/sources/article_sources.dart';
import 'package:fpdart/fpdart.dart';

/// The app's one place that knows which source is active and what each can do.
///
/// What it guarantees, because the acceptance criteria are about exactly this:
///
/// * **switching is cheap and non-destructive.** It writes one row
///   (`content_source_choice`) and swaps which adapter [active] returns. It
///   never deletes rows, never signs anybody out and never asks another source
///   for a token. Switching to Local while no-wave's token is dead costs no
///   network call at all;
/// * **a source's failure stays its own.** [status] is asked per source, and
///   an exception from one adapter becomes an `unavailable` status for that
///   source instead of an error for the app;
/// * **the choice is remembered but not trusted blindly.** A row naming a
///   source this build cannot construct reads as `local`, which always exists.
class ArticleSourceManager implements ArticleSources {
  ArticleSourceManager({
    required this.database,
    required Map<ArticleSourceId, ArticleSource> sources,
    ArticleSourceId defaultSource = ArticleSourceId.local,
  }) : _sources = Map.unmodifiable(sources),
       _defaultSource = _sources.containsKey(defaultSource)
           ? defaultSource
           : ArticleSourceId.local;

  final AppDatabase database;
  final Map<ArticleSourceId, ArticleSource> _sources;
  final ArticleSourceId _defaultSource;

  ArticleSourceId _active = ArticleSourceId.local;
  final StreamController<ArticleSourceId> _changes =
      StreamController<ArticleSourceId>.broadcast();

  /// Every source this build can construct, in a fixed display order: the
  /// device first because it needs nothing, then the two remote stores.
  List<ArticleSourceId> get available => [
    for (final id in const [
      ArticleSourceId.local,
      ArticleSourceId.nowave,
      ArticleSourceId.notion,
    ])
      if (_sources.containsKey(id)) id,
  ];

  ArticleSourceId get activeId => _active;

  ArticleSource get active => _sources[_active]!;

  ArticleSource source(ArticleSourceId id) => _sources[id]!;

  bool has(ArticleSourceId id) => _sources.containsKey(id);

  ArticleSourceCapabilities capabilitiesOf(ArticleSourceId id) =>
      _sources[id]?.capabilities ?? ArticleSourceCapabilities.local;

  /// Changes the active source and remembers it.
  ///
  /// Returns the previous source so a caller can announce the change. Throws
  /// only when [id] is not constructible in this build, which a caller can
  /// check with [has] first; every other outcome is a success.
  Future<Either<Failure, ArticleSourceId>> select(ArticleSourceId id) async {
    if (!_sources.containsKey(id)) {
      return left(
        Failure(
          '此版本不支持该内容来源',
          kind: FailureKind.validation,
          code: 'source.unavailable',
        ),
      );
    }
    final previous = _active;
    if (previous == id) return right(previous);
    try {
      await database.writeContentSourceChoice(id.wireName);
    } on Object catch (error) {
      return left(Failure.storage(cause: error));
    }
    _active = id;
    if (!_changes.isClosed) _changes.add(id);
    return right(previous);
  }

  /// Asks every source for its status, without letting one failure hide the
  /// others. A source that throws is reported [ArticleSourceAvailability
  /// .unavailable] with a display-safe detail.
  Future<List<ArticleSourceStatus>> statuses() async {
    final results = <ArticleSourceStatus>[];
    for (final id in available) {
      final source = _sources[id]!;
      try {
        results.add(
          await source.status().timeout(AppDurations.sourceStatusTimeout),
        );
      } on Object catch (error) {
        results.add(
          ArticleSourceStatus(
            source: id,
            availability: ArticleSourceAvailability.unavailable,
            capabilities: source.capabilities,
            detail: error.runtimeType.toString(),
          ),
        );
      }
    }
    return results;
  }

  Future<ArticleSourceStatus> statusOf(ArticleSourceId id) async {
    final all = await statuses();
    for (final status in all) {
      if (status.source == id) return status;
    }
    return ArticleSourceStatus(
      source: id,
      availability: ArticleSourceAvailability.unavailable,
      capabilities: capabilitiesOf(id),
    );
  }

  bool _restored = false;

  /// Restores the remembered source exactly once. Safe to call from any page's
  /// first load: the second call is a no-op, so a page cannot reset the source
  /// an author just chose.
  Future<void> ensureRestored() async {
    if (_restored) return;
    _restored = true;
    await restore();
  }

  /// Restores the remembered source. Called once during boot, after the
  /// database is open; an unknown row is ignored rather than treated as an
  /// error.
  Future<void> restore() async {
    try {
      final raw = await database.readContentSourceChoice();
      final parsed = ArticleSourceId.tryParse(raw);
      if (parsed != null && _sources.containsKey(parsed)) {
        _active = parsed;
        return;
      }
    } on Object {
      // A corrupt preference must not stop the app; the default is usable.
    }
    _active = _defaultSource;
  }

  Stream<ArticleSourceId> get changes => _changes.stream;

  Future<void> dispose() => _changes.close();
}
