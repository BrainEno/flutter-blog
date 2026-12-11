import 'package:belog/core/content_source/content_source.dart';
import 'package:flutter/foundation.dart';

/// The sources this launch can use, and which one it is talking to.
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
///
/// **Several sources, one of them active.** A launch can hold more than one
/// remote source - the no-wave backend and a Notion workspace both answer
/// "where does this app read from" - and only one of them is the one the app
/// is reading *now*. That is what [activeTarget] names, and it is a target
/// (a source *and* an identity inside it) rather than an origin, because an
/// origin cannot tell two Notion workspaces apart.
class ContentSourceRegistry {
  ContentSourceRegistry({
    required List<ContentSource> sources,
    ContentSourceTarget? activeTarget,
  }) : _sources = List<ContentSource>.unmodifiable(sources),
       _activeTarget = activeTarget;

  /// The sources present on this launch, in a stable order.
  ///
  /// The servers come first and the device library comes last: the order
  /// is the order the sources were wired in, and a source that is
  /// reconfigured keeps the place it had. The device library is the fallback
  /// the app falls back to, not a peer of the servers it reads from.
  ///
  /// Local is always listed - a launch that got as far as building its
  /// container has an open database, and if it had not, startup would have
  /// failed with the storage error instead. `AppDatabase.openForLaunch` is what
  /// upholds that, and `docs/sqlite-storage.md` records why the boot path
  /// probes rather than defers.
  List<ContentSource> get sources => _sources;

  /// Every source this launch holds, in a stable order.
  ///
  /// A launch can hold two remote sources at once: the no-wave backend stays
  /// wired while the reader reads a Notion workspace, because switching to
  /// Notion must not sign the reader out of the backend (ADR 0012's rule,
  /// applied to a second source). The *active* one is [activeSource]; the
  /// other one is still there, still signed in, and still holding its rows.
  List<ContentSource> _sources;

  /// Which source the app is talking to, and which one of it.
  ///
  /// Null when the launch has not decided - a registry that was built
  /// without a target answers [activeSource] by falling back to the first
  /// remote source, and then to the first source of all.
  ContentSourceTarget? _activeTarget;

  /// The target the app is talking to, or null when it has not decided.
  ContentSourceTarget? get activeTarget => _activeTarget;

  /// Notifies when the app's answer to "which source is this" changes.
  ///
  /// The registry is the one place that knows, and the readers that follow
  /// the source - the reading marks, the routes - have to hear about the
  /// change the moment it happens. A switch that rebuilt the tree around a
  /// router that still answered with the *old* source's capabilities would
  /// offer the old source's entry points under the new source's articles.
  ///
  /// A counter rather than the source itself: [ContentSource] has no
  /// equality of its own, so a notifier of the source would say "changed"
  /// for every copy that means the same thing, and a listener reads the
  /// answer from [activeSource] anyway.
  final ValueNotifier<int> _activeSourceChanges = ValueNotifier<int>(0);

  /// Notifies when the app's answer to "which source is this" changes.
  ///
  /// The signal covers everything a reader of the registry has to react to:
  /// which source is active, which one of it, and what it can do.
  ValueListenable<int> get activeSourceChanges => _activeSourceChanges;

