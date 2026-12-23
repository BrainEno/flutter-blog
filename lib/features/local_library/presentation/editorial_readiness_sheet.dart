import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/features/local_library/domain/local_editorial_checklist.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [EditorialReadinessSheet].
class EditorialReadinessLabels {
  const EditorialReadinessLabels({
    this.title = 'Editorial readiness check',
    this.subtitle =
        'Review structure, typography, link integrity, and safety before publishing.',
    this.readyBadge = 'Ready to publish',
    this.blockedBadge = 'Action required',
    this.allCategoriesLabel = 'All',
    this.structureLabel = 'Structure',
    this.typographyLabel = 'Typography',
    this.linksLabel = 'Links',
    this.metadataLabel = 'Metadata',
    this.safetyLabel = 'Safety',
    this.passBadge = 'Pass',
    this.advisoryBadge = 'Advisory',
    this.blockingBadge = 'Blocking',
    this.applyAutoFixesAction = 'Apply typography fixes',
    this.closeAction = 'Close',
    this.noItemsInCategoryMessage = 'No checks in this category.',
  });

  final String title;
  final String subtitle;
  final String readyBadge;
  final String blockedBadge;
  final String allCategoriesLabel;
  final String structureLabel;
  final String typographyLabel;
  final String linksLabel;
  final String metadataLabel;
  final String safetyLabel;
  final String passBadge;
  final String advisoryBadge;
  final String blockingBadge;
  final String applyAutoFixesAction;
  final String closeAction;
  final String noItemsInCategoryMessage;
}

/// Presents [EditorialReadinessSheet] as a modal bottom sheet.
Future<void> showEditorialReadinessSheet(
  BuildContext context, {
  required EditorialReadinessReport report,
  ValueChanged<String>? onApplyAutoFixes,
  EditorialReadinessLabels labels = const EditorialReadinessLabels(),
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheetContext) => EditorialReadinessSheet(
    report: report,
    labels: labels,
    onApplyAutoFixes: onApplyAutoFixes,
    onClose: () => Navigator.of(sheetContext).pop(),
  ),
);

/// Token-compliant pre-publication readiness sheet backed by
/// [LocalEditorialChecklist].
class EditorialReadinessSheet extends StatefulWidget {
  const EditorialReadinessSheet({
    super.key,
    required this.report,
    this.onApplyAutoFixes,
    this.onClose,
    this.labels = const EditorialReadinessLabels(),
  });

  final EditorialReadinessReport report;
  final ValueChanged<String>? onApplyAutoFixes;
  final VoidCallback? onClose;
  final EditorialReadinessLabels labels;

  @override
  State<EditorialReadinessSheet> createState() =>
      _EditorialReadinessSheetState();
}

class _EditorialReadinessSheetState extends State<EditorialReadinessSheet> {
  EditorialCheckCategory? _selectedCategory;

  String _categoryLabel(EditorialCheckCategory? category) {
    final labels = widget.labels;
    if (category == null) return labels.allCategoriesLabel;
    switch (category) {
      case EditorialCheckCategory.structure:
        return labels.structureLabel;
      case EditorialCheckCategory.typography:
        return labels.typographyLabel;
      case EditorialCheckCategory.links:
        return labels.linksLabel;
      case EditorialCheckCategory.metadata:
        return labels.metadataLabel;
      case EditorialCheckCategory.safety:
        return labels.safetyLabel;
    }
  }

  String _statusLabel(EditorialCheckStatus status) {
    final labels = widget.labels;
    switch (status) {
      case EditorialCheckStatus.pass:
        return labels.passBadge;
      case EditorialCheckStatus.advisory:
        return labels.advisoryBadge;
      case EditorialCheckStatus.blocking:
        return labels.blockingBadge;
    }
  }

  NoWaveBadgeTone _statusTone(EditorialCheckStatus status) {
    switch (status) {
      case EditorialCheckStatus.pass:
        return NoWaveBadgeTone.emphasize;
      case EditorialCheckStatus.advisory:
        return NoWaveBadgeTone.neutral;
      case EditorialCheckStatus.blocking:
        return NoWaveBadgeTone.emphasize;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labels = widget.labels;
    final report = widget.report;
    final visibleItems = _selectedCategory == null
        ? report.items
        : report.itemsForCategory(_selectedCategory!);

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
                  label: '${report.score}/100',
                  tone: report.isReadyToPublish
                      ? NoWaveBadgeTone.emphasize
                      : NoWaveBadgeTone.emphasize,
                ),
                NoWaveBadge(
                  label: report.isReadyToPublish
                      ? labels.readyBadge
                      : labels.blockedBadge,
                  tone: report.isReadyToPublish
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
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.small,
              children: [
                ChoiceChip(
                  label: Text(_categoryLabel(null)),
                  selected: _selectedCategory == null,
                  onSelected: (_) => setState(() => _selectedCategory = null),
                ),
                ...EditorialCheckCategory.values.map(
                  (cat) => ChoiceChip(
                    label: Text(_categoryLabel(cat)),
                    selected: _selectedCategory == cat,
                    onSelected: (_) => setState(() => _selectedCategory = cat),
                  ),
                ),
              ],
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            if (visibleItems.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: NoWaveSpacing.medium,
                ),
                child: Text(
                  labels.noItemsInCategoryMessage,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ...visibleItems.map(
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
                                  item.title,
                                  style: Theme.of(context).textTheme.titleSmall!
                                      .copyWith(color: scheme.onSurface),
                                ),
                                const SizedBox(height: NoWaveSpacing.xs),
                                Text(
                                  item.detail,
                                  style: Theme.of(context).textTheme.bodySmall!
                                      .copyWith(color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: NoWaveSpacing.small),
                          NoWaveBadge(
                            label: _statusLabel(item.status),
                            tone: _statusTone(item.status),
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
                if (widget.onApplyAutoFixes != null &&
                    report.hasAutoFixableTypography)
                  NoWaveButton(
                    label: labels.applyAutoFixesAction,
                    variant: NoWaveButtonVariant.primary,
                    onPressed: () => widget.onApplyAutoFixes!(
                      report.lintReport.fixedMarkdown,
                    ),
                  ),
                if (widget.onClose != null)
                  NoWaveButton(
                    label: labels.closeAction,
                    variant: NoWaveButtonVariant.secondary,
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
