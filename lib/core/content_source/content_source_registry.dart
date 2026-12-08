import 'package:belog/core/content_source/content_source.dart';

/// The sources this launch can use, and what each one can do.
///
/// This is the layer the app was missing: `StartupMode` answered "was an
/// `API_BASE_URL` compiled in", and every consumer then re-derived what it
/// actually wanted to know from that - so "does a session exist to
/// restore" and "are there remote routes to show" both turned into a
/// comparison on the mode, and adding a second source would mean finding
/// every one of them (ADR 0009). The registry answers those questions
/// directly, from bits the sources declare.
///
/// It is derived, never configured: [forLaunch] takes the parsed API origin and
/// the rest follows, so the registry and the storage layer cannot disagree about
/// which namespaces exist.
class ContentSourceRegistry {
  ContentSourceRegistry({required List<ContentSource> sources})
    : _remote = _remoteOf(sources),
      _device = List<ContentSource>.unmodifiable(
        sources.where((source) => !source.isRemote),
      );

  /// The one remote source this launch talks to, or null for a launch
  /// without a backend.
  ///
  /// This is the one part of the registry that moves during a launch. A
  /// runtime backend switch (ADR 0012) changes what the app talks to, and
  /// the remote entry has to change with it: the namespace the source line
  /// prints is the namespace the new stores write under, and the
  /// capabilities the routes read have to come from the same derivation
  /// that built the first entry.
  ///
  /// It is a field rather than a constant so the replacement is one explicit
  /// call ([replaceRemoteOrigin]) instead of a second registry instance
  /// replacing the first one in the container - two instances would be two
  /// answers to "which sources does this launch have", and only one of them
  /// would be the one the container hands out.
  ContentSource? _remote;

  /// The device sources, in a stable order.
  ///
  /// They never move: the Local library holds the same rows whichever
  /// backend the app talks to, and the launch's own storage does not belong
  /// to an origin.
  final List<ContentSource> _device;

  /// The sources present on this launch, in a stable order.
  ///
  /// Local is always listed - a launch that got as far as building its
  /// container has an open database, and if it had not, startup would have
  /// failed with the storage error instead. `AppDatabase.openForLaunch` is what
  /// upholds that, and `docs/sqlite-storage.md` records why the boot path
  /// probes rather than defers.
  List<ContentSource> get sources => [
    if (_remote != null) _remote!,
    ..._device,
  ];

  /// The remote source of [sources], or null when there is none.
  static ContentSource? _remoteOf(List<ContentSource> sources) {
    for (final source in sources) {
      if (source.isRemote) return source;
    }
    return null;
  }

  /// The device source, as every launch lists it.
  ///
  /// A `const` so the local-only launch below is one shared value instead of a
  /// second construction of the same facts - and so a test can name the
  /// registry it is wiring without inventing an origin.
  static const ContentSource localSource = ContentSource(
    id: ContentSourceId.local,
    namespace: localSourceNamespace,
    capabilities: ContentSourceCapabilities.none,
  );

  /// The registry of a launch with no `API_BASE_URL`.
  ///
  /// `[localSource]` and nothing else: which repositories a launch assembles is
  /// this list's business, not a branch that knows about offline mode.
  ///
  /// A shared value, so a test can name the shape it is wiring without
  /// inventing an origin. A *launch* builds its own registry through
  /// [forLaunch] instead of taking this one, because a registry's remote
  /// entry can be replaced (ADR 0012) and a shared value must not be one
  /// launch's switch away from changing under another.
  static final ContentSourceRegistry localOnlyLaunch = ContentSourceRegistry(
    sources: [localSource],
  );

