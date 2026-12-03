import 'package:belog/core/storage/database_busy_retry.dart';
import 'package:belog/di/api_base_url_setting.dart';

/// Why startup stopped, as far as the launch path can tell.
///
/// The gate leaves this short list. A *missing* `API_BASE_URL` is deliberately
/// not on it: `startupModeFor` (ADR 0004) calls that a local-only launch, which
/// is a working app rather than a failure, so nothing downstream may treat
/// "no origin" as a reason to show a setup instruction. Before this type the
/// failure screen had one advice block for everything that was not a busy
/// store, and that block told a malformed origin and an unreadable database to
/// go copy `env.example.json` - the one response that cannot help either.
enum StartupFailureCause {
  /// Another connection holds the local store. Waiting or retrying clears it.
  storageBusy,

  /// `API_BASE_URL` is compiled in but unusable. Only a rebuild fixes it.
  configInvalid,

  /// Startup stopped somewhere else. The error's own text is the whole clue.
  unknown,
}

/// Decides the [StartupFailureCause] for a caught boot error.
///
/// Lives with the launcher rather than in the view, for the reason
/// `NoWaveBootApp` already states: the screen should not learn SQLite's or
/// `Uri`'s error text, and the storage layer already owns that vocabulary -
/// [isDatabaseBusy] is the same predicate the launch retry uses, so the two
/// cannot disagree about what counted as transient.
///
/// The order is the tie-break, and it is not arbitrary: an error that is both
/// busy-shaped and a config error is still the one that clears by itself, so it
/// gets the retry button rather than a rebuild instruction.
StartupFailureCause classifyStartupFailure(Object error) {
  if (isDatabaseBusy(error)) return StartupFailureCause.storageBusy;
  if (error is ApiBaseUrlConfigError) {
    return StartupFailureCause.configInvalid;
  }
  return StartupFailureCause.unknown;
}
