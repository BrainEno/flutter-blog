import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [LocalDocumentOutlineSheet].
class DocumentOutlineLabels {
  const DocumentOutlineLabels({
    this.title = 'Document outline',
    this.emptyMessage = 'No headings found in this article yet.',
    this.linePrefix = 'L',
  });

  final String title;
  final String emptyMessage;
  final String linePrefix;
}

/// Shows an interactive heading outline sheet and returns the chosen
/// [DocumentOutlineNode] when the reader taps an entry.
Future<DocumentOutlineNode?> showLocalDocumentOutlineSheet(
  BuildContext context, {
  required DocumentOutline outline,
  DocumentOutlineLabels labels = const DocumentOutlineLabels(),
}) => showModalBottomSheet<DocumentOutlineNode>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => LocalDocumentOutlineSheet(
    outline: outline,
    labels: labels,
    onSelect: (node) => Navigator.of(context).pop(node),
  ),
);

/// Interactive table-of-contents jumper for a local Markdown document.
class LocalDocumentOutlineSheet extends StatelessWidget {
  const LocalDocumentOutlineSheet({
    super.key,
    required this.outline,
    required this.onSelect,
    this.labels = const DocumentOutlineLabels(),
  });

  final DocumentOutline outline;
  final ValueChanged<DocumentOutlineNode> onSelect;
  final DocumentOutlineLabels labels;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
            const SizedBox(height: NoWaveSpacing.medium),
            if (outline.isEmpty)
              Text(
                labels.emptyMessage,
                style: NoWaveTypography.meta(
                  context,
                ).copyWith(color: scheme.onSurfaceVariant),
              )
            else
              for (final node in outline.flat)
                _OutlineRow(
                  node: node,
                  linePrefix: labels.linePrefix,
                  onTap: () => onSelect(node),
                ),
          ],
        ),
      ),
    );
  }
}

class _OutlineRow extends StatelessWidget {
  const _OutlineRow({
    required this.node,
    required this.linePrefix,
    required this.onTap,
  });

  final DocumentOutlineNode node;
  final String linePrefix;
  final VoidCallback onTap;

  double get _indent {
    final depth = (node.level - 1).clamp(0, 4);
    return depth * NoWaveSpacing.medium;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'H${node.level} ${node.title}, $linePrefix${node.lineNumber}',
      child: InkWell(
        key: ValueKey('outline-node-${node.slug}'),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            _indent,
            NoWaveSpacing.small,
            NoWaveSpacing.xs,
            NoWaveSpacing.small,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NoWaveBadge(
                label: 'H${node.level}',
                tone: node.level <= 2
                    ? NoWaveBadgeTone.emphasize
                    : NoWaveBadgeTone.neutral,
              ),
              const SizedBox(width: NoWaveSpacing.small),
              Expanded(
                child: Text(
                  node.title,
                  style: NoWaveTypography.meta(
                    context,
                  ).copyWith(color: scheme.onSurface),
                ),
              ),
              const SizedBox(width: NoWaveSpacing.small),
              Text(
                '$linePrefix${node.lineNumber}',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
