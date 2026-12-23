import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [DuplicateReviewSheet].
class DuplicateReviewLabels {
  const DuplicateReviewLabels({
    this.title = 'Duplicate & near-duplicate review',
    this.subtitle =
        'Review manuscripts with overlapping text. Nothing is merged or deleted automatically.',
    this.noDuplicatesMessage = 'No duplicate or near-duplicate drafts found.',
    this.exactMatchBadge = 'Exact match',
    this.nearMatchBadge = 'Near match',
    this.inspectPairAction = 'Compare top pair',
    this.closeAction = 'Close',
    this.untitledLabel = 'Untitled draft',
  });

  final String title;
  final String subtitle;
  final String noDuplicatesMessage;
  final String exactMatchBadge;
  final String nearMatchBadge;
  final String inspectPairAction;
  final String closeAction;
  final String untitledLabel;
}

/// Callback invoked when the author wants to compare two duplicate articles.
typedef DuplicatePairCallback = void Function(String firstId, String secondId);

/// Presents a [DuplicateDetectionReport] in a scrollable modal bottom sheet.
Future<void> showDuplicateReviewSheet(
  BuildContext context, {
  required DuplicateDetectionReport report,
  required Map<String, LocalArticle> articlesById,
  DuplicatePairCallback? onInspectPair,
  DuplicateReviewLabels labels = const DuplicateReviewLabels(),
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheetContext) => DuplicateReviewSheet(
    report: report,
    articlesById: articlesById,
    labels: labels,
    onInspectPair: onInspectPair,
    onClose: () => Navigator.of(sheetContext).pop(),
  ),
);

/// Token-compliant review sheet displaying duplicate clusters and similarity
/// scores discovered by [LocalCollectionOrganizer.findDuplicates].
class DuplicateReviewSheet extends StatelessWidget {
  const DuplicateReviewSheet({
    super.key,
    required this.report,
    required this.articlesById,
    this.onInspectPair,
    this.onClose,
    this.labels = const DuplicateReviewLabels(),
  });

  final DuplicateDetectionReport report;
  final Map<String, LocalArticle> articlesById;
  final DuplicatePairCallback? onInspectPair;
  final VoidCallback? onClose;
  final DuplicateReviewLabels labels;

  String _titleFor(String articleId) {
    final article = articlesById[articleId];
    if (article == null || article.title.trim().isEmpty) {
      return labels.untitledLabel;
    }
    return article.title.trim();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      container: true,
      label: labels.title,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(NoWaveSpacing.large),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              labels.title,
              style: Theme.of(
                context,
              ).textTheme.headlineSmall!.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              labels.subtitle,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            if (!report.hasDuplicates)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: NoWaveSpacing.medium,
                ),
                child: Text(
                  labels.noDuplicatesMessage,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ...report.clusters.map(
                (cluster) => Padding(
                  padding: const EdgeInsets.only(bottom: NoWaveSpacing.medium),
                  child: _ClusterCard(
                    cluster: cluster,
                    titleFor: _titleFor,
                    labels: labels,
                    onInspectPair: onInspectPair,
                  ),
                ),
              ),
            if (onClose != null) ...[
              const SizedBox(height: NoWaveSpacing.small),
              Align(
                alignment: Alignment.centerRight,
                child: NoWaveButton(
                  label: labels.closeAction,
                  variant: NoWaveButtonVariant.secondary,
                  onPressed: onClose,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ClusterCard extends StatelessWidget {
  const _ClusterCard({
    required this.cluster,
    required this.titleFor,
    required this.labels,
    required this.onInspectPair,
  });

  final DuplicateCluster cluster;
  final String Function(String articleId) titleFor;
  final DuplicateReviewLabels labels;
  final DuplicatePairCallback? onInspectPair;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final percent = (cluster.maxSimilarity * 100).round();
    final canInspect = onInspectPair != null && cluster.articleIds.length >= 2;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(NoWaveRadius.surface),
      ),
      child: Padding(
        padding: const EdgeInsets.all(NoWaveSpacing.medium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                NoWaveBadge(
                  label: cluster.hasExactMatch
                      ? labels.exactMatchBadge
                      : labels.nearMatchBadge,
                  tone: cluster.hasExactMatch
                      ? NoWaveBadgeTone.emphasize
                      : NoWaveBadgeTone.emphasize,
                ),
                Text(
                  '$percent%',
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
                ),
              ],
            ),
            const SizedBox(height: NoWaveSpacing.small),
            ...cluster.articleIds.map(
              (id) => Padding(
                padding: const EdgeInsets.only(bottom: NoWaveSpacing.xs),
                child: Text(
                  '• ${titleFor(id)}',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
                ),
              ),
            ),
            if (canInspect) ...[
              const SizedBox(height: NoWaveSpacing.small),
              Align(
                alignment: Alignment.centerRight,
                child: NoWaveButton(
                  label: labels.inspectPairAction,
                  variant: NoWaveButtonVariant.secondary,
                  onPressed: () => onInspectPair!(
                    cluster.articleIds[0],
                    cluster.articleIds[1],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