  /// Says that the active source changed, so the readers that follow it
  /// reload rather than keep answering with the source that was left.
  void _publishActiveSourceChange() {
    _activeSourceChanges.value = _activeSourceChanges.value + 1;
  }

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
    target: ContentSourceTarget.local,
    capabilities: ContentSourceCapabilities.none,
  );

  /// The registry of a launch with no `API_BASE_URL`.
  ///
  /// `[localSource]` and nothing else: which repositories a launch assembles is
  /// this list's business, not a branch that knows about offline mode.
  ///
  /// A shared value, so a test can name the shape it is wiring without
  /// inventing an origin. A *launch* builds its own registry through
  /// [forLaunch] instead of taking this one, because a registry's active
  /// target can be replaced and a shared value must not be one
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
      // active target can be replaced, and a shared one would let one
      // launch's switch change another's.
      return ContentSourceRegistry(sources: [local]);
    }
    final nowave = nowaveContentSource(
      apiOrigin: apiOrigin,
      webBaseUrl: webBaseUrl,
    );
    return ContentSourceRegistry(
      sources: [nowave, local],
      // The launch starts on the backend it was built for: the target is
      // named from the start, so "which source is active" has one answer
      // rather than "the first remote one, unless something changed".
      activeTarget: nowave.target,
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
  ///
  /// The *other* remote sources do not move either: a Notion workspace stays
  /// wired while the backend behind it changes, which is the whole point of
  /// keeping the sources apart.
  void replaceRemoteOrigin({required Uri apiOrigin, Uri? webBaseUrl}) {
    final replacement = nowaveContentSource(
      apiOrigin: apiOrigin,
      webBaseUrl: webBaseUrl,
    );
    _replace(replacement);
    // The active target follows the origin it names: after the switch the
    // app is on the new backend, and a target that still named the old one
    // would point at a source this registry no longer holds.
    final active = _activeTarget;
    if (active != null && active.sourceId == ContentSourceId.nowave) {
      _activeTarget = replacement.target;
    }
    // The rows of the backend are filed under its namespace, and the
    // namespace just moved: a reader that follows the active source has to
    // hear about it, or it keeps answering with the old origin's rows.
    _publishActiveSourceChange();
  }

  /// Adds a source, or replaces the one with the same id.
  ///
  /// The Notion source arrives this way: the reader points the app at a
  /// workspace, and the workspace becomes a source this launch holds. A
  /// second source with the same id replaces the first - a workspace that is
  /// reconfigured is the same source with a new data source, not two
  /// sources.
  ///
  /// **A source that is replaced *while it is the active one* changes what
  /// the app reads from**, and the readers that follow the active source have
  /// to hear about it. The active target follows the replacement: a target
  /// that named the source before it was reconfigured would name a source
  /// this registry no longer holds, and the app would read from one place
  /// while believing it reads from another.
  void addSource(ContentSource source) {
    final replaced = _replace(source);
    final active = _activeTarget;
    if (replaced == null || active == null) return;
    if (active.sourceId != replaced.id) return;
    // The same source, reconfigured. The app keeps reading from it - and
    // the active target follows the replacement, because a target that
    // named the source before it was reconfigured would name a source this
    // registry no longer holds, and the app would read from one place
    // while believing it reads from another.
    final moved = active != source.target;
    if (moved) _activeTarget = source.target;
    // Announced only when the answer really changed. Re-registering the
    // same workspace with the same data source changes nothing - the
    // capabilities of a source come from its id, so they come back the
    // same - and a reader that follows the active source must not be told
    // about a switch that did not happen.
    if (!moved && identical(replaced.capabilities, source.capabilities)) {
      return;
    }
    _publishActiveSourceChange();
  }

  /// Replaces the entry with the same id, or adds one where there is none.
  ///
  /// **A replacement keeps its place.** The source being replaced is the
  /// same source, only reconfigured - a workspace that now reads a different
  /// data source, or a backend that now answers on a different origin - so
  /// the list it sits in does not change shape, and the order the screen
  /// prints is the order the sources were wired in.
  ///
  /// **A new source joins the remote group, in front of the device
  /// sources.** The Local library is not a peer of the servers the app reads
  /// from: it is the fallback it falls back to, and it is always listed
  /// last. So a launch that wired the backend and then pointed itself at a
  /// workspace lists `nowave`, `notion`, `local` - not `nowave`, `local`,
  /// `notion`, which would put the device library in the middle of the
  /// servers.
  ///
  /// Returns the source it replaced, or null when there was none.
  ContentSource? _replace(ContentSource source) {
    final next = <ContentSource>[];
    ContentSource? replaced;
    for (final existing in _sources) {
      if (existing.id == source.id) {
        next.add(source);
        replaced = existing;
        continue;
      }
      next.add(existing);
    }
    if (replaced == null) {
      // The device source is the boundary the new source goes in front of.
      final device = next.indexWhere((existing) => existing.isDevice);
      if (device < 0) {
        next.add(source);
      } else {
        next.insert(device, source);
      }
    }
    _sources = List<ContentSource>.unmodifiable(next);
    return replaced;
  }

  /// Points the launch at [target].
  ///
  /// The target has to name a source this registry holds: activating a
  /// source that is not there would leave the app reading from one place
  /// while believing it reads from another, and the two answers would reach
  /// the screen separately.
  ///
  /// **Announced once per change, not once per call.** Pointing the launch at
  /// the target it is already on is not a change, so it says nothing: the
  /// switch wiring names the target before the tree is rebuilt (so the
  /// rebuilt router captures the new capabilities), and the readers that
  /// follow the active source - the reading marks - must not be told twice
  /// about one switch. A second announcement would clear the marks twice and
  /// read the history twice.
  ///
  /// The registry announces the move wherever it comes from: a switch that
  /// names a target, or a re-registration that replaced the workspace the
  /// app was reading.
  void activate(ContentSourceTarget target) {
    if (sourceForTarget(target) == null) {
      throw StateError(
        'cannot activate ${target.wireName}: this launch does not hold that '
        'source.',
      );
    }
    if (_activeTarget == target) return;
    _activeTarget = target;
    // The app reads from somewhere else now. Everything that follows the
    // active source - the reading marks, the routes - has to hear about it,
    // and it has to hear about it *now*: a tree that comes back before the
    // registry says so would be built around the source that was left.
    _publishActiveSourceChange();
  }

  /// Whether this launch can use [id].
  ///
  /// The question the assembly asks: a source's modules exist because the
  /// source does, and nothing else (P0-2's second half). Written as `source(id)
  /// != null` rather than a parallel field, so the answer cannot drift from
  /// the list it is derived from.
  bool isActivated(ContentSourceId id) => source(id) != null;

  /// The source with [id], or `null` when this launch cannot use it.
  ///
  /// `null` is the answer a caller must handle, which is the point: "there is
  /// no such source here" and "there is one, and it cannot do that" are
  /// different states, and conflating them is how a button that always fails
  /// gets shipped.
  ContentSource? source(ContentSourceId id) {
    for (final source in _sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// The source [target] names, or null when this launch does not hold it.
  ContentSource? sourceForTarget(ContentSourceTarget target) {
    for (final source in _sources) {
      if (source.target == target) return source;
    }
    return null;
  }

  /// The source this launch is talking to.
  ///
  /// The one the active target names. A registry that has not decided yet
  /// answers with the first remote source, and a launch without one answers
  /// with the first source of all: this is the source the app-level entry
  /// points (the search tab, the profile) belong to; a screen showing one
  /// article's content asks that article's source instead.
  ContentSource get activeSource {
    final target = _activeTarget;
    if (target != null) {
      final source = sourceForTarget(target);
      if (source != null) return source;
    }
    final remote = _remoteOf(_sources);
    if (remote != null) return remote;
    return _sources.first;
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
