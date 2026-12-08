/// The custom scheme the no-wave build registers on both platforms.
const String kNowaveDeepLinkScheme = 'nowave';

/// The parsed public web origin, or null when none is configured or the
/// configured value is not a usable origin.
///
/// A `WEB_BASE_URL` that cannot be parsed is not an error: it simply means
/// the source has no public page, and the share entry stays hidden rather
/// than sharing a link that cannot open.
Uri? parseWebBaseUrl(String? value) {
  final base = value?.trim();
  if (base == null || base.isEmpty) return null;
  final uri = Uri.tryParse(base);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  return uri;
}

/// The host segment of the custom-scheme form: `nowave://article/<id>`.
const String kNowaveDeepLinkHost = 'article';

/// The path segment the public web app serves its article pages under.
const String kNowaveArticlePathSegment = 'articles';

/// How one content source's articles are addressed outside the app.
///
/// A source declares its own public shape - the web origin that serves its
/// article pages, the path segment they live under, and the custom scheme
/// that opens them in this app - and every consumer reads it from here
/// instead of assuming the no-wave one.
///
/// The point is ADR 0003's rule applied to links: the share sheet, the
/// deep-link parser and the router used to *know* the no-wave shape
/// (`/articles/<slug>` on `WEB_BASE_URL`, `nowave://article/<slug>`), so a
/// second source could not have an article page of its own without every one
/// of them growing a branch. Here the shape is data, declared once by the
/// source that owns it, and a source with no public page simply has none.
class PublicArticleLink {
  /// The no-wave source's public shape: its web deployment serves article
  /// pages under `/articles`, and the custom scheme opens them in this app.
  ///
  /// The one place the no-wave shape is written down. Everything else - the
  /// share sheet, the deep-link parser, the reader's share entry - reads it
  /// from the source declaration, so a second source declares its own shape
  /// instead of these lines growing a branch.
  ///
  /// [webBaseUrl] may be null: the custom scheme is registered by the
  /// platform and works without a web deployment, but without a web origin
  /// there is no public page to share.
  const PublicArticleLink.nowave(Uri? webBaseUrl)
    : webBaseUrl = webBaseUrl,
      pathSegment = kNowaveArticlePathSegment,
      deepLinkScheme = kNowaveDeepLinkScheme,
      deepLinkHost = kNowaveDeepLinkHost;

  const PublicArticleLink({
    required this.webBaseUrl,
    required this.pathSegment,
    required this.deepLinkScheme,
    required this.deepLinkHost,
  });

  /// The origin (and optional base path) that serves the public article
  /// pages. Never carries credentials. Null when the source has no public
  /// page, which is different from having one: the deep-link form still
  /// works.
  final Uri? webBaseUrl;

  /// The path segment the article pages live under, e.g. `articles`.
  final String pathSegment;

  /// The custom scheme registered by the platform for this app.
  final String deepLinkScheme;

  /// The host segment of the custom-scheme form, e.g. `article`.
  final String deepLinkHost;

  /// Whether this source's articles have a public page at all.
  bool get hasWebPage => webBaseUrl != null;

  /// The canonical public URL of [id], or null when the id is unusable or
  /// the source has no public page.
  ///
  /// Null is the important answer: a link that cannot open must not be
  /// shared, and the share entry hides rather than handing out a URL that
  /// leads nowhere.
  Uri? articleUrl(String id) {
    final base = webBaseUrl;
    final trimmed = id.trim();
    if (base == null || trimmed.isEmpty) return null;
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      pathSegments: [
        ...base.pathSegments.where((segment) => segment.isNotEmpty),
        pathSegment,
        trimmed,
      ],
    );
  }

  /// The deep link that opens [id] in this app, or null.
  Uri? deepLink(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;
    return Uri(
      scheme: deepLinkScheme,
      host: deepLinkHost,
      pathSegments: [trimmed],
    );
  }

  /// The article id an incoming [uri] points at, or null when it is not one
  /// of this source's article links.
  ///
  /// Two shapes are understood, and only these two:
  ///
  /// 1. `<scheme>://<host>/<id>` - the custom scheme both platforms
  ///    register. It needs no web origin, no hosted association files and no
  ///    domain verification, which is what the app can honestly claim.
  /// 2. `https://<webBaseUrl>/<pathSegment>/<id>` - the canonical web URL
  ///    the share sheet hands out. It is parsed here so a link that *does*
  ///    reach the app (app link / universal link once the association files
  ///    are deployed) lands on the same reader. Until then the URL opens the
  ///    web article, which is the documented fallback; the host must match the
  ///    source's own web origin, so the app never hijacks a foreign site's
  ///    article path.
  String? articleIdFrom(Uri uri) {
    return _idFromCustomScheme(uri) ?? _idFromWebUrl(uri);
  }

  String? _idFromCustomScheme(Uri uri) {
    if (uri.scheme.toLowerCase() != deepLinkScheme.toLowerCase()) return null;
    var segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (uri.host == deepLinkHost) {
      // `<scheme>://<host>/<id>`
    } else if (uri.host.isEmpty &&
        segments.isNotEmpty &&
        segments.first == deepLinkHost) {
      // `<scheme>:///<host>/<id>`
      segments = segments.sublist(1);
    } else {
      return null;
    }
    if (segments.length != 1) return null;
    return _usableId(segments.single);
  }

  String? _idFromWebUrl(Uri uri) {
    final base = webBaseUrl;
    if (base == null) return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    if (base.host.toLowerCase() != uri.host.toLowerCase()) return null;

    final baseSegments = base.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.length != baseSegments.length + 2) return null;
    for (var i = 0; i < baseSegments.length; i++) {
      if (segments[i] != baseSegments[i]) return null;
    }
    if (segments[baseSegments.length] != pathSegment) return null;
    return _usableId(segments.last);
  }

  /// Ids address a public article. Anything empty, overlong or containing
  /// whitespace cannot be one, so it is refused rather than turned into a
  /// request.
  static String? _usableId(String value) {
    final id = value.trim();
    if (id.isEmpty || id.length > 200) return null;
    if (RegExp(r'\s').hasMatch(id)) return null;
    if (id == '.' || id == '..') return null;
    return id;
  }
}
