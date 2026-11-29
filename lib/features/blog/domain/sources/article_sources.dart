import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// What the rest of the app may ask about the available content sources.
///
/// `ArticleSourceManager` (in `data/`) is the implementation. The interface
/// lives here because a domain service - publishing, the sync check, a cubit -
/// needs to ask "which sources does this build have?" without importing the
/// concrete manager from the data layer. Only the operations those callers
/// use are declared; adding one here is a deliberate widening of the domain's
/// knowledge of sources.
abstract interface class ArticleSources {
  /// Every source this build can construct, in fixed display order.
  List<ArticleSourceId> get available;

  /// The source the author is using now.
  ArticleSourceId get activeId;

  /// The currently active source.
  ArticleSource get active;

  /// The source [id]. Callers check [has] first.
  ArticleSource source(ArticleSourceId id);

  /// Whether this build can construct [id] at all.
  bool has(ArticleSourceId id);

  /// What [id] can do. Falls back to the device's capabilities for a source
  /// this build cannot construct, so a caller never has to special-case it.
  ArticleSourceCapabilities capabilitiesOf(ArticleSourceId id);

  /// Makes [id] active and remembers the choice, returning the previous one
  /// so a caller can announce the change. Fails only when [id] is not
  /// constructible in this build, which a caller can check with [has] first.
  Future<Either<Failure, ArticleSourceId>> select(ArticleSourceId id);

  /// Asks each source for its status, isolating a failure to that source.
  Future<List<ArticleSourceStatus>> statuses();

  /// The status of one source, derived from [statuses].
  Future<ArticleSourceStatus> statusOf(ArticleSourceId id);

  /// Applies a remembered choice (or the default) once per boot.
  Future<void> ensureRestored();

  /// Re-reads the remembered choice. Called once during boot, after the
  /// database is open; an unknown row is ignored rather than treated as an
  /// error.
  Future<void> restore();

  /// Notifies when the author switches source.
  Stream<ArticleSourceId> get changes;
}
