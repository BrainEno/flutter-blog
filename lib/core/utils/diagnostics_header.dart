/// Composes the sanitized preamble of the diagnostics report (issue #49).
///
/// Every field is coarse-grained on purpose: app identity, build flavor, OS
/// family and UI locale - exactly what a support conversation needs to
/// reproduce a failure, and nothing that identifies the user or the device.
/// The values are assembled from caller-owned constants; no free-form text
/// flows in from the network or the platform.
String buildDiagnosticsHeader({
  required String appName,
  required String version,
  required String buildMode,
  required String operatingSystem,
  String? osVersion,
  required String locale,
  String? apiOrigin,
  String? contentSources,
}) {
  return [
    'app $appName $version',
    'build $buildMode',
    'platform $operatingSystem'
        '${osVersion == null || osVersion.isEmpty ? '' : ' ($osVersion)'}',
    'locale $locale',
    // Which backend this build was compiled against, and whether that origin
    // needs cleartext (`describeApiOrigin`). "It cannot connect" is usually
    // answered here: a CI QA build carries `https://example.invalid`, and a
    // release/profile build cannot use a plain-HTTP origin at all.
    if (apiOrigin != null && apiOrigin.isNotEmpty) apiOrigin,
    // Which content sources this build actually wired, at namespace
    // granularity: "this build has no remote backend" and "it is pointed at
    // the wrong one" look identical from the origin line alone, and they need
    // opposite fixes. `ContentSourceRegistry.describe()` emits `id ->
    // namespace`, and a namespace is `scheme://host[:port]/base` - never a
    // credential, so nothing sensitive rides into a pasted report.
    if (contentSources != null && contentSources.isNotEmpty)
      'sources $contentSources',
  ].join('\n');
}
