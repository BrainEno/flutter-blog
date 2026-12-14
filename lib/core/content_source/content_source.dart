import 'package:belog/core/content_source/feed_kind.dart';
import 'package:belog/core/content_source/public_article_link.dart';
import 'package:belog/core/storage/backend_key.dart';

/// Which store a piece of content came from, and which one a write goes to.
///
/// The name is the wire form: it is what a persisted preference, a diagnostics
/// line or an export manifest will carry, so it is a stable string rather than
/// an index. Adding a source means adding one value here, one registration and
/// one capability declaration - not a new branch in the UI (ADR 0003).
enum ContentSourceId {
  /// The no-wave backend: server truth, addressed by an HTTP origin.
  nowave('nowave'),

  /// A Notion workspace, read through the Notion API.
  ///
  /// The second remote source. It is addressed by the *data source* it reads -
  /// a workspace is not an origin, and Notion's API origin is the same for
  /// every workspace in the world, so the origin cannot be what identifies
  /// this one (see [notionNamespaceFor]).
  notion('notion'),

  /// The device library. One namespace per install, no account, no network.
  local('local');

  const ContentSourceId(this.wireName);

  /// The stable string for logs, preferences and file manifests.
  final String wireName;
}

/// A lookup rather than `onUnknownValue`-style defaulting, on purpose: an
/// unknown name must not silently become the first enum member.
ContentSourceId? contentSourceIdFromWire(String? value) {
  for (final id in ContentSourceId.values) {
    if (id.wireName == value) return id;
  }
  return null;
}

/// A source this app can point at: **which** source, and **which one of it**.
///
/// The second half is what a single origin could not say. A backend switch
/// (ADR 0012) only ever moved between origins of the *same* source, so an
/// origin was enough to name the target - and the moment a second source
/// arrived, an origin stopped being an identity: every Notion workspace in
/// the world answers on `api.notion.com`, so an origin cannot say whose
/// rows these are.
///
/// So a target is two things: the source, and the identifier *inside* that
/// source:
///
/// * the no-wave source is named by its API origin - the same string its
///   rows are filed under, so "which backend" and "which rows" cannot
///   disagree;
/// * the Notion source is named by its **data source id**, which is unique
///   per workspace, is not a secret, and is the thing the reader pointed the
///   app at.
///
/// The identity is the stable string: a persisted preference, a log line and
/// an export manifest all carry it, and none of them carries a token.
class ContentSourceTarget {
  const ContentSourceTarget({required this.sourceId, required this.identity});

  /// The no-wave backend at [origin].
  ///
  /// The identity is the origin's own namespace - the scheme, host, port and
  /// path, exactly as [backendKeyOf] writes it - so the target and the rows
  /// it owns are the same string and cannot drift apart.
  factory ContentSourceTarget.nowave(Uri origin) => ContentSourceTarget(
    sourceId: ContentSourceId.nowave,
    identity: contentSourceNamespaceFor(
      id: ContentSourceId.nowave,
      origin: origin,
    ),
  );

  /// The Notion workspace's data source [dataSourceId].
  ///
  /// The id is the identity, and it is stored as it is: it is not a secret,
  /// it is what the workspace's own URLs carry, and it is what the reader
  /// named when they pointed the app at this workspace.
  factory ContentSourceTarget.notion(String dataSourceId) {
    final id = dataSourceId.trim();
    if (id.isEmpty) {
      throw ArgumentError('A Notion target needs a data source id.');
    }
    return ContentSourceTarget(sourceId: ContentSourceId.notion, identity: id);
  }

  /// The device library: one namespace per install, nothing to point at.
  static const ContentSourceTarget local = ContentSourceTarget(
    sourceId: ContentSourceId.local,
    identity: localSourceNamespace,
  );

  /// Which source this target names.
  final ContentSourceId sourceId;

  /// Which one of that source this target names.
  ///
  /// The no-wave source's identity is its origin-shaped namespace; the
  /// Notion source's is the data source id. Both are stable strings, and
  /// neither is a credential.
  final String identity;

