import 'package:belog/di/api_base_url_setting.dart';

/// Which content surface this install may talk to.
///
/// The distinction is a startup decision, not a per-request one: what changes is
/// which collaborators exist at all. A build with no configured backend has a
/// local library and no session stack; a build with one has both. Keeping the
/// choice in one value - rather than in null checks spread across the boot path -
/// is what makes "the local library must work without no-wave" testable.
enum BootContentMode {
  /// No `API_BASE_URL` was compiled in: only the articles this device wrote.
  ///
  /// This is a supported configuration, not a broken one. The app starts, the
  /// local library works, and nothing in the container can raise an HTTP
  /// request because no client exists to raise it with.
  localOnly,

  /// A validated no-wave origin: the feed, the account features, and the local
  /// library alongside them.
  noWave,
}

/// The resolved startup plan.
class BootPlan {
  /// A build that talks to the no-wave backend at [origin].
  const BootPlan.noWave(Uri origin)
    : mode = BootContentMode.noWave,
      apiBaseUrl = origin;

  /// A build with no remote to reach: the local library only.
  const BootPlan.localOnly()
    : mode = BootContentMode.localOnly,
      apiBaseUrl = null;

  final BootContentMode mode;

  /// The validated origin, or null when there is no remote at all.
  final Uri? apiBaseUrl;

  /// Whether the no-wave stack was built.
  bool get hasRemoteApi => mode == BootContentMode.noWave;

  /// The origin every no-wave collaborator was built against.
  ///
  /// Asking a local-only plan for it is a wiring bug, and it fails here with the
  /// reason rather than handing a caller a null to swallow.
  Uri requireApiBaseUrl() {
    final origin = apiBaseUrl;
    if (origin != null) return origin;
    throw StateError(
      'This build has no configured API origin; only the local library is '
      'available. Set API_BASE_URL to enable the no-wave source.',
    );
  }

  /// Resolves the plan from the compiled-in value.
  ///
  /// * absent or blank - [BootContentMode.localOnly], because "this install
  ///   never talks to no-wave" is a configuration, not a defect;
  /// * present but malformed - the same [StateError] as always, carrying the
  ///   command that fixes it. Swallowing a typo would turn a one-line mistake
  ///   into an app that quietly connects to nothing, which is worse for the
  ///   person who deployed it than a startup screen that says so.
  static BootPlan resolve({String? apiBaseUrl}) {
    if (apiBaseUrl == null || apiBaseUrl.trim().isEmpty) {
      return const BootPlan.localOnly();
    }
    return BootPlan.noWave(parseApiBaseUrlSetting(apiBaseUrl));
  }
}
