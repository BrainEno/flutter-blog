import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// The device's own article store, as the rest of the app may use it.
///
/// This exists for two reasons, and neither is a formality:
///
/// * **layering.** Publishing and the library talk to the device *directly*,
///   not through `ArticleSource`: the local adapter is one of the things they
///   operate on, and a publish reads its own output back. That makes them
///   domain services, and a domain service may not import a `data/` class -
///   `scripts/tests/test_platform_configs.py` enforces it. The port keeps the
///   dependency pointing inward.
/// * **a named seam.** The SQLite implementation is the only one today, so
///   this is not speculative abstraction; it is the boundary that says "these
///   are the only operations the device's store promises", which is what the
///   conflict check and the publish link actually need.
///
/// Implementations must serialize writes (see
/// `docs/unified-content-sources.md` §4): an autosave that finishes after a
/// delete must not resurrect the row.
abstract interface class LocalArticleStore {
  /// Stores a new article and returns it, links included.
  Future<Either<Failure, Article>> create(ArticleDraft draft);

  /// Updates the article [id] from [draft].
  Future<Either<Failure, Article>> save({
    required String id,
    required ArticleDraft draft,
    DateTime? updatedAt,
  });

  /// Reads one article by its device id.
  Future<Either<Failure, Article>> read(String id);

  /// The device's articles, filtered and bounded by [query].
  Future<Either<Failure, ArticlePage>> list({
    ArticleQuery query,
    int maxLimit,
  });

  /// The distinct folders the device's articles use, for the filter menu.
  Future<Either<Failure, List<String>>> folders();

  /// Deletes the article [id]. Irreversible, and the page confirms first.
  Future<Either<Failure, bool>> delete(String id);

  /// Stores an article that came from another store under a fresh device id.
  ///
  /// [remote] becomes the publication link, so publishing it again updates
  /// that remote article instead of creating a duplicate.
  Future<Either<Failure, Article>> insertImported({
    required String title,
    required String body,
    String summary,
    List<String> tags,
    String folder,
    bool isDraft,
    ArticleContentFormat contentFormat,
    ContentLoss contentLoss,
    ArticleRemoteLink? remote,
    ArticleSyncState sync,
  });

  /// Records where [localId] was published and when.
  Future<Either<Failure, Unit>> recordPublication({
    required String localId,
    required ArticleRemoteLink remote,
    required ArticleSyncState sync,
    ContentLoss contentLoss,
    required DateTime publishedAt,
  });

  /// The publication of [localId] in [target], or null when it was never
  /// published there.
  Future<ArticleRemoteLink?> publication(
    String localId,
    ArticleSourceId target,
  );

  /// When [localId] was last published to [target], as epoch microseconds, or
  /// 0 when it never was. Used to tell "edited after the last publish" from
  /// "unchanged since".
  Future<int> lastPublishedMicros(String localId, ArticleSourceId target);

  /// The device's article that [remoteId] in [target] was published from.
  Future<Article?> findByRemote(ArticleSourceId target, String remoteId);
}
