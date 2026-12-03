/// The unusable-`API_BASE_URL` error the startup failure screen recognises.
///
/// It extends `StateError` because that is what this validation has always
/// thrown and callers assert on that type; the subclass only adds a way to be
/// recognised. `classifyStartupFailure` matches on it so the boot path can tell
/// "the compiled-in origin is not a usable origin" from "something else ended
/// startup" without reading message text - which is the only reason the failure
/// screen can offer a rebuild instruction for one cause and withhold it from
/// the others.
class ApiBaseUrlConfigError extends StateError {
  ApiBaseUrlConfigError(super.message);
}

/// Validates the compiled-in `API_BASE_URL` before anything uses it.
///
/// The value is a build-time define, so a bad one is a configuration mistake
/// that no retry can fix. Failing here - with the exact shape that is accepted -
/// is what lets the startup failure screen say something useful instead of
/// every request failing later with a URL error.
///
/// [value] is a plain `String`, and that is the contract, not a detail:
/// **whether an origin exists at all is not this function's decision.**
/// `startupModeFor` (ADR 0004) calls a missing or blank `API_BASE_URL` a
/// local-only launch - a working app, not a failure - and hands a value here
/// only once it is present. So a caller that has not chosen a mode cannot call
/// this at all, and the "not configured" branch this function used to carry is
/// gone rather than kept as a safety net: a second place treating missing as
/// fatal is exactly how the two halves drifted apart (the failure screen still
/// spoke that branch's language, and every other startup exception - a busy
/// store, a plugin that threw - inherited advice about a file they do not
/// need). A value that does reach this empty or blank is refused as malformed,
/// never accepted.
///
/// Throws [ApiBaseUrlConfigError] when [value] is not an absolute HTTP(S) URL
/// or carries a query or fragment.
Uri parseApiBaseUrlSetting(String value) {
  // Validate URL format (scheme + authority, no query or fragment).
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.hasScheme ||
      !uri.hasAuthority ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.query.isNotEmpty ||
      uri.fragment.isNotEmpty) {
    throw ApiBaseUrlConfigError(
      'Invalid API_BASE_URL: "$value". Must be a valid HTTP(S) origin '
      '(e.g., https://api.example.com) without a query or fragment.',
    );
  }
  return uri;
}
