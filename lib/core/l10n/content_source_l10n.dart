import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/l10n/app_localizations.dart';

/// What each source is called on screen.
///
/// A switch over the ids rather than a `name` field on the source, because a
/// source's own record is core data and must not carry a sentence in either
/// language - the same reason `SourceSwitchRefusal` carries a code and not a
/// message. Being exhaustive is the point: adding a fourth `ContentSourceId`
/// does not compile until it has been given a name, so a new source cannot
/// arrive as a blank row in the switch sheet.
///
/// These names are the *kind*, not the identity: which backend or which
/// workspace is a namespace, and the screens that show one print it beside the
/// name rather than folding it into it (see `ContentSourceStatus`, whose whole
/// rule is that the namespace is the answer to "which one").
String sourceDisplayName(AppLocalizations l10n, ContentSourceId id) =>
    switch (id) {
      ContentSourceId.nowave => l10n.feedSourceNameNowave,
      ContentSourceId.notion => l10n.feedSourceNameNotion,
      ContentSourceId.local => l10n.feedSourceNameLocal,
    };

/// The sentence for a content-source switch's outcome (ADR 0013).
///
/// The copy is the one the Notion source screen already had for these four
/// answers (`notionSourceSwitch*`): every one of them is written about the
/// *switch* and not about Notion, and a second set of keys saying the same
/// thing twice is exactly the drift this repository keeps having to delete. The
/// key names are the older, narrower ones; renaming them would touch six call
/// sites and two tests for no change a reader could see, so they stay and this
/// note says so.
///
/// Exhaustive for the same reason `localizedBackendSwitchOutcome` is: a new
/// outcome cannot compile without a sentence, and no outcome can fall through to
/// a message that belongs to another one.
String localizedSourceSwitchOutcome(
  AppLocalizations l10n,
  SourceSwitchOutcome outcome,
) => switch (outcome) {
  SourceSwitchOutcome.switched => l10n.notionSourceSwitched,
  SourceSwitchOutcome.notConfigured => l10n.notionSourceNotConfigured,
  SourceSwitchOutcome.switchInProgress => l10n.notionSourceSwitchInProgress,
  SourceSwitchOutcome.failed => l10n.notionSourceSwitchFailed,
};