  /// Builds the registry from the one input that decides everything: the parsed
  /// API origin, or `null` for a launch without `API_BASE_URL`.
  ///
  /// `null` origin is a *mode*, not an error - the same reading
  /// `startupModeFor` documents, and `ContentSourceRegistryTest` asserts the
  /// two agree for every input, so neither can drift into treating a missing
  /// origin as a failure or a present-but-invalid one as a local launch.
  ///
  /// [webBaseUrl] is the origin that serves the source's public article
  /// pages. It is separate from the API origin on purpose - the two are
  /// different deployments - and it is optional: without it the source has no
  /// public page, and the share entry is not offered rather than sharing a
  /// link that cannot open.
  factory ContentSourceRegistry.forLaunch({
    required Uri? apiOrigin,
    Uri? webBaseUrl,
  }) {
    const local = localSource;
    if (apiOrigin == null) {
      // A fresh value, not the shared [localOnlyLaunch]: this registry's
      // remote entry can be replaced, and a shared one would let one
      // launch's switch change another's.
      return ContentSourceRegistry(sources: [local]);
    }
    return ContentSourceRegistry(
      sources: [
        nowaveContentSource(apiOrigin: apiOrigin, webBaseUrl: webBaseUrl),
        local,
      ],
    );
  }

  /// Replaces the remote entry with the one [apiOrigin] derives.
  ///
  /// The runtime backend switch (ADR 0012) changes what the app talks to, so
  /// the remote entry changes with it: the namespace the source line prints
  /// is the namespace the new stores write under, and the capabilities have
  /// to be derived by the same function that derived the first entry.
  ///
  /// The device sources do not move. The Local library holds the same rows
  /// whichever backend the app talks to, and a switch does not make them
  /// disappear.
  ///
  /// [webBaseUrl] is the origin that serves the source's public article
  /// pages. It is a separate deployment from the API origin, so it is passed
  /// in rather than taken from the entry being replaced.
  void replaceRemoteOrigin({required Uri apiOrigin, Uri? webBaseUrl}) {
    _remote = nowaveContentSource(
      apiOrigin: apiOrigin,
      webBaseUrl: webBaseUrl,
    );
  }

  /// Whether this launch can use [id].
  ///
  /// The question the assembly asks: a source's modules exist because the
  /// source does, and nothing else (P0-2's second half). Written as `source(id)
  /// != null` rather than a parallel field, so the answer cannot drift from the
  /// list it is derived from.
  bool isActivated(ContentSourceId id) => source(id) != null;

  /// The source with [id], or `null` when this launch cannot use it.
  ///
  /// `null` is the answer a caller must handle, which is the point: "there is
  /// no such source here" and "there is one, and it cannot do that" are
  /// different states, and conflating them is how a button that always fails
  /// gets shipped.
  ContentSource? source(ContentSourceId id) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// The source this launch is talking to.
  ///
  /// The remote one when the launch has one, the device one otherwise: a
  /// launch without a backend can only read its own rows. This is the source
  /// the app-level entry points (the search tab, the profile) belong to; a
  /// screen showing one article's content asks that article's source
  /// instead.
  ContentSource get activeSource {
    for (final source in sources) {
      if (source.isRemote) return source;
    }
    return sources.first;
  }

  /// What [id] can do, or nothing at all when this launch cannot use it.
  ContentSourceCapabilities capabilitiesFor(ContentSourceId id) =>
      source(id)?.capabilities ?? ContentSourceCapabilities.none;

  /// Whether any source needs the session restored before the first frame.
  bool get requiresSessionRestore =>
      sources.any((source) => source.capabilities.sessionRestoreAtBoot);

  /// Whether any source has app-level providers and routes to offer.
  bool get providesRemoteRoutes =>
      sources.any((source) => source.capabilities.remoteRoutes);

  /// Every namespace in use, for the tests that pin one per source.
  List<String> get namespaces => [
    for (final source in sources) source.namespace,
  ];

  /// One line for the log and the diagnostics report: which sources, and which
  /// namespace each owns. Contains no credentials, only origins.
  String describe() => sources
      .map(
        (source) =>
            '${source.id.wireName} -> ${source.namespace}'
            '${source.isRemote ? ' (remote)' : ' (device)'}',
      )
      .join(', ');
}
