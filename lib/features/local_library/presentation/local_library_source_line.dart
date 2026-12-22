import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/design/components/no_wave_pressable.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// The one line on the Local library that says where this list comes from.
///
/// The screen already carries `localLibraryAccountNote` ("works offline, saved
/// on this device"), which is the *saving* half of the question. What was
/// missing is the half that only a build can answer: whether there is also a
/// remote content source here at all. Two builds of this app look identical and
/// differ in exactly that, so the row names the backend or active Notion
/// workspace by its namespace when present, and says plainly that there is none
/// otherwise.
///
/// When [onTap] is supplied, the line becomes an interactive affordance with a
/// swap icon so authors can jump straight into the content source configuration
/// or switcher sheet.
class LocalLibrarySourceLine extends StatelessWidget {
  const LocalLibrarySourceLine({super.key, required this.status, this.onTap});

  final ContentSourceStatus status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      localLibrarySourceLine(context.l10n, status),
      key: const ValueKey('local-source-line'),
    );
    final tap = onTap;
    if (tap == null) return text;

    final scheme = Theme.of(context).colorScheme;
    return NoWavePressable(
      key: const ValueKey('local-source-line-action'),
      sink: false,
      onTap: tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: NoWaveSpacing.xs),
        child: Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: NoWaveSpacing.xs),
            Icon(
              Icons.swap_horiz,
              size: NoWaveIconSize.inline,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// The copy itself, as a function, so every branch is testable without a
/// database - the same shape `localLibraryExportName` uses for the export
/// sheet, where the sentence is the whole product.
String localLibrarySourceLine(
  AppLocalizations l10n,
  ContentSourceStatus status,
) {
  final remote = status.remoteNamespace;
  if (remote != null) {
    return l10n.localLibrarySourceLineBackend(remote);
  }
  if (status.readsNotion) {
    final workspace = status.activeNamespace;
    if (workspace != null && workspace.isNotEmpty) {
      return l10n.localLibrarySourceLineNotion(workspace);
    }
  }
  return l10n.localLibrarySourceLineDeviceOnly;
}
