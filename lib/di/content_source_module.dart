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
ContentSourceRegistry registerContentSources(
  GetIt locator, {
  required Uri? apiOrigin,
}) {
  final registry = ContentSourceRegistry.forLaunch(apiOrigin: apiOrigin);
  locator.registerSingleton<ContentSourceRegistry>(registry);
  return registry;
}
