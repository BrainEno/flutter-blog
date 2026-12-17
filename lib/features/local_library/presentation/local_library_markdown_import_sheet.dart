import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/l10n/tag_l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// Why one Markdown file, or the whole selection, did not come in.
///
/// Exhaustive on a dedicated enum, so a new refusal cannot ship without a sentence
/// and without the backup sheet having to describe codes it can never meet (see
/// [LocalArticleMarkdownIssue]). The English message the thrower carries stays in
/// the log.
String localMarkdownIssue(
  AppLocalizations l10n,
  LocalArticleMarkdownIssue issue,
) => switch (issue) {
  LocalArticleMarkdownIssue.tooLarge => l10n.localMarkdownIssueTooLarge,
  LocalArticleMarkdownIssue.notText => l10n.localMarkdownIssueNotText,
  LocalArticleMarkdownIssue.noContent => l10n.localMarkdownIssueNoContent,
  LocalArticleMarkdownIssue.wordDocument => l10n.localMarkdownIssueWord,
  LocalArticleMarkdownIssue.tooManyFiles => l10n.localMarkdownIssueTooManyFiles,
  LocalArticleMarkdownIssue.tooManyBytes => l10n.localMarkdownIssueTooManyBytes,
};

/// One row of the list of files that did not come in: which file, then why.
///
/// A function because two screens print it - the confirm sheet lists it before the
/// write, the notice area after - and an author who sees the same file described two
/// different ways starts wondering which one was true.
String localMarkdownRefusalLine(
  AppLocalizations l10n,
  LocalArticleMarkdownRefusal refusal,
) => '${refusal.fileName} - ${localMarkdownIssue(l10n, refusal.issue)}';

/// Asks the author to confirm what a batch of Markdown files would do.
///
/// The counts are the body of the sheet, in the order the risks fall: what will be
/// created, what is already there, what repeated inside the selection, and what was
/// refused - the last two listed by name, because an author who picked ninety files
/// and is told "87 articles" is entitled to know which three were not.
///
/// Unlike the backup sheet this one cannot overwrite anything: a Markdown id is a
/// digest of the article's own content, so every row here is either new or already
/// identical, and the only refusal shaped like a surprise is [collisions]. That is
/// worth saying out loud, because the sheet the author reached for this feature
/// before may have promised a replace.
Future<bool> showLocalLibraryMarkdownImportSheet(
  BuildContext context,
  LocalArticleMarkdownPlan plan,
) async {
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => _LocalLibraryMarkdownImportSheet(plan: plan),
  );
  return confirmed ?? false;
}

class _LocalLibraryMarkdownImportSheet extends StatelessWidget {
  const _LocalLibraryMarkdownImportSheet({required this.plan});

  final LocalArticleMarkdownPlan plan;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Both counts come from the plan, which is where the reading still knows them.
    final fallbackTag = localizedTag(l10n, LocalArticleCodec.fallbackTag);
    final datesFromFiles = plan.datesFromFiles;
    final tagged = plan.fallbackTagged;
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
                l10n.localMarkdownImportTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              l10n.localMarkdownImportHint,
              style: NoWaveTypography.meta(context),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              l10n.localMarkdownImportAdds(plan.toAdd),
              style: NoWaveTypography.meta(context),
            ),
            Text(
              l10n.localMarkdownImportAlreadyHere(plan.alreadyHere),
              style: NoWaveTypography.meta(context),
            ),
            Text(
              l10n.localMarkdownImportDuplicates(plan.duplicates.length),
              style: NoWaveTypography.meta(context),
            ),
            Text(
              l10n.localMarkdownImportRefused(plan.refusals.length),
              style: NoWaveTypography.meta(context),
            ),
            if (datesFromFiles > 0) ...[
              const SizedBox(height: NoWaveSpacing.small),
              Text(
                l10n.localMarkdownImportDateNote(datesFromFiles),
                style: NoWaveTypography.meta(context),
              ),
            ],
            if (tagged > 0) ...[
              const SizedBox(height: NoWaveSpacing.small),
              Text(
                l10n.localMarkdownImportTagNote(tagged, fallbackTag),
                style: NoWaveTypography.meta(context),
              ),
            ],
            const SizedBox(height: NoWaveSpacing.medium),
            // The standing consequence, not a one-off warning: content is what an
            // imported article *is*, so editing the file makes another one. Said
            // here rather than after the fact, because the only moment the author
            // can act on it is before agreeing.
            Text(
              l10n.localMarkdownImportEditedNote,
              style: NoWaveTypography.meta(context),
            ),
            if (plan.refusals.isNotEmpty) ...[
              const SizedBox(height: NoWaveSpacing.medium),
              for (final refusal in plan.refusals)
                Padding(
                  padding: const EdgeInsets.only(top: NoWaveSpacing.xs),
                  child: Text(
                    localMarkdownRefusalLine(l10n, refusal),
                    style: NoWaveTypography.meta(context),
                  ),
                ),
            ],
            if (plan.collisions.isNotEmpty) ...[
              const SizedBox(height: NoWaveSpacing.medium),
              NoWaveNotice(
                key: const ValueKey('local-markdown-import-collisions'),
                tone: NoWaveNoticeTone.warning,
                isLive: true,
                message: l10n.localMarkdownImportCollisions(
                  plan.collisions.length,
                ),
              ),
              for (final row in plan.collisions)
                Padding(
                  padding: const EdgeInsets.only(top: NoWaveSpacing.xs),
                  child: Text(
                    row.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            const SizedBox(height: NoWaveSpacing.large),
            NoWaveButton(
              key: const ValueKey('local-markdown-import-confirm'),
              label: l10n.localMarkdownImportConfirm(plan.toAdd),
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            NoWaveButton(
              key: const ValueKey('local-markdown-import-cancel'),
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