  /// The namespace the rows of this source are filed under.
  ///
  /// One derivation for the target and for the source it names, so the
  /// namespace the source line prints and the namespace the stores write
  /// under cannot be two answers (ADR 0002).
  String get namespace {
    switch (sourceId) {
      case ContentSourceId.local:
        return localSourceNamespace;
      case ContentSourceId.nowave:
        // The identity of the no-wave source *is* its namespace.
        return identity;
      case ContentSourceId.notion:
        return notionNamespaceFor(identity);
    }
  }

  /// The stable string for logs, preferences and file manifests.
  ///
  /// `<source>:<identity>`, split on the *first* colon - the identity of the
  /// no-wave source is itself a URL and carries colons of its own.
  String get wireName => '${sourceId.wireName}:$identity';

  /// The target a wire name names, or null when it names nothing.
  ///
  /// A lookup, not a default: a name from a build that carried a source this
  /// one does not must not silently become the first source in the list.
  static ContentSourceTarget? fromWire(String? value) {
    if (value == null || value.isEmpty) return null;
    final separator = value.indexOf(':');
    if (separator <= 0 || separator == value.length - 1) return null;
    final id = contentSourceIdFromWire(value.substring(0, separator));
    if (id == null) return null;
    final identity = value.substring(separator + 1).trim();
    if (identity.isEmpty) return null;
    return ContentSourceTarget(sourceId: id, identity: identity);
  }

  @override
  bool operator ==(Object other) =>
      other is ContentSourceTarget &&
      other.sourceId == sourceId &&
      other.identity == identity;

  @override
  int get hashCode => Object.hash(sourceId, identity);

  @override
  String toString() => 'ContentSourceTarget($wireName)';
}

/// What a source can do, as data.
///
/// One boolean per behaviour that an entry point might want to offer, declared
/// by the source and read by the layer that owns the entry point. A bit with no
/// reader is a liability, so `test/unit/core/content_source_guard_test.dart`
/// fails if a declared capability is never read in `lib/`, and this class does
/// not grow until the entry it gates lands.
///
/// The bits below are the *shared* entry points - the ones every source
/// could offer. A source that has an entry point of its own (the device
/// library's own folder tree, say) does not need a bit for it: a bit means
/// "the common screen may offer this", not "this exists somewhere".
class ContentSourceCapabilities {
  const ContentSourceCapabilities({
    required this.sessionRestoreAtBoot,
    required this.remoteRoutes,
    this.comments = false,
    this.likes = false,
    this.search = false,
    this.upload = false,
    this.share = false,
    this.readingHistory = false,
    this.relatedArticles = false,
    this.profile = false,
    this.publish = false,
    this.authors = false,
    this.tags = false,
    this.categories = false,
    this.notifications = false,
    this.messages = false,
    this.guestReadingHistory = false,
    this.copyToLocalLibrary = false,
    this.writeBackToSource = false,
    this.feedKinds = const <BlogFeedKind>{},
  });

  /// A launch has a persisted account whose state must be restored before the
  /// first frame, and reader preferences that come from the server.
  ///
  /// This is narrower than "a backend exists": a read-only source, or a build
  /// that signs in lazily, would keep its routes and skip the boot wait.
  final bool sessionRestoreAtBoot;

  /// The app-level providers and routes for talking to this source exist, so
  /// the root can offer them and the router may navigate into them.
  ///
  /// Deliberately not merged with [sessionRestoreAtBoot]: whether the *UI* can
  /// reach a source and whether *boot* must wait for it are two questions that
  /// will not always have the same answer.
  final bool remoteRoutes;

  /// The article carries a public conversation: the comment thread below it
  /// and the drafts a reader has not sent yet.
  ///
  /// False means the reader sees no thread at all - not an empty one, which
  /// would read as "nobody has commented".
  final bool comments;

  /// The reader can keep an article, and the saved list can show what they
  /// kept.
  final bool likes;

  /// The source's articles can be searched from the shared search entry.
  ///
  /// This is the *common* search, not a source's own search: the device
  /// library searches its own rows without asking any backend, and that
  /// screen does not consult this bit.
  final bool search;

  /// A picture can be uploaded to the source and referenced from an article
  /// body.
  final bool upload;

