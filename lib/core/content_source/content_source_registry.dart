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
  const ContentSourceRegistry({required this.sources});

  /// The sources present on this launch, in a stable order.
  ///
  /// Local is always listed - a launch that got as far as building its
  /// container has an open database, and if it had not, startup would have
  /// failed with the storage error instead. `AppDatabase.openForLaunch` is what
  /// upholds that, and `docs/sqlite-storage.md` records why the boot path
  /// probes rather than defers.
  final List<ContentSource> sources;

  /// Builds the registry from the one input that decides everything: the parsed
  /// API origin, or `null` for a launch without `API_BASE_URL`.
  ///
  /// `null` origin is a *mode*, not an error - the same reading
  /// `startupModeFor` documents, and `ContentSourceRegistryTest` asserts the
  /// two agree for every input, so neither can drift into treating a missing
  /// origin as a failure or a present-but-invalid one as a local launch.
  factory ContentSourceRegistry.forLaunch({required Uri? apiOrigin}) {
    final local = ContentSource(
      id: ContentSourceId.local,
      namespace: contentSourceNamespaceFor(
        id: ContentSourceId.local,
        origin: null,
      ),
      capabilities: ContentSourceCapabilities.none,
    );
    if (apiOrigin == null) {
      return ContentSourceRegistry(sources: [local]);
    }
    return ContentSourceRegistry(
      sources: [
        ContentSource(
          id: ContentSourceId.nowave,
          namespace: contentSourceNamespaceFor(
            id: ContentSourceId.nowave,
            origin: apiOrigin,
          ),
          capabilities: ContentSourceCapabilities.nowave,
          origin: apiOrigin,
        ),
        local,
      ],
    );
  }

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
