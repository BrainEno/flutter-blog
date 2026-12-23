import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [LocalDocumentStatsSheet].
class DocumentStatsLabels {
  const DocumentStatsLabels({
    this.title = 'Document statistics & readiness',
    this.metricsSectionTitle = 'Composition metrics',
    this.readinessSectionTitle = 'Publishing readiness',
    this.readyBadgeLabel = 'Ready to publish',
    this.needsAttentionBadgeLabel = 'Needs attention',
    this.noIssuesMessage = 'No structural or publishing issues detected.',
    this.wordUnitsLabel = 'Word units',
    this.cjkCharsLabel = 'CJK characters',
    this.latinWordsLabel = 'Latin words',
    this.readingTimeLabel = 'Estimated reading time',
    this.paragraphsLabel = 'Paragraphs',
    this.headingsLabel = 'Headings',
    this.codeBlocksLabel = 'Code blocks',
    this.quotesLabel = 'Quotes',
    this.imagesLabel = 'Images',
    this.linksLabel = 'Links',
    this.minutesUnit = 'min',
  });

  final String title;
  final String metricsSectionTitle;
  final String readinessSectionTitle;
  final String readyBadgeLabel;
  final String needsAttentionBadgeLabel;
  final String noIssuesMessage;
  final String wordUnitsLabel;
  final String cjkCharsLabel;
  final String latinWordsLabel;
  final String readingTimeLabel;
  final String paragraphsLabel;
  final String headingsLabel;
  final String codeBlocksLabel;
  final String quotesLabel;
  final String imagesLabel;
  final String linksLabel;
  final String minutesUnit;
}

/// Shows quantitative literary statistics and publishing readiness diagnostics
/// for a [LocalDocumentAnalysis].
Future<void> showLocalDocumentStatsSheet(
  BuildContext context, {
  required LocalDocumentAnalysis analysis,
  DocumentStatsLabels labels = const DocumentStatsLabels(),
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => LocalDocumentStatsSheet(analysis: analysis, labels: labels),
);

/// Displays composition metrics and structural readiness diagnostics for a
/// local Markdown document.
class LocalDocumentStatsSheet extends StatelessWidget {
  const LocalDocumentStatsSheet({
    super.key,
    required this.analysis,
    this.labels = const DocumentStatsLabels(),
  });

  final LocalDocumentAnalysis analysis;
  final DocumentStatsLabels labels;

  @override
  Widget build(BuildContext context) {
    final stats = analysis.stats;
    final readiness = analysis.readiness;
    final scheme = Theme.of(context).colorScheme;

    final metricPairs = <(String, String)>[
      (labels.wordUnitsLabel, '${stats.totalWordUnits}'),
      (labels.cjkCharsLabel, '${stats.cjkCharacters}'),
      (labels.latinWordsLabel, '${stats.latinWords}'),
      (
        labels.readingTimeLabel,
        '${stats.estimatedReadingMinutes} ${labels.minutesUnit}',
      ),
      (labels.paragraphsLabel, '${stats.paragraphCount}'),
      (labels.headingsLabel, '${stats.headingCount}'),
      (labels.codeBlocksLabel, '${stats.codeBlockCount}'),
      (labels.quotesLabel, '${stats.quoteBlockCount}'),
      (labels.imagesLabel, '${stats.imageCount}'),
      (labels.linksLabel, '${stats.linkCount}'),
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
              child: Text(labels.title, style: NoWaveTypography.title(context)),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            NoWaveBadge(
              key: const ValueKey('stats-readiness-badge'),
              label: readiness.isPublishReady
                  ? labels.readyBadgeLabel
                  : labels.needsAttentionBadgeLabel,
              tone: readiness.isPublishReady
                  ? NoWaveBadgeTone.neutral
                  : NoWaveBadgeTone.emphasize,
            ),
            const SizedBox(height: NoWaveSpacing.large),
            Semantics(
              header: true,
              child: Text(
                labels.metricsSectionTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            for (final (metricLabel, metricValue) in metricPairs)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: NoWaveSpacing.xs),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        metricLabel,
                        style: NoWaveTypography.meta(
                          context,
                        ).copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(width: NoWaveSpacing.small),
                    Text(
                      metricValue,
                      style: NoWaveTypography.meta(
                        context,
                      ).copyWith(color: scheme.onSurface),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: NoWaveSpacing.large),
            Semantics(
              header: true,
              child: Text(
                labels.readinessSectionTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            if (readiness.issues.isEmpty)
              Text(
                labels.noIssuesMessage,
                style: NoWaveTypography.meta(
                  context,
                ).copyWith(color: scheme.onSurfaceVariant),
              )
            else
              for (final issue in readiness.issues) ...[
                _ReadinessIssueRow(issue: issue),
                const SizedBox(height: NoWaveSpacing.small),
              ],
          ],
        ),
      ),
    );
  }
}

class _ReadinessIssueRow extends StatelessWidget {
  const _ReadinessIssueRow({required this.issue});

  final DocumentReadinessIssue issue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final severityText = switch (issue.severity) {
      ReadinessSeverity.error => 'ERROR',
      ReadinessSeverity.warning => 'WARN',
      ReadinessSeverity.info => 'INFO',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: issue.severity == ReadinessSeverity.error
              ? scheme.error
              : scheme.outlineVariant,
          width: NoWaveStroke.hairline,
        ),
        borderRadius: BorderRadius.circular(NoWaveRadius.surface),
      ),
      child: Padding(
        padding: const EdgeInsets.all(NoWaveSpacing.small),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NoWaveBadge(
              label: severityText,
              tone: issue.severity == ReadinessSeverity.error
                  ? NoWaveBadgeTone.emphasize
                  : NoWaveBadgeTone.neutral,
            ),
            const SizedBox(width: NoWaveSpacing.small),
            Expanded(
              child: Text(issue.detail, style: NoWaveTypography.meta(context)),
            ),
          ],
        ),
      ),
    );
  }
}
