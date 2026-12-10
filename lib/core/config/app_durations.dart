/// Every duration the app *waits* for, in one place (#295).
///
/// A duration is one of two things: how the app moves, or how long it waits.
/// Motion comes from `NoWaveMotion` in `core/design/design_tokens.dart`. This
/// file owns the second kind - request and upload timeouts, probe windows,
/// boot bounds, debounces, dwell times and retention windows - so a change to
/// the timeout policy is one edit instead of a search across features.
///
/// The values are grouped by the question they answer, and each one carries
/// why it has the value it has. `test/unit/design/no_magic_durations_test.dart`
/// rejects a new `Duration(...)` literal anywhere else under `lib/`, except
/// for the few files whose durations are computed rather than configured.
abstract final class AppDurations {
  // --- Network ------------------------------------------------------------

  /// Each phase (send, body read) of an ordinary JSON exchange.
  static const Duration requestTimeout = Duration(seconds: 30);

  /// Each phase of a single media upload (#295 Q11, decided in round 4).
  ///
  /// `_request` applies the budget twice: once until the response headers
  /// arrive (the whole request body has to be sent and the server has to
  /// re-encode the image to WebP first), and once more to read the response.
  /// The first phase has to carry the largest image the server accepts,
  /// `AppLimits.mediaUploadMaxBytes` (8 MiB). Over a weak mobile uplink of
  /// `AppLimits.slowUplinkBytesPerSecond` (1 Mbit/s) that alone takes about
  /// 67 s; the ordinary 30 s budget would abort every image above roughly
  /// 3.7 MB on such a link and turn a slow success into a failure the user has
  /// to retry by hand. 90 s covers the transfer plus re-encode headroom while
  /// a stalled connection still fails inside a bound instead of hanging the
  /// editor. `app_config_test.dart` keeps this budget tied to the size limit.
  static const Duration mediaUploadTimeout = Duration(seconds: 90);

  /// A Notion import copies remote images server-side before it answers.
  static const Duration notionImportTimeout = Duration(minutes: 2);

  /// The longest the client waits when Notion asks it to wait.
  ///
  /// `Retry-After` on a rate-limited answer is Notion's own word for how long
  /// the shared quota needs, and it can be far longer than a minute: a
  /// workspace whose quota is gone says so for as long as it is gone. A
  /// reader's screen cannot wait an hour for a list, so the wait is capped
  /// here - and past the cap the client gives up and says the quota is spent
  /// rather than holding the screen open.
  static const Duration notionRetryAfterCap = Duration(seconds: 5);

  /// The client's own backoff when Notion did not say how long to wait.
  ///
  /// `Retry-After` is the only thing that knows how long a workspace's shared
  /// quota needs, but Notion does not always send it. This is what the client
  /// does instead: short enough that a reader is not kept waiting, long
  /// enough that the second attempt is not the same one again.
  static const Duration notionRetryBackoff = Duration(seconds: 1);

  /// The wait Notion asked for, in the seconds it named.
  ///
  /// `Retry-After` arrives as a number of seconds, and the number belongs to
  /// the server rather than to this app - so this is a conversion, not a
  /// configured wait. It is here rather than in the client because the wait
  /// is still one the app sits through, and because
  /// `test/unit/design/no_magic_durations_test.dart` keeps every duration
  /// out of the files that merely use one.
  ///
  /// [notionRetryAfterCap] is what bounds it: past the cap the client stops
  /// waiting rather than hold a reader's screen open for a spent quota.
  static Duration notionRetryAfter(int seconds) => Duration(seconds: seconds);

  /// The longest this client trusts a Notion import preview plan (#308).
  ///
  /// No-wave signs a plan for 15 minutes (`NOTION_IMPORT_PLAN_TTL_MS`). The
  /// client caps its own deadline at the same length measured from its own
  /// clock, so a server or device clock that runs ahead cannot stretch a plan
  /// past what the server would accept; the server's check stays authoritative.
  static const Duration notionImportPlanLifetime = Duration(minutes: 15);

