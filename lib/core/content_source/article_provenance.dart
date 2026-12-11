import 'article_ref.dart';

/// Where a device row's text came from, when it came from somewhere else.
///
/// A copy made out of another source is a new row in the Local library: it is
/// editable, it belongs to the device, and from the moment it exists the two
/// articles diverge. What must not be lost is *that* it was a copy - which
/// article, of which workspace, and at which of the source's own stamps.
/// Without that record, a second "copy this" would either make a second row of
/// one article or overwrite the edits the reader made to the first.
///
/// [ArticleRef] carries the article but not *which one of that source*: two
/// Notion workspaces are two sources that share an API origin (ADR 0013), so
/// the pair here is the ref **and** the namespace it was read from. A
/// provenance row keyed only by the ref would let workspace B's page answer for
/// workspace A's, and the app would tell the reader they had already copied an
/// article they had never seen.
class ArticleProvenance {
  const ArticleProvenance({
    required this.localArticleId,
    required this.origin,
    required this.originNamespace,
    required this.originTitle,
    required this.copiedAt,
    required this.originUpdatedAt,
    required this.localRevision,
  });

  /// The device row this copy made.
  final String localArticleId;

  /// The article it was copied from.
  final ArticleRef origin;

  /// Which one of the source held it (`notion:<data source id>`, or a
  /// no-wave origin namespace).
  final String originNamespace;

  /// The source's title at the moment of the copy.
  ///
  /// Kept because the source may rename the page, and a reader deciding
  /// whether a refresh would destroy their work needs to recognise what is on
  /// the other end of it.
  final String originTitle;

  /// When this device made the copy.
  final DateTime copiedAt;

  /// The device row's revision at that moment.
  ///
  /// What tells a later copy apart from an edit: the row has moved since the
  /// copy only if its revision is no longer this number. Without it, "refresh
  /// the copy" could not tell a reader's own edits from an untouched copy, and
  /// it would overwrite the first in the name of the second.
  final int localRevision;

  /// The source's own `updatedAt` at that moment.
  ///
  /// This is what a refresh compares against: unchanged upstream means nothing
  /// to copy, and a newer stamp means the source has text this row never had.
  final DateTime originUpdatedAt;

  /// The storage key of the origin: the ref's own key, with the workspace that
  /// held it in front.
  ///
  /// Reversible and free of separators that appear in an id, because both
  /// halves are already namespace-shaped strings (`notion:<uuid>`, an origin
  /// host) and the ref's key uses `:` between source and id.
  String get originKey => '$originNamespace|${origin.key}';

  /// Whether this row names the same article in the same workspace as [other].
  bool sameOrigin(ArticleProvenance other) =>
      other.originNamespace == originNamespace &&
      other.origin.matches(origin);

  @override
  bool operator ==(Object other) =>
      other is ArticleProvenance &&
      other.localArticleId == localArticleId &&
      other.origin == origin &&
      other.originNamespace == originNamespace &&
      other.originTitle == originTitle &&
      other.copiedAt == copiedAt &&
      other.originUpdatedAt == originUpdatedAt &&
      other.localRevision == localRevision;

  @override
  int get hashCode => Object.hash(
    localArticleId,
    origin,
    originNamespace,
    originTitle,
    copiedAt,
    originUpdatedAt,
    localRevision,
  );

  @override
  String toString() =>
      'ArticleProvenance($localArticleId <- $originKey at $originUpdatedAt)';
}
