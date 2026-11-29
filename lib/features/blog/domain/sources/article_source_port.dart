import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:equatable/equatable.dart';
import 'package:fpdart/fpdart.dart';

/// Whether one store can be used right now.
///
/// Status is asked, never inferred from "the last call failed": Local is
/// always ready, Notion without a token is [needsAuthorization] rather than an
/// error, and no-wave without a session is [needsAuthorization] too. A source
/// that is not ready is not a broken app - it is a tab with a sign-in step.
enum ArticleSourceAvailability {
  /// Calls may be attempted.
  ready,

  /// The store is reachable in principle but this app has no credential for
  /// it yet (no Notion token, no no-wave session). The UI offers the sign-in.
  needsAuthorization,

  /// The credential exists but the store rejected it (revoked integration,
  /// expired session). Distinct from [needsAuthorization] because the fix is
  /// "sign in again", not "sign in".
  rejected,

  /// The store exists but cannot be used at all in this build (no base URL
  /// configured for no-wave).
  unavailable,
}

/// A store's current status plus what it can do.
class ArticleSourceStatus extends Equatable {
  const ArticleSourceStatus({
    required this.source,
    required this.availability,
    required this.capabilities,
    this.accountLabel,
    this.detail,
  });

  final ArticleSourceId source;
  final ArticleSourceAvailability availability;
  final ArticleSourceCapabilities capabilities;

  /// Who the store says is acting (a no-wave user id, a Notion workspace
  /// name, or null for the device). Shown next to the source name so a reader
  /// can tell "Notion: Studio" from "Notion: Personal".
  final String? accountLabel;

  /// One sentence for diagnostics, already display-safe. Null when there is
  /// nothing to add.
  final String? detail;

  bool get isReady => availability == ArticleSourceAvailability.ready;

  @override
  List<Object?> get props => [
    source,
    availability,
    capabilities,
    accountLabel,
    detail,
  ];
}

/// A list request every store understands.
class ArticleQuery extends Equatable {
  const ArticleQuery({
    this.search = '',
    this.tag,
    this.folder,
    this.includeDrafts = true,
    this.limit = 50,
    this.cursor,
  });

  /// Free text matched against title, summary, body and tags by the store
  /// itself. Empty means "everything".
  final String search;

  /// Only articles carrying this tag.
  final String? tag;

  /// Only articles in this folder (local store; remote stores treat their
  /// database/draft state as the only grouping and ignore it).
  final String? folder;

  /// Whether drafts should be included. The author's own list shows them;
  /// a public list never asks for them.
  final bool includeDrafts;

  /// The most items to return. Stores may return fewer.
  final int limit;

  /// An opaque continuation token from a previous page. Stores never
  /// interpret each other's cursors.
  final String? cursor;

  @override
  List<Object?> get props => [
    search,
    tag,
    folder,
    includeDrafts,
    limit,
    cursor,
  ];
}

/// One page of articles from one store.
class ArticlePage extends Equatable {
  const ArticlePage({
    required this.items,
    this.nextCursor,
    this.isComplete = true,
  });

  static const empty = ArticlePage(items: []);

  final List<Article> items;

  /// Null when this is the last page.
  final String? nextCursor;

  /// False when the store could not promise the page covers everything that
  /// matches (Notion's row limit, a capped local read). The UI says so rather
  /// than implying "that is all".
  final bool isComplete;

  bool get hasMore => nextCursor != null;

  @override
  List<Object?> get props => [items, nextCursor, isComplete];
}

/// What a caller asks a store to create or save.
///
/// Separate from [Article] because on create the id does not exist yet and on
/// update the caller must be able to leave fields alone (a Notion property the
/// author never touched must not be rewritten).
class ArticleDraft extends Equatable {
  const ArticleDraft({
    required this.title,
    required this.body,
    this.summary = '',
    this.tags = const [],
    this.folder = '',
    this.isDraft = true,
    this.coverUrl,
    this.contentFormat = ArticleContentFormat.markdown,
    this.contentLoss = ContentLoss.none,
  });

  final String title;
  final String body;
  final String summary;
  final List<String> tags;
  final String folder;
  final bool isDraft;
  final String? coverUrl;
  final ArticleContentFormat contentFormat;
  final ContentLoss contentLoss;

  @override
  List<Object?> get props => [
    title,
    body,
    summary,
    tags,
    folder,
    isDraft,
    coverUrl,
    contentFormat,
    contentLoss,
  ];
}

/// A write a caller intends to make, with the version it was based on.
///
/// [expectedRevision] is the opaque token from the response the author read.
/// A store that supports conditional writes refuses when the remote copy moved
/// on, so a stale editor becomes a conflict instead of an overwrite. Stores
/// without such a token receive null and must then say so (see
/// `ArticleSourceCapabilities` and each implementation's doc).
class ArticleUpdate extends Equatable {
  const ArticleUpdate({
    required this.ref,
    required this.draft,
    this.expectedRevision,
  });

  final ArticleRef ref;
  final ArticleDraft draft;
  final String? expectedRevision;

  @override
  List<Object?> get props => [ref, draft, expectedRevision];
}

/// The unified article store, implemented once per source.
///
/// UI and use cases depend on this interface only; no widget ever imports a
/// concrete source (guarded by `test/unit/core/content_source_isolation_test.dart`).
/// Implementations own their authentication, transport, caching and error
/// translation, and return [Failure] - never throw - across this boundary.
abstract interface class ArticleSource {
  /// Which store this is.
  ArticleSourceId get id;

  /// What it can do; constant for the lifetime of the object.
  ArticleSourceCapabilities get capabilities;

  /// Whether it can be used right now, and as whom.
  Future<ArticleSourceStatus> status();

  /// Reads one page of the author's articles (drafts included unless the query
  /// says otherwise), newest first.
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query);

  /// Reads one article.
  Future<Either<Failure, Article>> get(ArticleRef ref);

  /// Creates an article and returns it with its new identity.
  Future<Either<Failure, Article>> create(ArticleDraft draft);

  /// Saves an existing article. Returns the stored article.
  Future<Either<Failure, Article>> update(ArticleUpdate update);

  /// Deletes an article. Implementations say how durable the deletion is
  /// (local: gone from this device; no-wave: soft-delete to the recycle bin;
  /// Notion: moved to the workspace trash).
  Future<Either<Failure, bool>> delete(ArticleRef ref);

  /// Re-reads the article and reports the change since [known] without writing
  /// anything. Used by the sync/conflict path; a store that cannot compare
  /// revisions returns the article it read and leaves the decision to the
  /// caller.
  Future<Either<Failure, Article>> refresh(ArticleRef ref);
}

/// A [Failure] that means "this store does not offer that", with the stable
/// code the UI keys on. Kept here so every adapter spells it the same way.
Failure unsupportedBySource(
  ArticleSourceId source,
  String what, {
  String? l10nKey,
}) => Failure(
  '${source.wireName} 不支持 $what',
  kind: FailureKind.permission,
  code: 'source.unsupported',
  l10nKey: l10nKey,
);

/// A [Failure] for a write refused because the remote copy moved on.
Failure sourceConflict(ArticleSourceId source, {Object? cause}) => Failure(
  '${source.wireName} 上的文章已被修改，需要先确认冲突',
  kind: FailureKind.validation,
  code: 'source.conflict',
  cause: cause,
);