  /// An article has a public page that can be handed to the share sheet.
  ///
  /// False means there is nothing to share: the entry hides rather than
  /// sharing a link that leads nowhere.
  final bool share;

  /// The device keeps a reading history for this source's articles.
  ///
  /// The history is device-local: the rows never leave the device and are
  /// never synced anywhere. A source with no account keeps one anyway - the
  /// device is what the rows belong to when nobody is signed in.
  final bool readingHistory;

  /// The reader is offered other articles from the same source.
  final bool relatedArticles;

  /// The source has an account the reader can manage: the profile rows, the
  /// address, the password and the sessions.
  ///
  /// False means the profile shows the app's own rows and nothing that
  /// belongs to an account that does not exist.
  final bool profile;

  /// Articles can be published to this source, and the ones that were can be
  /// listed.
  final bool publish;

  /// The source has a directory of the people who wrote its articles.
  ///
  /// An article names an author either way - a name is a name - but only a
  /// source with a directory has a *page* for that author, and only then is
  /// the name something the reader can open. A source that has no directory
  /// shows the name as a name.
  final bool authors;

  /// The source has an index of its tags.
  ///
  /// A tag on an article is a word either way; only a source with an index
  /// has a list of the articles that carry it, and only then is the word a
  /// destination.
  final bool tags;

  /// The source files its articles under categories.
  ///
  /// The category plates in the reader's header open a list of articles
  /// filed under one, which is a destination only for a source that files
  /// articles at all.
  final bool categories;

  /// The source has an inbox: things happened to the reader's account that
  /// the reader can be told about.
  ///
  /// A workspace has no account to write to, so it has no inbox either: the
  /// row is hidden rather than shown empty.
  final bool notifications;

  /// The source has private conversations between its readers.
  ///
  /// A message is between two accounts; a source without accounts cannot
  /// have them, and a reader of such a source is not missing a feature so
  /// much as reading from a place that has none.
  final bool messages;

  /// The source keeps a reading history for a reader who is not signed in.
  ///
  /// The history is device-local either way; the question is *whose* the
  /// rows are. A reader who is not signed in has no account, so a guest's
  /// read belongs to the device - never to an account that does not exist.
  /// A source that says no keeps no guest rows at all, and a reader who is
  /// not signed in is left with an empty history rather than with rows
  /// nobody can show them again.
  ///
  /// The two audiences are different rows, not one row with two names: the
  /// device's rows survive a sign-out, and the account's rows go with it.
  final bool guestReadingHistory;

  /// The reader may take one of this source's articles into the device
  /// library as a copy they own.
  ///
  /// A copy is not a cache and not a bookmark: it is a new row in the Local
  /// source, editable after the copy, and the two diverge from that moment.
  /// That is why the bit belongs to the *source* rather than to a check on
  /// which source is active (ADR 0003): what decides is whether this source
  /// already has a local home for its rows.
  ///
  /// A workspace has none - it writes nothing to this device, so a reader who
  /// wants to keep a page can only copy it out. The no-wave source says no:
  /// its rows already have two homes on the device (the offline library's
  /// cache and the account's own drafts), and a third would need an answer to
  /// "which one wins when both changed" that no screen has yet.
  final bool copyToLocalLibrary;

  /// An article of this source can be sent *back* into the row it came from.
  ///
  /// This is the write half of [copyToLocalLibrary], and the two are the same
  /// fact seen from opposite ends: a source whose rows have a home on this
  /// device can also have that home written back, because the device row is
  /// where the author's edits are. Saying it that way is what keeps the
  /// entry point honest - a copy is the only thing this app has an *edit* of,
  /// and a row it merely cached is a row nobody changed.
  ///
  /// The bit does not decide whether a write is possible: the target table, the
  /// copy's provenance record and the reader's confirmation all get to refuse
  /// first, each in its own words. It decides only that the app offers the
  /// question at all (ADR 0003).
  final bool writeBackToSource;

