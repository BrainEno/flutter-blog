import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:get_it/get_it.dart';

/// Records which content sources this launch can use, so boot, the router and
/// any later entry point ask one object instead of re-deriving the answer from
/// `API_BASE_URL` (ADR 0009).
///
/// Registered by the composition root through this function, like
/// `registerStartupMode`, because `lib/init_dependencies.dart` is allowed to
/// contain exactly one registration (`test/unit/core/
/// service_locator_registration_test.dart`). It also *returns* the value: the
/// same object decides which modules the launch assembles, and handing it back
/// is what keeps the composition root from building a second, disagreeing
/// registry to answer that question.
///
/// [apiOrigin] is the *parsed* origin, or `null` for a launch without
/// `API_BASE_URL`. Passing the parsed value is what keeps a malformed origin
/// from becoming a half-registered remote source: it throws in
/// `parseApiBaseUrlSetting` before this is ever called.
///
/// [webBaseUrl] is the parsed origin that serves the source's public article
/// pages. It is optional: without it the source has no public page, and the
/// share entry is not offered.
///
/// [apiOrigins] is the compiled-in allowlist of origins a runtime switch may
/// choose from (ADR 0012). It is registered next to the registry, because the
/// two answer the same question - "which backends does this build talk to" -
/// and a switch that consulted one and not the other would be a switch to
/// somewhere the publisher never named.
ContentSourceRegistry registerContentSources(
  GetIt locator, {
  required Uri? apiOrigin,
  Uri? webBaseUrl,
  String? apiOrigins,
}) {
  final registry = ContentSourceRegistry.forLaunch(
    apiOrigin: apiOrigin,
    webBaseUrl: webBaseUrl,
  );
  locator.registerSingleton<ContentSourceRegistry>(registry);
  if (apiOrigin != null) {
    locator.registerSingleton<ApiOriginAllowlist>(
      ApiOriginAllowlist.parse(raw: apiOrigins, defaultOrigin: apiOrigin),
    );
  }
  return registry;
}
