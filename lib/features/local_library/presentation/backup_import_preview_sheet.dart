import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_backup_diff_planner.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [BackupImportPreviewSheet].
class BackupImportPreviewLabels {
  const BackupImportPreviewLabels({
    this.title = 'Preview backup import',
    this.subtitle =
        'Inspect how each archived article will be merged before writing to your library.',
    this.checksumVerifiedLabel = 'Checksum verified',
    this.checksumUnverifiedLabel = 'Unverified checksum',
    this.policySectionTitle = 'Collision policy',
    this.summarySectionTitle = 'Planned changes',
    this.itemsSectionTitle = 'Articles in backup',
    this.skipExistingLabel = 'Skip existing',
    this.overwriteNewerLabel = 'Overwrite older only',
    this.keepBothLabel = 'Keep both as copy',
    this.manualReviewLabel = 'Require manual review',
    this.insertNewLabel = 'New',
    this.overwriteLabel = 'Overwrite',
    this.copyLabel = 'Copy',
    this.skipLabel = 'Skip',
    this.unchangedLabel = 'Unchanged',
    this.reviewLabel = 'Needs review',
    this.confirmAction = 'Apply import plan',
    this.cancelAction = 'Cancel',
    this.emptyBackupMessage = 'This backup contains no articles.',
  });

  final String title;
  final String subtitle;
  final String checksumVerifiedLabel;
  final String checksumUnverifiedLabel;
  final String policySectionTitle;
  final String summarySectionTitle;
  final String itemsSectionTitle;
  final String skipExistingLabel;
  final String overwriteNewerLabel;
  final String keepBothLabel;
  final String manualReviewLabel;
  final String insertNewLabel;
  final String overwriteLabel;
  final String copyLabel;
  final String skipLabel;
  final String unchangedLabel;
  final String reviewLabel;
  final String confirmAction;
  final String cancelAction;
  final String emptyBackupMessage;
}

/// Presents a non-destructive dry-run preview for importing a [LocalArticleBackup].
///
/// Returns the finalized [BackupImportPlan] when the author confirms, or `null`
/// if dismissed.
Future<BackupImportPlan?> showBackupImportPreviewSheet(
  BuildContext context, {
  required LocalArticleBackup backup,
  required List<LocalArticle> existingArticles,
  BackupCollisionPolicy initialPolicy = BackupCollisionPolicy.skipExisting,
  BackupImportPreviewLabels labels = const BackupImportPreviewLabels(),
}) => showModalBottomSheet<BackupImportPlan>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheetContext) => BackupImportPreviewSheet(
    backup: backup,
    existingArticles: existingArticles,
    initialPolicy: initialPolicy,
    labels: labels,
    onConfirm: (plan) => Navigator.of(sheetContext).pop(plan),
    onCancel: () => Navigator.of(sheetContext).pop(),
  ),
);

/// Interactive dry-run preview sheet for [LocalBackupDiffPlanner].
class BackupImportPreviewSheet extends StatefulWidget {
  const BackupImportPreviewSheet({
    super.key,
    required this.backup,
    required this.existingArticles,
    required this.onConfirm,
    this.onCancel,
    this.initialPolicy = BackupCollisionPolicy.skipExisting,
    this.labels = const BackupImportPreviewLabels(),
  });

  final LocalArticleBackup backup;
  final List<LocalArticle> existingArticles;
  final BackupCollisionPolicy initialPolicy;
  final BackupImportPreviewLabels labels;
  final ValueChanged<BackupImportPlan> onConfirm;
  final VoidCallback? onCancel;

  @override
  State<BackupImportPreviewSheet> createState() =>
      _BackupImportPreviewSheetState();
}

class _BackupImportPreviewSheetState extends State<BackupImportPreviewSheet> {
  late BackupCollisionPolicy _selectedPolicy;
  late BackupImportPlan _plan;

  @override
  void initState() {
    super.initState();
    _selectedPolicy = widget.initialPolicy;
    _plan = _buildPlan(_selectedPolicy);
  }

  BackupImportPlan _buildPlan(BackupCollisionPolicy policy) =>
      LocalBackupDiffPlanner.plan(
        backup: widget.backup,
        existingArticles: widget.existingArticles,
        policy: policy,
      );

  void _selectPolicy(BackupCollisionPolicy policy) {
    if (policy == _selectedPolicy) return;
    setState(() {
      _selectedPolicy = policy;
      _plan = _buildPlan(policy);
    });
  }

  String _policyLabel(BackupCollisionPolicy policy) {
    final labels = widget.labels;
    switch (policy) {
      case BackupCollisionPolicy.skipExisting:
        return labels.skipExistingLabel;
      case BackupCollisionPolicy.overwriteNewerOnly:
        return labels.overwriteNewerLabel;
      case BackupCollisionPolicy.keepBothAsCopy:
        return labels.keepBothLabel;
      case BackupCollisionPolicy.requireManualReview:
        return labels.manualReviewLabel;
    }
  }

