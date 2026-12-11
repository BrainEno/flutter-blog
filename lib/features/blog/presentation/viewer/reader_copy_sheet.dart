import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/blog/presentation/viewer/article_copy_draft.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:flutter/material.dart';

/// Asks the reader to confirm what copying this article would do.
///
/// The sheet lists what will *not* come over, before anything is written. That is
/// the whole reason it exists: a copy that arrives in the library minus its
/// author, minus its cover and minus a couple of blocks is a different article,
/// and finding that out afterwards reads as a broken feature rather than as the
/// source's own limits.
///
/// Only an explicit confirm returns true. Dragging the sheet away is a "no" -
/// nothing is written, and no record is made, so the library is exactly as it was.
Future<bool> showReaderCopySheet(
  BuildContext context, {
  required LocalArticleCopyPlan plan,
}) async {
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => _ReaderCopySheet(plan: plan),
  );
  return confirmed ?? false;
}

class _ReaderCopySheet extends StatelessWidget {
  const _ReaderCopySheet({required this.plan});

  final LocalArticleCopyPlan plan;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final losses = localCopyLossLines(l10n, plan);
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
                l10n.localCopyTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(l10n.localCopyHint, style: NoWaveTypography.meta(context)),
            // One line per thing the copy cannot carry, and nothing for a source
            // that had none of them: a fixed disclaimer would teach the reader to
            // skip this block, and it is the block that needs to be read.
            if (losses.isNotEmpty) ...[
              const SizedBox(height: NoWaveSpacing.medium),
              for (final (index, line) in losses.indexed)
                Padding(
                  key: ValueKey('reader-copy-loss-$index'),
                  padding: const EdgeInsets.only(top: NoWaveSpacing.xs),
                  child: Text('• $line', style: NoWaveTypography.meta(context)),
                ),
            ],
            const SizedBox(height: NoWaveSpacing.large),
            NoWaveButton(
              key: const ValueKey('reader-copy-confirm'),
              // A copy that would change nothing says so on its own button, and
              // does not write a row to prove it.
              label: plan.kind == LocalArticleCopyKind.refresh
                  ? l10n.localCopyDoneRefreshed
                  : l10n.localCopyConfirm,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            NoWaveButton(
              key: const ValueKey('reader-copy-cancel'),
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
