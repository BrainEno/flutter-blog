/// Deep-link contract for articles (issue #21).
///
/// Two shapes are understood:
///
/// 1. `nowave://article/<slug>` - the custom scheme both platforms register.
///    It works today: no web origin, no hosted association files, no domain
///    verification. This is what the app can honestly claim.
/// 2. `https://<WEB_BASE_URL>/articles/<slug>` - the canonical web URL that
///    `articleWebUrl` hands to the share sheet. It is parsed here so a link
///    that *does* reach the app (app link / universal link once the
///    association files are deployed) lands on the same reader. Until then
///    the URL opens the web article, which is the documented fallback; the
///    host must match `WEB_BASE_URL`, so the app never hijacks a foreign
///    site's `/articles/...` path.
///
/// The shape itself is not written down here: it comes from
/// [PublicArticleLink], which the content source declares. This file only
/// knows how to turn a link into a location.
///
/// This file is pure Dart - no widgets, no router - so the mapping is unit
/// tested without pumping an app.
library;

import 'package:belog/core/content_source/public_article_link.dart';
import 'package:belog/core/secrets/app_secrets.dart';

/// Scheme registered in `android/app/src/main/AndroidManifest.xml` and
/// `ios/Runner/Info.plist`.
const String kArticleDeepLinkScheme = kNowaveDeepLinkScheme;

/// Host of the custom-scheme form. `nowave://article/<slug>` keeps the slug
/// in the first path segment, which is the shape a share sheet and a QR code
/// can carry without escaping slashes.
const String kArticleDeepLinkHost = kNowaveDeepLinkHost;

/// Path segment the no-wave web app serves article pages under.
const String kArticleWebPathSegment = kNowaveArticlePathSegment;

/// The no-wave link shape for this launch.
///
/// The web origin is optional: the custom scheme is registered by the
/// platform and opens the reader on its own, so a build without
/// `WEB_BASE_URL` still understands `nowave://article/<slug>` - it simply has
/// no public page to share.
PublicArticleLink nowaveArticleLink({String? webBaseUrl}) =>
    PublicArticleLink.nowave(
      _parseWebBase(webBaseUrl ?? AppSecrets.webBaseUrl),
    );

/// The in-app route for an incoming [uri], or null when the URI is not an
/// article deep link.
///
/// Null is the important answer: the router treats every other URL exactly as
/// before, so a link to an unknown scheme, a foreign host or a missing slug
/// keeps normal GoRouter behaviour (404 page with a way home) instead of
/// being rewritten into a fake article.
///
/// [webBaseUrl] overrides the configured `WEB_BASE_URL`, mirroring
/// `articleWebUrl`. [link] overrides the whole shape, which is how a source
/// with a public page of its own is resolved.
String? articleLocationFromDeepLink(
  Uri uri, {
  String? webBaseUrl,
  PublicArticleLink? link,
}) {
  final shape = link ?? nowaveArticleLink(webBaseUrl: webBaseUrl);
  final id = shape.articleIdFrom(uri);
  if (id == null) return null;
  return '/view/${Uri.encodeComponent(id)}';
}

/// Resolves the platform's initial route (`PlatformDispatcher.defaultRouteName`)
/// into the location the router should start at.
///
/// A cold start from a link hands the whole URL over as the initial route. It
/// is translated here, before the router exists, so the first frame is already
/// the article; anything that is neither an article deep link nor an in-app
/// path starts at the feed instead of showing a 404 the reader cannot explain.
String initialLocationForRoute(String? routeName) {
  final raw = routeName?.trim();
  if (raw == null || raw.isEmpty || raw == '/') return '/';
  final uri = Uri.tryParse(raw);
  if (uri == null) return '/';
  final deepLink = articleLocationFromDeepLink(uri);
  if (deepLink != null) return deepLink;
  return raw.startsWith('/') ? raw : '/';
}

/// The parsed web origin, or null when there is none to parse.
Uri? _parseWebBase(String? value) {
  final base = value?.trim();
  if (base == null || base.isEmpty) return null;
  final uri = Uri.tryParse(base);
  if (uri == null || uri.host.isEmpty) return null;
  return uri;
}