  /// The orders the source's feed can be read in.
  ///
  /// "Latest" is the source's own list; "featured" and "popular" are orders
  /// the server computes, and "following" is an order over the reader's
  /// subscriptions - none of which a source without a server has. The set
  /// says which of the feed's tabs the app may show, and the feed shows
  /// exactly the tabs in it.
  ///
  /// Empty means the source has no feed of its own.
  final Set<BlogFeedKind> feedKinds;

  /// Nothing to restore, nothing to navigate to: the source is not wired.
  static const ContentSourceCapabilities none = ContentSourceCapabilities(
    sessionRestoreAtBoot: false,
    remoteRoutes: false,
  );

  /// Every shared entry point is offered.
  ///
  /// The answer for a container that has not wired a registry yet - a test, a
  /// half-built launch. It keeps such a tree behaving the way it did before
  /// capabilities existed, instead of silently losing its buttons. A wired
  /// launch always answers from the registry, so this is a fallback and not a
  /// second opinion: it is reached only when nothing has been decided.
  static const ContentSourceCapabilities
  unrestricted = ContentSourceCapabilities(
    sessionRestoreAtBoot: true,
    remoteRoutes: true,
    comments: true,
    likes: true,
    search: true,
    upload: true,
    share: true,
    readingHistory: true,
    relatedArticles: true,
    profile: true,
    publish: true,
    authors: true,
    tags: true,
    categories: true,
    notifications: true,
    messages: true,
    guestReadingHistory: true,
    // The one bit `unrestricted` says no to. The value's contract is "behave
    // the way this tree did before capabilities existed", and a container
    // with no registry never had a copy-to-library entry - it had no copy
    // feature at all. Every other bit here is an existing affordance that
    // must not disappear; switching a *new* one on by default would hand it
    // to half-built launches, including the structural goldens.
    copyToLocalLibrary: false,
    feedKinds: allBlogFeedKinds,
  );

  /// The no-wave source as it is wired today: a session, a full route tree
  /// and every shared entry point the server can answer.
  static const ContentSourceCapabilities nowave = ContentSourceCapabilities(
    sessionRestoreAtBoot: true,
    remoteRoutes: true,
    comments: true,
    likes: true,
    search: true,
    upload: true,
    share: true,
    readingHistory: true,
    relatedArticles: true,
    profile: true,
    publish: true,
    authors: true,
    tags: true,
    categories: true,
    notifications: true,
    messages: true,
    guestReadingHistory: true,
    // Its rows already have two homes on this device - the offline library's
    // cache and the account's drafts - and a third needs an answer to "which
    // one wins" first. See the field's doc.
    copyToLocalLibrary: false,
    feedKinds: allBlogFeedKinds,
  );

  /// The Notion source as it is wired today: read-only.
  ///
  /// A Notion page can be read, listed and searched, so those three entries
  /// are on. Everything that would *write* - publishing, uploading a cover,
  /// liking, commenting - is off, because the Notion side of this program
  /// has not been built and a button that always fails is worse than no
  /// button (ADR 0003).
  ///
  /// There is no session to restore either: a Notion integration token is
  /// not an account with a rotating session, so the boot must not wait for
  /// one. The reading history stays on because the history is the device's
  /// own, not the source's.
  static const ContentSourceCapabilities notionReadOnly =
      ContentSourceCapabilities(
        sessionRestoreAtBoot: false,
        remoteRoutes: true,
        comments: false,
        likes: false,
        search: true,
        upload: false,
        share: false,
        readingHistory: true,
        relatedArticles: false,
        profile: false,
        publish: false,
        authors: false,
        tags: false,
        categories: false,
        notifications: false,
        messages: false,
        // A workspace has no account, so the only history it can keep is the
        // device's own.
        guestReadingHistory: true,
        // The page on screen has a page id, which is the one thing a write
        // needs to know where to go. Whether the table can receive this
        // article is a second question, answered by the plan and shown by the
        // screen rather than hidden by this bit.
        writeBackToSource: true,
        // The workspace writes nothing to this device, so a reader who wants
        // to keep a page has exactly one way to do it: copy it out.
        copyToLocalLibrary: true,
        feedKinds: <BlogFeedKind>{BlogFeedKind.latest},
      );
}

