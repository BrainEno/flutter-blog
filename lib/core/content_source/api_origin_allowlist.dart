import 'package:belog/core/content_source/content_source.dart';

/// The origins a build may talk to at runtime (ADR 0012).
///
/// The list is compiled in, exactly like `API_BASE_URL`, and the runtime
/// switch can only pick from it. Free text would let a released build be
/// pointed at any server, which would send the reader's credentials to an
/// address nobody reviewed - so the flexibility is limited to the set the
/// publisher has already vetted. A build with one origin has no choice to
/// make, and offers no switch.
///
/// Every entry is validated with the same rules as `API_BASE_URL`: an
/// absolute HTTP(S) origin without credentials, query or fragment. The
/// launch's own origin must be among them - a build that cannot reach its
/// default is a configuration mistake, not a mode.
class ApiOriginAllowlist {
  const ApiOriginAllowlist({
    required this.origins,
    required this.defaultOrigin,
  });

  /// The origins the build may use, the launch's own first.
  final List<Uri> origins;

  /// The origin the launch starts with.
  final Uri defaultOrigin;

  /// Whether the build may switch at all.
  ///
  /// One origin is not a choice: there is nothing to pick, so the switch
  /// entry is not offered.
  bool get canSwitch => origins.length > 1;

  /// Whether [origin] is one of the allowed origins.
  ///
  /// Compared by the namespace the storage layer uses, so two spellings of
  /// the same backend (a trailing slash, a default port) are one target and
  /// a different path is not.
  bool allows(Uri origin) =>
      origins.any((allowed) => _sameTarget(allowed, origin));

  /// The allowlist of a build.
  ///
  /// [raw] is the compiled-in comma-separated list. An absent or empty list
  /// means the build has exactly one origin: the one it starts with.
  ///
  /// Throws [ArgumentError] when an entry is not a usable origin, or when the
  /// launch's own origin is missing from the list. Both are configuration
  /// mistakes, and a switch that silently ignored them would point the app
  /// at a backend the publisher never named.
  factory ApiOriginAllowlist.parse({
    required String? raw,
    required Uri defaultOrigin,
  }) {
    final entries = (raw ?? '')
        .split(',')
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList();
    if (entries.isEmpty) {
      return ApiOriginAllowlist(
        origins: [defaultOrigin],
        defaultOrigin: defaultOrigin,
      );
    }
    final parsed = <Uri>[];
    for (final entry in entries) {
      final uri = _parseOrigin(entry);
      if (!parsed.any((existing) => _sameTarget(existing, uri))) {
        parsed.add(uri);
      }
    }
    if (!parsed.any((existing) => _sameTarget(existing, defaultOrigin))) {
      throw ArgumentError.value(
        raw,
        'API_ORIGINS',
        'must contain the origin the build starts with',
      );
    }
    // The launch's own origin comes first, so `origins.first` is it and the
    // switcher does not have to look for it.
    return ApiOriginAllowlist(
      origins: [
        defaultOrigin,
        for (final uri in parsed)
          if (!_sameTarget(uri, defaultOrigin)) uri,
      ],
      defaultOrigin: defaultOrigin,
    );
  }

  /// Whether two origins name the same backend.
  static bool _sameTarget(Uri a, Uri b) =>
      contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: a) ==
      contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: b);

  static Uri _parseOrigin(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError.value(
        value,
        'API_ORIGINS',
        'must be an HTTP(S) origin without credentials, query or fragment',
      );
    }
    // The namespace rule refuses what the origin rule accepts, and its
    // message is the one this app already shows for a bad API_BASE_URL.
    contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: uri);
    return uri;
  }
}
