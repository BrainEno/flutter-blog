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
  /// The history is device-local and per account, so a source without an
  /// account has nothing to attach one to.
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
  static const ContentSourceCapabilities unrestricted =
      ContentSourceCapabilities(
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
  );
}

/// A source this launch can use.
class ContentSource {
  const ContentSource({
    required this.id,
    required this.namespace,
    required this.capabilities,
    this.origin,
    this.publicLink,
    this.probePath,
  });

  final ContentSourceId id;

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
  final String namespace;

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

  bool get isRemote => origin != null;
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
      id: ContentSourceId.nowave,
      namespace: contentSourceNamespaceFor(
        id: ContentSourceId.nowave,
        origin: apiOrigin,
      ),
      capabilities: ContentSourceCapabilities.nowave,
      origin: apiOrigin,
      publicLink: PublicArticleLink.nowave(webBaseUrl),
      probePath: kNowaveHealthProbePath,
    );

/// The namespace a source's rows belong to, given its origin.
///
/// A remote source has no namespace without a valid HTTP origin - that is
/// [backendKeyOf]'s rule and it throws rather than inventing one, which is the
/// point: an empty namespace is how a row ends up readable by the wrong backend.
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
  if (origin == null) {
    throw ArgumentError('A remote content source requires an API origin.');
  }
  return backendKeyOf(origin);
}
