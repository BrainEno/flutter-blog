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
class ContentSourceCapabilities {
  const ContentSourceCapabilities({
    required this.sessionRestoreAtBoot,
    required this.remoteRoutes,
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

  /// Nothing to restore, nothing to navigate to: the source is not wired.
  static const ContentSourceCapabilities none = ContentSourceCapabilities(
    sessionRestoreAtBoot: false,
    remoteRoutes: false,
  );

  /// The no-wave source as it is wired today: a session and a full route tree.
  static const ContentSourceCapabilities nowave = ContentSourceCapabilities(
    sessionRestoreAtBoot: true,
    remoteRoutes: true,
  );
}

/// A source this launch can use.
class ContentSource {
  const ContentSource({
    required this.id,
    required this.namespace,
    required this.capabilities,
    this.origin,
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

  bool get isRemote => origin != null;
}

/// The namespace the device library stores under.
///
/// Not derived from anything: there is exactly one Local source per install, and
/// keeping the value constant is what makes a reinstall-with-a-different-backend
/// leave the local rows alone.
const String localSourceNamespace = 'local';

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

/// The backend identity a no-wave session is bound to (ADR 0012).
///
/// It is the namespace itself, not a second rule: a session saved under one
/// origin must not be restored under another, and the origin a session carries
/// is compared with the namespace its rows live under. Routed through the door
/// so that the derivation has exactly one definition.
String nowaveSessionOriginFor(Uri baseUrl) => nowaveNamespaceFor(baseUrl);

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
