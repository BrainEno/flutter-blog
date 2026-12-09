import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/l10n/app_localizations.dart';

/// The sentence for a backend switch's outcome (ADR 0012).
///
/// The outcomes are a closed set, so the copy is a switch rather than a
/// lookup: a new outcome does not compile until it has a sentence, and no
/// outcome can fall through to a message that belongs to another one.
///
/// The outcomes are deliberately free of placeholders. What the reader needs
/// to know is *what happened*, not a restatement of the origin they can
/// already see on the screen that asked for the switch - and the one fact
/// the outcome does not carry (which origin) is the one the switch screen
/// shows.
String localizedBackendSwitchOutcome(
  AppLocalizations l10n,
  BackendSwitchOutcome outcome,
) {
  switch (outcome) {
    case BackendSwitchOutcome.switched:
      return l10n.backendSwitchOutcomeSwitched;
    case BackendSwitchOutcome.applyFailed:
      return l10n.backendSwitchOutcomeApplyFailed;
    case BackendSwitchOutcome.bufferNotSaved:
      return l10n.backendSwitchOutcomeBufferNotSaved;
    case BackendSwitchOutcome.sessionNotCleared:
      return l10n.backendSwitchOutcomeSessionNotCleared;
    case BackendSwitchOutcome.notAllowed:
      return l10n.backendSwitchOutcomeNotAllowed;
    case BackendSwitchOutcome.switchInProgress:
      return l10n.backendSwitchOutcomeSwitchInProgress;
  }
}