  String _actionLabel(BackupArticleAction action) {
    final labels = widget.labels;
    switch (action) {
      case BackupArticleAction.insertNew:
        return labels.insertNewLabel;
      case BackupArticleAction.unchanged:
        return labels.unchangedLabel;
      case BackupArticleAction.overwriteExisting:
        return labels.overwriteLabel;
      case BackupArticleAction.skipCollision:
        return labels.skipLabel;
      case BackupArticleAction.importAsCopy:
        return labels.copyLabel;
      case BackupArticleAction.needsReview:
        return labels.reviewLabel;
    }
  }

  NoWaveBadgeTone _actionTone(BackupArticleAction action) {
    switch (action) {
      case BackupArticleAction.insertNew:
      case BackupArticleAction.importAsCopy:
        return NoWaveBadgeTone.emphasize;
      case BackupArticleAction.overwriteExisting:
      case BackupArticleAction.needsReview:
        return NoWaveBadgeTone.emphasize;
      case BackupArticleAction.unchanged:
      case BackupArticleAction.skipCollision:
        return NoWaveBadgeTone.neutral;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final labels = widget.labels;
    final audit = _plan.audit;

    return Semantics(
      container: true,
      label: labels.title,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(NoWaveSpacing.large),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  labels.title,
                  style: Theme.of(
                    context,
                  ).textTheme.headlineSmall!.copyWith(color: scheme.onSurface),
                ),
                NoWaveBadge(
                  label: audit.isChecksumVerified
                      ? labels.checksumVerifiedLabel
                      : labels.checksumUnverifiedLabel,
                  tone: audit.isChecksumVerified
                      ? NoWaveBadgeTone.emphasize
                      : NoWaveBadgeTone.emphasize,
                ),
              ],
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              labels.subtitle,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              labels.policySectionTitle,
              style: Theme.of(
                context,
              ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.small,
              children: BackupCollisionPolicy.values
                  .map(
                    (policy) => ChoiceChip(
                      label: Text(_policyLabel(policy)),
                      selected: _selectedPolicy == policy,
                      onSelected: (_) => _selectPolicy(policy),
                    ),
                  )
                  .toList(growable: false),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              labels.summarySectionTitle,
              style: Theme.of(
                context,
              ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.small,
              children: [
                _MetricPill(
                  label: labels.insertNewLabel,
                  value: '${_plan.insertCount}',
                ),
                _MetricPill(
                  label: labels.overwriteLabel,
                  value: '${_plan.overwriteCount}',
                ),
                _MetricPill(
                  label: labels.copyLabel,
                  value: '${_plan.copyCount}',
                ),
                _MetricPill(
                  label: labels.skipLabel,
                  value: '${_plan.skipCount}',
                ),
                _MetricPill(
                  label: labels.unchangedLabel,
                  value: '${_plan.unchangedCount}',
                ),
                _MetricPill(
                  label: labels.reviewLabel,
                  value: '${_plan.reviewCount}',
                ),
              ],
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              labels.itemsSectionTitle,
              style: Theme.of(
                context,
              ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            if (_plan.items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: NoWaveSpacing.medium,
                ),
                child: Text(
                  labels.emptyBackupMessage,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ..._plan.items.map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: NoWaveSpacing.small),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      border: Border.all(color: scheme.outlineVariant),
                      borderRadius: BorderRadius.circular(NoWaveRadius.surface),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(NoWaveSpacing.medium),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.incoming.title.trim().isEmpty
                                      ? item.incoming.id
                                      : item.incoming.title,
                                  style: Theme.of(context).textTheme.titleSmall!
                                      .copyWith(color: scheme.onSurface),
                                ),
                                if (item.incoming.folder != null &&
                                    item.incoming.folder!
                                        .trim()
                                        .isNotEmpty) ...[
                                  const SizedBox(height: NoWaveSpacing.xs),
                                  Text(
                                    item.incoming.folder!,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall!
                                        .copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: NoWaveSpacing.small),
                          NoWaveBadge(
                            label: _actionLabel(item.action),
                            tone: _actionTone(item.action),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: NoWaveSpacing.medium),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.small,
              alignment: WrapAlignment.end,
              children: [
                if (widget.onCancel != null)
                  NoWaveButton(
                    label: labels.cancelAction,
                    variant: NoWaveButtonVariant.secondary,
                    onPressed: widget.onCancel,
                  ),
                NoWaveButton(
                  label: labels.confirmAction,
                  variant: NoWaveButtonVariant.primary,
                  onPressed: _plan.items.isEmpty
                      ? null
                      : () => widget.onConfirm(_plan),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(NoWaveRadius.surface),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: NoWaveSpacing.small,
          vertical: NoWaveSpacing.xs,
        ),
        child: Text(
          '$label: $value',
          style: Theme.of(
            context,
          ).textTheme.labelMedium!.copyWith(color: scheme.onSurface),
        ),
      ),
    );
  }
}
