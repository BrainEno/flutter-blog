import 'package:belog/core/content_source/content_source.dart';

/// The identity of one article, whichever source holds it.
///
/// Before this type, "which article is this" was answered differently
/// everywhere: a no-wave article was its public slug, a device article was a
/// `local:`-prefixed id, the server's own UUID and revision lived in the
/// layer model, and the reading history kept a bare `blog_id`. Each of those
/// was fine inside its own table and none of them travelled together, so a
/// row written by one source could be read by another that happened to reuse
/// the same string.
///
/// [ArticleRef] is the one answer: a source and an id, plus the two facets a
/// write needs (the server's own id and its revision). It is a value object
/// with no persistence and no UI types, so the domain, the data layer and the
/// presentation layer can all name it.
///
/// The pair is the identity. [serverId] and [revision] are *not* part of it:
/// they describe one edition of an article and change over its life, while
/// the pair keeps naming the same work.
class ArticleRef {
  const ArticleRef({
    required this.source,
    required this.id,
    this.serverId,
    this.revision,
  });

  /// The source that holds the article.
  final ContentSourceId source;

  /// The source's own identifier for the article: the public slug for a
  /// remote source, the device id for the local library.
  final String id;

  /// The server's internal work id, when the source has one. It is needed
  /// for a write (update, delete) and is never an authorization claim.
  final String? serverId;

  /// The revision the article had when this reference was taken, as the
  /// source's own opaque string. Null means the source cannot fence a
  /// conditional write.
  final String? revision;

  /// The pair, rendered so it cannot collide with another source's id.
  ///
  /// The separator cannot appear in a slug or a device id, so the rendering
  /// is reversible - which matters because it becomes a storage key.
  String get key => '${source.wireName}:$id';

  /// Copy with the fields that change over an article's life.
  ///
  /// The pair is not among them: the identity of an article does not move.
  ArticleRef copyWith({
    String? serverId,
    String? revision,
  }) {
    return ArticleRef(
      source: source,
      id: id,
      serverId: serverId ?? this.serverId,
      revision: revision ?? this.revision,
    );
  }

  /// Whether this reference names the article [other] names.
  bool matches(ArticleRef other) => source == other.source && id == other.id;

  /// Whether this reference names the same article *and* the same edition of
  /// it. Two references to one article can differ in [revision] while the
  /// article is being edited.
  bool sameEdition(ArticleRef other) =>
      matches(other) && other.serverId == serverId && other.revision == revision;

  /// Equality is the logical identity: the source and the id.
  ///
  /// [serverId] and [revision] are deliberately excluded. They describe one
  /// edition of an article and change over its life; if they were part of the
  /// equality, a set of references to one article would hold several
  /// entries and a cache keyed by the reference would miss its own writes.
  /// Use [sameEdition] when the edition matters.
  @override
  bool operator ==(Object other) =>
      other is ArticleRef && other.source == source && other.id == id;

  @override
  int get hashCode => Object.hash(source, id);

  @override
  String toString() => 'ArticleRef($key)';
}
