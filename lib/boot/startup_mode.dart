/// Which backends this launch can use. Decided once, before any feature
/// wiring, and registered in the container so every layer reads the same
/// answer.
enum StartupMode {
  /// `API_BASE_URL` is configured: the no-wave source is wired (the existing
  /// full app, with its session restore and auth guards).
  nowave,

  /// No `API_BASE_URL` was compiled in. Only the device-local source is
  /// wired: no network client, no session, no no-wave routes. The Local
  /// library stays fully usable.
  localOnly,
}

/// Chooses the startup mode from the compiled-in API origin.
///
/// An absent value is a *mode*, not an error: a build without a backend is
/// still a valid offline build. A present value is never downgraded here, so
/// a malformed origin still fails in `parseApiBaseUrlSetting` and is shown by
/// the startup failure screen. Nothing is swallowed.
StartupMode startupModeFor(String? apiBaseUrl) {
  final trimmed = apiBaseUrl?.trim();
  return trimmed == null || trimmed.isEmpty
      ? StartupMode.localOnly
      : StartupMode.nowave;
}