/// A source this launch can use.
class ContentSource {
  const ContentSource({
    required this.target,
    required this.capabilities,
    this.origin,
    this.publicLink,
    this.probePath,
  });

  /// Which source this is, and which one of it.
  ///
  /// The source *is* a target: a source is not a kind of backend but one
  /// particular place the app reads from, and the identity it carries is what
  /// says which place. That is why there is no separate `id` field - two
  /// names for one fact is how "the source line says X and the rows say Y"
  /// starts.
  final ContentSourceTarget target;

  /// Which source this is.
  ContentSourceId get id => target.sourceId;

  /// The value local rows are scoped by, so one source can never read or
  /// overwrite another's.
  ///
  /// For the no-wave source this is the API origin, produced by
  /// [backendKeyOf] - and so is the scope of every row on disk, because the
  /// stores are handed `DependencyContext.storageNamespace`, which calls the
  /// same function with the same origin. Registry, source line and storage
  /// agree by construction, and `content_source_registry_test.dart` still
  /// asserts it byte for byte.
  /// For the Local source it is a fixed non-origin-shaped token: it cannot
  /// collide with an origin, and a row carrying it can never be mistaken for
  /// backend-scoped data.
  /// For the Notion source it is `notion:<data source id>`, because every
  /// Notion workspace answers on the same origin and an origin-shaped
  /// namespace would file two workspaces' rows under one key.
  String get namespace => target.namespace;

  final ContentSourceCapabilities capabilities;

  /// The HTTP origin behind this source, if any. Never contains credentials.
  final Uri? origin;

  /// How this source's articles are addressed outside the app, if they are at
  /// all. Null for a source whose articles have no public page - the device
  /// library, for one - and then the share entry is not offered.
  final PublicArticleLink? publicLink;

  /// The path, relative to the API base, the availability probe asks for.
  ///
  /// Declared here because the shape of a backend's URL layout belongs to
  /// the source that owns it: the network layer used to hard-code no-wave's
  /// `/api/v1/health`, so every other backend would have been probed at a
  /// path that does not exist on it. Null or empty probes the configured
  /// base itself, which is enough to prove the origin answers.
  final String? probePath;

  /// Whether this source answers over the network.
  ///
  /// An origin is the test, because an origin is what the requests go to.
  bool get isRemote => origin != null;

  /// Whether this source is the device's own library.
  ///
  /// **Not** the other way round, and that is the whole point of a separate
  /// question: a Notion source has an origin too - every workspace in the
  /// world answers on the same API origin - so "has an origin" cannot say "off
  /// the device". What says it is the source's own identity: the Local
  /// source is the only one with no server behind it, and it is the one the
  /// app falls back to.
  bool get isDevice => id == ContentSourceId.local;
}

/// The namespace the device library stores under.
///
/// Not derived from anything: there is exactly one Local source per install, and
/// keeping the value constant is what makes a reinstall-with-a-different-backend
/// leave the local rows alone.
const String localSourceNamespace = 'local';

/// The path the no-wave API answers a reachability probe on.
///
/// Declared with the source that owns it, so the network layer never has to
/// know one backend's URL layout (ADR 0003).
const String kNowaveHealthProbePath = '/api/v1/health';

/// The namespace the no-wave source stores under, for an origin.
///
/// Exactly two callers, and that narrowness is the invariant: the registry,
/// when it publishes the no-wave source, and the composition root's
/// `DependencyContext.storageNamespace`, which hands the finished string to
/// the seven namespaced stores. A store that derived its own could disagree
/// with the namespace the source line prints, and with the scope another store
/// wrote under - which is what ADR 0002 closes, and what
/// `test/unit/core/content_source_guard_test.dart` keeps closed.
String nowaveNamespaceFor(Uri origin) =>
    contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: origin);

