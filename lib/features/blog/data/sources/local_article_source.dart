import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// The device as a content source.
///
/// It is the floor of the app: always [ArticleSourceAvailability.ready], never
/// asks for an account, never opens a socket, and works in airplane mode. A
/// failure here is storage (the disk is full, the file is corrupt), and it is
/// reported as such instead of being disguised as a network problem.
///
/// It is also the only store that keeps Markdown as its source of truth, which
/// is why the editor can always save into it even when a remote source is
/// unreachable or unauthorized.
class LocalArticleSource implements ArticleSource {
  LocalArticleSource(this.store);

  final SqliteLocalArticleStore store;

  @override
  ArticleSourceId get id => ArticleSourceId.local;

  @override
  ArticleSourceCapabilities get capabilities => ArticleSourceCapabilities.local;

  /// Always ready. There is nothing to authorize, and reporting a problem here
  /// would mean the device itself is unavailable - which the list call would
  /// then report honestly.
  @override
  Future<ArticleSourceStatus> status() async => const ArticleSourceStatus(
    source: ArticleSourceId.local,
    availability: ArticleSourceAvailability.ready,
    capabilities: ArticleSourceCapabilities.local,
  );

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) =>
      store.list(query: query);

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) => store.read(ref.id);

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) =>
      store.create(draft);

  /// A local update has no revision to condition on: the only writer is this
  /// device's editor, and its autosave is already serialized by the store.
  /// [ArticleUpdate.expectedRevision] is therefore ignored - documented here
  /// rather than silently.
  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) => store.save(
    id: update.ref.id,
    draft: update.draft,
    updatedAt: DateTime.now().toUtc(),
  );

  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) => store.delete(ref.id);

  /// Re-reads the row. Nothing remote exists to refresh from, so this answers
  /// with the current stored state - which is exactly what a caller checking
  /// "did it change" needs.
  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) =>
      store.read(ref.id);

  Future<Either<Failure, List<String>>> folders() => store.folders();
}
