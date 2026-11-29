/// What the app is allowed to talk to, decided before anything is wired.
///
/// The app used to have exactly one boot shape: `API_BASE_URL` must parse, or
/// `runBootSequence` throws and `StartupFailureApp` fills the screen. That was
/// right while no-wave was the only thing the app could do, and it became
/// wrong the moment the device itself became a content source (ADR-0003:
/// `requiresSignIn: false`): an author who wants to write offline still could
/// not open the app without a backend address.
///
/// The fix is not "make the compile-time check optional". It is to separate
/// two questions that were one sentence:
///
/// 1. **Is the compiled-in origin usable?** Still answered exactly once, by
///    `parseApiBaseUrlSetting`, and still fatal when an origin *is* present but
///    malformed - a typo in `env.json` must fail loudly rather than silently
///    turn a no-wave build into a local-only one.
/// 2. **Does this boot need no-wave?** Answered here, from the same compiled
///    value, and it decides which modules are wired.
///
/// `LocalOnlyBoot` therefore means "no origin was compiled in". It does **not**
/// mean "skip validation", "skip safe boot" or "skip origin reporting": the
/// release-safety property the old gate protected - a release build cannot
/// quietly talk to the wrong backend - is intact, because a release build with
/// no origin cannot reach any backend at all.
library;

import 'package:belog/di/api_base_url_setting.dart';

/// Which content sources this build boots with.
enum BootMode {
  /// No `API_BASE_URL` was compiled in: the device is the only source.
  ///
  /// Everything no-wave needs (the authenticated client, the session, the
  /// publish queue, the online library) is absent rather than present and
  /// failing. Local articles, local drafts and the reading of anything the
  /// device already stored keep working.
  localOnly,

  /// A valid origin is compiled in. Every no-wave feature works as before and
  /// the local source works beside it.
  nowave,
}

/// The outcome of reading the compiled configuration once, at boot.
///
/// [origin] is non-null exactly for [BootMode.nowave]; [localOnlyReason] is
/// non-null exactly for [BootMode.localOnly] and is written to the debug log
/// (never shown as a failure screen: nothing failed).
class BootConfiguration {
  const BootConfiguration._({
    required this.mode,
    required this.origin,
    required this.localOnlyReason,
  });

  final BootMode mode;

  /// The validated API origin, or null in local-only mode.
  final Uri? origin;

  /// Why this boot has no backend, phrased for the developer log.
  final String? localOnlyReason;

  bool get isNowaveEnabled => mode == BootMode.nowave;

  /// Reads [apiBaseUrl] (the compiled-in `String.fromEnvironment` value).
  ///
  /// Throws [StateError] - exactly what `parseApiBaseUrlSetting` threw before -
  /// when a non-empty value is malformed. A missing or empty value is not an
  /// error any more; it selects [BootMode.localOnly].
  factory BootConfiguration.fromCompiledValue(String? apiBaseUrl) {
    if (apiBaseUrl == null || apiBaseUrl.isEmpty) {
      return const BootConfiguration._(
        mode: BootMode.localOnly,
        origin: null,
        localOnlyReason:
            'API_BASE_URL is not compiled in; booting with the device as the '
            'only content source',
      );
    }
    // A value that *is* present must still be a valid origin: a typo in
    // env.json is a configuration mistake, not a request for local-only.
    final origin = parseApiBaseUrlSetting(apiBaseUrl);
    return BootConfiguration._(
      mode: BootMode.nowave,
      origin: origin,
      localOnlyReason: null,
    );
  }
}
