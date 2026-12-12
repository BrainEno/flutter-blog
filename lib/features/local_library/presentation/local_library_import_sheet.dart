import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// What a refused or unreadable file means for the author, in their language.
///
/// Exhaustive on purpose: a new [LocalArticleFormatIssue] in the codec has to
/// get a sentence here before the app compiles, because a refusal the screen
/// cannot name is a shrug at the moment the author most needs an answer. The
/// codec's own English message stays in the log and is never shown.
String localLibraryImportIssue(
  AppLocalizations l10n,
  LocalArticleFormatIssue issue,
) => switch (issue) {
  LocalArticleFormatIssue.notABackup => l10n.localImportIssueNotABackup,
  LocalArticleFormatIssue.editedOrTruncated => l10n.localImportIssueEdited,
  LocalArticleFormatIssue.newerVersion => l10n.localImportIssueNewerVersion,
  LocalArticleFormatIssue.unknownAlgorithm =>
    l10n.localImportIssueUnknownAlgorithm,
  LocalArticleFormatIssue.malformed => l10n.localImportIssueMalformed,
  LocalArticleFormatIssue.tooLarge => l10n.localImportIssueTooLarge,
  LocalArticleFormatIssue.wordDocument => l10n.localImportIssueWord,
};

/// Asks the author to confirm what a backup file would do, and answers whether
/// they agreed.
///
/// Unlike the export sheet this one states its own cancel: dragging it away is
/// still a "no" (nothing pops, nothing is written), but a screen that writes to
/// the library also has to offer the plain "no" a thumb can find without
/// reasoning about gesture areas. Only an explicit confirm returns true, and it
/// is the only thing that can.
///
/// The list of rows that would be replaced is not truncated: a cap would hide
/// exactly the articles nobody would notice missing, and this sheet exists to
/// be read before something is overwritten.
Future<bool> showLocalLibraryImportSheet(
  BuildContext context,
  LocalArticleImportPlan plan,
) async {
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => _LocalLibraryImportSheet(plan: plan),
  );
  return confirmed ?? false;
}

class _LocalLibraryImportSheet extends StatelessWidget {
  const _LocalLibraryImportSheet({required this.plan});

  final LocalArticleImportPlan plan;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final replaced = [
      for (final entry in plan.entries)
        if (entry.kind == LocalArticleImportKind.update) entry.incoming.title,
    ];
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          NoWaveSpacing.page,
          NoWaveSpacing.large,
          NoWaveSpacing.page,
          NoWaveSpacing.section,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.localImportTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(l10n.localImportHint, style: NoWaveTypography.meta(context)),
            const SizedBox(height: NoWaveSpacing.medium),
            // Three numbers rather than one sentence, because they are three
            // different risks: adding cannot lose anything, replacing can, and
            // "already the same" is the reason a second import is a no-op.
            Text(
              l10n.localImportAdds(plan.added),
              style: NoWaveTypography.meta(context),
            ),
            Text(
              l10n.localImportReplaces(plan.updated),
              style: NoWaveTypography.meta(context),
            ),
            Text(
              l10n.localImportUnchanged(plan.unchanged),
              style: NoWaveTypography.meta(context),
            ),
            if (replaced.isNotEmpty) ...[
              const SizedBox(height: NoWaveSpacing.medium),
              Text(
                l10n.localImportReplacedHeader,
                style: NoWaveTypography.meta(
                  context,
                ).copyWith(color: scheme.onSurfaceVariant),
              ),
              for (final title in replaced)
                Padding(
                  padding: const EdgeInsets.only(top: NoWaveSpacing.xs),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            if (plan.checksumState == LocalArticleBackupChecksum.absent) ...[
              const SizedBox(height: NoWaveSpacing.medium),
              NoWaveNotice(
                key: const ValueKey('local-import-unproven'),
                tone: NoWaveNoticeTone.warning,
                isLive: true,
                message: l10n.localImportUnproven,
              ),
            ],
            const SizedBox(height: NoWaveSpacing.large),
            NoWaveButton(
              key: const ValueKey('local-import-confirm'),
              label: l10n.localImportConfirm,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            NoWaveButton(
              key: const ValueKey('local-import-cancel'),
              label: l10n.actionCancel,
              variant: NoWaveButtonVariant.quiet,
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
  }
}
