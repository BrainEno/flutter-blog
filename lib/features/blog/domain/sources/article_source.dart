import 'package:equatable/equatable.dart';

/// Where an article lives (my-article-sources ADR 0017).
///
/// The app now speaks to three independent stores. Nothing in the domain may
/// assume one of them: a feature asks the active source for something and the
/// source either answers or says it cannot. [ArticleSourceId] is the wire and
/// storage name of each store - it is persisted (cache rows, local articles,
/// publication records, the remembered choice), so a value must never change
/// once released.
enum ArticleSourceId {
  /// The self-hosted no-wave REST backend (`apps/api`). Authenticated with the
  /// account session this app already had; unchanged by this feature.
  nowave('nowave'),

  /// A Notion database reached directly over the official REST API, authorized
  /// by the user's own Notion token. Completely independent of no-wave.
  notion('notion'),

  /// The device. No account, no network, always available.
  local('local');

  const ArticleSourceId(this.wireName);

  /// The value written to SQLite, `env.json` and the router (`?source=`).
  final String wireName;

  /// Parses a persisted [wireName]; unknown values are rejected rather than
  /// coerced, so a row written by a future build cannot be read as another
  /// store's article.
  static ArticleSourceId? tryParse(String? value) {
    if (value == null) return null;
    for (final id in ArticleSourceId.values) {
      if (id.wireName == value) return id;
    }
    return null;
  }
}

/// An article's identity within one source.
///
/// Article ids are only unique *inside* their source: a no-wave slug, a Notion
/// page id and a locally generated id can collide by accident, and treating
/// them as one keyspace is how one source's content overwrites another's. The
/// pair is therefore the addressing unit for every cache row, publication
/// record, editor session and deep link.
///
/// Notion page ids are normalized (hyphens removed, lower case) so the two
/// spellings of one page cannot become two articles.
class ArticleRef extends Equatable {
  const ArticleRef({required this.source, required this.id});

  /// The store this id is meaningful in.
  final ArticleSourceId source;

  /// The id as that store spells it (no-wave slug, Notion page id, local id).
  final String id;

  /// The namespaced key used by storage and route parameters.
  String get key => '${source.wireName}:$id';

  /// Parses [key]; null when the source is unknown or either half is empty.
  static ArticleRef? tryParse(String? key) {
    if (key == null) return null;
    final split = key.indexOf(':');
    if (split <= 0 || split == key.length - 1) return null;
    final source = ArticleSourceId.tryParse(key.substring(0, split));
    if (source == null) return null;
    return ArticleRef(source: source, id: key.substring(split + 1));
  }

  /// A copy of [id] in the spelling this app stores for [source].
  ///
  /// Only Notion needs the rewrite today: the API returns page ids with
  /// hyphens, and the same page typed by a user may not have them.
  static String normalizeId(ArticleSourceId source, String id) {
    final trimmed = id.trim();
    return switch (source) {
      ArticleSourceId.notion => trimmed.replaceAll('-', '').toLowerCase(),
      _ => trimmed,
    };
  }

  @override
  List<Object?> get props => [source, id];

  @override
  String toString() => 'ArticleRef($key)';
}

/// What one source can do.
///
/// The three stores are not interchangeable, and the difference is not a bug to
/// paper over: Notion has no likes or comments, the local store has no server
/// search, the no-wave backend has a recycle bin. The UI asks these booleans
/// instead of trying a call and showing the error, so an unsupported action is
/// absent (or explained) rather than a button that fails.
class ArticleSourceCapabilities extends Equatable {
  const ArticleSourceCapabilities({
    required this.canCreate,
    required this.canEdit,
    required this.canDelete,
    required this.canSearch,
    required this.canImport,
    required this.canPublishTo,
    required this.richText,
    required this.requiresSignIn,
  });

  /// Creating a new article in this store.
  final bool canCreate;

  /// Updating an article the store already has.
  final bool canEdit;

  /// Deleting (locally or remotely) an article.
  final bool canDelete;

  /// Search within the store.
  final bool canSearch;

  /// Reading a whole article the author already owns (used for cross-source
  /// copy/publish).
  final bool canImport;

  /// Accepting an article from another store.
  final bool canPublishTo;

  /// Whether the store keeps formatting, or only Markdown as a source of
  /// truth. When false, an edit that would lose structure must say so.
  final bool richText;

  /// Whether the store needs a signed-in account before it answers at all.
  /// Local is false on purpose: no account is required to write on this
  /// device.
  final bool requiresSignIn;

  static const nowave = ArticleSourceCapabilities(
    canCreate: true,
    canEdit: true,
    canDelete: true,
    canSearch: true,
    canImport: true,
    canPublishTo: true,
    richText: true,
    requiresSignIn: true,
  );

  static const notion = ArticleSourceCapabilities(
    canCreate: true,
    canEdit: true,
    canDelete: true,
    canSearch: true,
    canImport: true,
    canPublishTo: true,
    // Notion blocks are rich; the editor still writes Markdown, and the
    // conversion is lossy in known ways (see docs/unified-content-sources.md).
    richText: false,
    requiresSignIn: false,
  );

  static const local = ArticleSourceCapabilities(
    canCreate: true,
    canEdit: true,
    canDelete: true,
    canSearch: true,
    canImport: true,
    canPublishTo: false,
    richText: false,
    requiresSignIn: false,
  );

  static ArticleSourceCapabilities of(ArticleSourceId source) =>
      switch (source) {
        ArticleSourceId.nowave => nowave,
        ArticleSourceId.notion => notion,
        ArticleSourceId.local => local,
      };

  @override
  List<Object?> get props => [
    canCreate,
    canEdit,
    canDelete,
    canSearch,
    canImport,
    canPublishTo,
    richText,
    requiresSignIn,
  ];
}