  /// How long the health probe may take before the result is inconclusive.
  static const Duration healthProbeTimeout = Duration(seconds: 3);

  /// Quiet time after the last keystroke before the Local editor saves. Short
  /// enough that a crash loses a few words at most, long enough that a burst
  /// of typing is a single write.
  static const Duration localAutosaveDebounce = Duration(milliseconds: 800);

  /// How long a successful health probe is trusted. Deliberately short: a
  /// business request can still fail inside it.
  static const Duration healthProbeSuccessTtl = Duration(seconds: 2);

  /// The first backoff after a connection closed before a response; later
  /// retries double it and add up to the same amount of jitter.
  static const Duration connectionRetryInitialDelay = Duration(
    milliseconds: 500,
  );

  // --- Local storage ------------------------------------------------------

  /// How long an ordinary connection waits on a write lock before reporting
  /// it. The value is a policy, not a guess: it has to outlast a migration,
  /// which is one transaction over twenty-odd steps.
  static const Duration storageBusyTimeout = Duration(seconds: 5);

  /// The shorter wait used while *launching*, where the app would rather fail
  /// fast and try again than sit behind one long wait. Five of these still cost
  /// less than [storageBusyTimeout] does on its own, which is the whole reason
  /// the launch retry exists: it buys retries without buying latency.
  static const Duration storageLaunchProbeTimeout = Duration(milliseconds: 750);

  /// First pause between launch-open retries while another connection holds the
  /// write lock; later ones double it (capped) and add up to the same jitter.
  static const Duration databaseBusyRetryInitialDelay = Duration(
    milliseconds: 60,
  );

  // --- Session ------------------------------------------------------------

  /// How early an access token is refreshed before it expires.
  static const Duration sessionRefreshLead = Duration(seconds: 30);

  // --- Boot ---------------------------------------------------------------

  /// How long the cold-start session restore may hold back the first route.
  /// Normally it resolves well under a second; the bound only guards against
  /// a hung network so the app still becomes usable.
  static const Duration bootSessionRestore = Duration(seconds: 3);

  /// The language preference is one small row. Bounding it only keeps a
  /// corrupt store from delaying the app.
  static const Duration bootLanguageRestore = Duration(seconds: 2);

  /// The About page's package-info lookup. The diagnostics report must never
  /// wait on the platform channel; a slow lookup degrades the header instead.
  static const Duration packageInfoLookup = Duration(seconds: 2);

  // --- Input and feedback -------------------------------------------------

  /// The pause after the last keystroke before any search box queries.
  static const Duration searchDebounce = Duration(milliseconds: 300);

  /// Material's own display time for a snackbar; the app default.
  static const Duration snackBarDefault = Duration(milliseconds: 4000);

  /// Transient feedback the user can act on again right away.
  static const Duration snackBarShort = Duration(seconds: 2);

  /// The quiet period after the last edit before the editor saves a local
  /// draft. It only writes to the device, never to the server.
  static const Duration editorAutoSave = Duration(seconds: 2);

  /// How long the comment box waits after the last keystroke before keeping
  /// the unsent text; leaving the article or the app keeps it at once.
  static const Duration commentDraftSave = Duration(seconds: 1);

  // --- Retention and retry schedules --------------------------------------

  /// Diagnostics records older than this are dropped even when there is room.
  static const Duration diagnosticsMaxAge = Duration(hours: 24);

  /// The wait before each publish-queue retry: the first entry follows the
  /// first failure, and the last entry repeats for every later attempt.
  static const List<Duration> publishRetrySchedule = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 60),
    Duration(hours: 3),
  ];

  /// The publish-queue backoff after [attempts] failed attempts.
  static Duration publishRetryAfter(int attempts) {
    if (attempts < 0) return publishRetrySchedule.first;
    if (attempts >= publishRetrySchedule.length) {
      return publishRetrySchedule.last;
    }
    return publishRetrySchedule[attempts];
  }
}
