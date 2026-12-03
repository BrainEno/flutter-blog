import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:flutter/material.dart';

enum DraftRecoveryChoice { restore, discard, keepCurrent }

/// Asks before replacing the editor's current contents with a local draft.
///
/// [isOlderThanPublished] only qualifies the same-namespace case: the copy
/// variant below never compares against a published revision. Passing
/// [fromOtherBackend] switches the prompt to "this text lives under another
/// namespace", and to the two choices that are actually on offer there - there
/// is no discard, because deleting another namespace's row from this one is not
/// this screen's to do, and offering it would promise a button that cannot keep
/// its word.
Future<DraftRecoveryChoice?> showDraftRecoveryDialog(
  BuildContext context, {
  bool isOlderThanPublished = false,
  String? fromOtherBackend,
  void Function(Route<DraftRecoveryChoice> route)? onRouteCreated,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<DraftRecoveryChoice>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    builder: (context) => AlertDialog(
      title: Text(
        fromOtherBackend == null
            ? context.l10n.draftFoundTitle
            : context.l10n.draftOtherBackendTitle,
      ),
      content: Text(
        fromOtherBackend != null
            ? context.l10n.draftOtherBackendBody(fromOtherBackend)
            : isOlderThanPublished
                  ? context.l10n.draftOlderBody
                  : context.l10n.draftReplaceBody,
      ),
      actions: [
        NoWaveButton(
          label: context.l10n.draftKeepCurrent,
          variant: NoWaveButtonVariant.quiet,
          onPressed: () =>
              Navigator.pop(context, DraftRecoveryChoice.keepCurrent),
        ),
        // Discarding is the one choice here that destroys something the reader
        // cannot get back, so it carries the error colour - and it is offered
        // only for a draft this namespace owns.
        if (fromOtherBackend == null)
          NoWaveButton(
            label: context.l10n.draftDiscardAction,
            variant: NoWaveButtonVariant.destructive,
            onPressed: () =>
                Navigator.pop(context, DraftRecoveryChoice.discard),
          ),
        NoWaveButton(
          label: fromOtherBackend == null
              ? context.l10n.draftRestoreAction
              : context.l10n.draftCopyHereAction,
          variant: NoWaveButtonVariant.primary,
          onPressed: () => Navigator.pop(context, DraftRecoveryChoice.restore),
        ),
      ],
    ),
  );
  onRouteCreated?.call(route);
  return navigator.push(route);
}