/// The no-wave source for [apiOrigin].
///
/// The one derivation of the remote entry: the namespace its rows are keyed
/// by, the capabilities the UI reads, the origin itself, the public link and
/// the probe path all come from here.
///
/// It is a function rather than a constructor call in two places on purpose.
/// A launch builds its registry from it, and a runtime backend switch
/// (ADR 0012) replaces the remote entry with it - so the namespace the
/// source line prints, the namespace the new stores write under and the
/// capabilities the routes read are the same facts, derived once. Two
/// derivations would be two answers to "which backend is this", and the
/// answer that matters is the one the rows are filed under.
ContentSource nowaveContentSource({required Uri apiOrigin, Uri? webBaseUrl}) =>
    ContentSource(
      target: ContentSourceTarget.nowave(apiOrigin),
      capabilities: ContentSourceCapabilities.nowave,
      origin: apiOrigin,
      publicLink: PublicArticleLink.nowave(webBaseUrl),
      probePath: kNowaveHealthProbePath,
    );

/// The API origin every Notion workspace is reached through.
///
/// Not an identity: every workspace in the world answers on this one origin,
/// so it says where the requests go and nothing about *whose* data they
/// reach. The identity is the data source (see [notionNamespaceFor]).
const String kNotionApiOrigin = 'https://api.notion.com';

/// The path the Notion API answers a reachability probe on.
///
/// Notion has no health endpoint; the closest honest probe is asking who the
/// token belongs to, which answers 200 for a token the workspace accepted and
/// 401 for one it did not - so the probe says both that the origin answers and
/// that the credential works.
const String kNotionMeProbePath = '/v1/users/me';

/// The namespace a Notion source stores under, for a data source.
///
/// **Not derived from an origin.** Every Notion workspace answers on
/// [kNotionApiOrigin], so an origin-shaped namespace would file two
/// workspaces' rows under one key - and the second workspace would read the
/// first one's articles. The data source id is what identifies the source: it
/// is unique per workspace, it is not a secret, and it is the thing the reader
/// named when they pointed the app at this workspace.
///
/// The prefix keeps the value from ever colliding with an origin-shaped
/// namespace: a row filed under `notion:<id>` can never be mistaken for a
/// backend-scoped row.
String notionNamespaceFor(String dataSourceId) {
  final id = dataSourceId.trim();
  if (id.isEmpty) {
    throw ArgumentError('A Notion source needs a data source id.');
  }
  return 'notion:$id';
}

/// The Notion source for [dataSourceId].
///
/// The same shape as [nowaveContentSource] and for the same reason: one
/// derivation of the remote entry, so the namespace the source line prints is
/// the namespace the stores write under.
///
/// [apiOrigin] is the origin the requests go to, and it is the same for every
/// workspace - it is not what identifies this source. The identity is
/// [dataSourceId], and it is in the namespace.
///
/// There is no public link: a Notion page has a web page, but the app does
/// not yet know its address, so the share entry stays hidden rather than
/// sharing a link that cannot open.
ContentSource notionContentSource({
  required String dataSourceId,
  Uri? apiOrigin,
}) => ContentSource(
  target: ContentSourceTarget.notion(dataSourceId),
  capabilities: ContentSourceCapabilities.notionReadOnly,
  origin: apiOrigin ?? Uri.parse(kNotionApiOrigin),
  publicLink: null,
  probePath: kNotionMeProbePath,
);

/// The namespace a source's rows belong to, given its origin.
///
/// A remote source has no namespace without a valid HTTP origin - that is
/// [backendKeyOf]'s rule and it throws rather than inventing one, which is the
/// point: an empty namespace is how a row ends up readable by the wrong backend.
///
/// A Notion source is **not** addressed by an origin: every workspace answers
/// on [kNotionApiOrigin], so an origin-shaped namespace would file two
/// workspaces' rows under one key. It refuses the origin rather than derive
/// the wrong thing from it; [notionNamespaceFor] is its door.
String contentSourceNamespaceFor({
  required ContentSourceId id,
  required Uri? origin,
}) {
  if (id == ContentSourceId.local) {
    if (origin != null) {
      throw ArgumentError('The Local source cannot carry an API origin.');
    }
    return localSourceNamespace;
  }
  if (id == ContentSourceId.notion) {
    throw ArgumentError(
      'A Notion source is addressed by its data source, not by an origin: '
      'use notionNamespaceFor.',
    );
  }
  if (origin == null) {
    throw ArgumentError('A remote content source requires an API origin.');
  }
  return backendKeyOf(origin);
}
