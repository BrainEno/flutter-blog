import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [LocalConflictResolutionSheet], keeping presentation
/// decoupled from hardcoded copy while allowing localization callers to inject
/// translated strings.
class ConflictResolutionLabels {
  const ConflictResolutionLabels({
    this.title = 'Resolve revision conflict',
    this.subtitle =
        'Review differences between the saved article and incoming edits. '
        'No text is discarded until you choose.',
    this.metadataSectionTitle = 'Metadata changes',
    this.bodySectionTitle = 'Body differences',
    this.noDifferencesMessage = 'Both versions are identical.',
    this.persistedLabel = 'Saved',
    this.incomingLabel = 'Incoming',
    this.bothLabel = 'Keep both',
    this.keepPersistedAction = 'Keep saved version',
    this.keepIncomingAction = 'Use incoming version',
    this.keepBothCopyAction = 'Save both as separate copy',
    this.applyMergeAction = 'Apply hunk merge',
  });

  final String title;
  final String subtitle;
  final String metadataSectionTitle;
  final String bodySectionTitle;
  final String noDifferencesMessage;
  final String persistedLabel;
  final String incomingLabel;
  final String bothLabel;
  final String keepPersistedAction;
  final String keepIncomingAction;
  final String keepBothCopyAction;
  final String applyMergeAction;
}

/// Result returned when the author commits a choice in
/// [LocalConflictResolutionSheet].
class ConflictResolutionSelection {
  const ConflictResolutionSelection({
    required this.choice,
    this.hunkSelections = const {},
    this.takeIncomingField = const {},
  });

  final ConflictResolutionChoice choice;
  final Map<int, HunkSelection> hunkSelections;
  final Map<ConflictFieldKind, bool> takeIncomingField;
}

/// Displays a [LocalArticleConflict] and lets the author pick a safe resolution
/// strategy, including per-hunk merge or keeping both versions as a copy.
Future<ConflictResolutionSelection?> showLocalConflictResolutionSheet(
  BuildContext context, {
  required LocalArticleConflict conflict,
  ConflictResolutionLabels labels = const ConflictResolutionLabels(),
}) => showModalBottomSheet<ConflictResolutionSelection>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => LocalConflictResolutionSheet(
    conflict: conflict,
    labels: labels,
    onResolved: (selection) => Navigator.of(context).pop(selection),
  ),
);

/// Interactive sheet for inspecting and resolving a [LocalArticleConflict].
class LocalConflictResolutionSheet extends StatefulWidget {
  const LocalConflictResolutionSheet({
    super.key,
    required this.conflict,
    required this.onResolved,
    this.labels = const ConflictResolutionLabels(),
  });

  final LocalArticleConflict conflict;
  final ValueChanged<ConflictResolutionSelection> onResolved;
  final ConflictResolutionLabels labels;

  @override
  State<LocalConflictResolutionSheet> createState() =>
      _LocalConflictResolutionSheetState();
}

class _LocalConflictResolutionSheetState
    extends State<LocalConflictResolutionSheet> {
  late final Map<int, HunkSelection> _hunkSelections;
  late final Map<ConflictFieldKind, bool> _takeIncomingField;

  @override
  void initState() {
    super.initState();
    _hunkSelections = {
      for (final hunk in widget.conflict.bodyDiff.hunks)
        hunk.index: HunkSelection.persisted,
    };
    _takeIncomingField = {
      for (final diff in widget.conflict.changedFields) diff.field: false,
    };
  }

  void _commit(ConflictResolutionChoice choice) {
    widget.onResolved(
      ConflictResolutionSelection(
        choice: choice,
        hunkSelections: Map<int, HunkSelection>.unmodifiable(_hunkSelections),
        takeIncomingField: Map<ConflictFieldKind, bool>.unmodifiable(
          _takeIncomingField,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    final conflict = widget.conflict;
    final scheme = Theme.of(context).colorScheme;
    final changedFields = conflict.changedFields;
    final hunks = conflict.bodyDiff.hunks;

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
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              labels.subtitle,
              style: NoWaveTypography.meta(
                context,
              ).copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.xs,
              children: [
                NoWaveBadge(
                  label: '+${conflict.bodyDiff.addedLines}',
                  tone: NoWaveBadgeTone.emphasize,
                ),
                NoWaveBadge(
                  label: '-${conflict.bodyDiff.removedLines}',
                  tone: NoWaveBadgeTone.neutral,
                ),
                NoWaveBadge(
                  label: '${hunks.length} hunks',
                  tone: NoWaveBadgeTone.neutral,
                ),
              ],
            ),
            const SizedBox(height: NoWaveSpacing.large),
            if (!conflict.hasAnyDifference) ...[
              Text(
                labels.noDifferencesMessage,
                style: NoWaveTypography.meta(context),
              ),
              const SizedBox(height: NoWaveSpacing.large),
            ] else ...[
              if (changedFields.isNotEmpty) ...[
                Semantics(
                  header: true,
                  child: Text(
                    labels.metadataSectionTitle,
                    style: NoWaveTypography.title(context),
                  ),
                ),
                const SizedBox(height: NoWaveSpacing.small),
                for (final fieldDiff in changedFields) ...[
                  _FieldDiffCard(
                    diff: fieldDiff,
                    useIncoming: _takeIncomingField[fieldDiff.field] ?? false,
                    persistedLabel: labels.persistedLabel,
                    incomingLabel: labels.incomingLabel,
                    onChanged: (useIncoming) {
                      setState(() {
                        _takeIncomingField[fieldDiff.field] = useIncoming;
                      });
                    },
                  ),
                  const SizedBox(height: NoWaveSpacing.small),
                ],
                const SizedBox(height: NoWaveSpacing.medium),
              ],
              if (hunks.isNotEmpty) ...[
                Semantics(
                  header: true,
                  child: Text(
                    labels.bodySectionTitle,
                    style: NoWaveTypography.title(context),
                  ),
                ),
                const SizedBox(height: NoWaveSpacing.small),
                for (final hunk in hunks) ...[
                  _HunkCard(
                    hunk: hunk,
                    selection:
                        _hunkSelections[hunk.index] ?? HunkSelection.persisted,
                    persistedLabel: labels.persistedLabel,
                    incomingLabel: labels.incomingLabel,
                    bothLabel: labels.bothLabel,
                    onSelectionChanged: (next) {
                      setState(() {
                        _hunkSelections[hunk.index] = next;
                      });
                    },
                  ),
                  const SizedBox(height: NoWaveSpacing.medium),
                ],
              ],
            ],
            NoWaveButton(
              key: const ValueKey('conflict-action-keep-both'),
              label: labels.keepBothCopyAction,
              variant: NoWaveButtonVariant.primary,
              expand: true,
              onPressed: () => _commit(ConflictResolutionChoice.keepBothAsCopy),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            if (conflict.hasAnyDifference) ...[
              NoWaveButton(
                key: const ValueKey('conflict-action-merge-hunks'),
                label: labels.applyMergeAction,
                variant: NoWaveButtonVariant.secondary,
                expand: true,
                onPressed: () => _commit(ConflictResolutionChoice.mergeByHunk),
              ),
              const SizedBox(height: NoWaveSpacing.small),
            ],
            NoWaveButton(
              key: const ValueKey('conflict-action-keep-incoming'),
              label: labels.keepIncomingAction,
              variant: NoWaveButtonVariant.secondary,
              expand: true,
              onPressed: () => _commit(ConflictResolutionChoice.keepIncoming),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            NoWaveButton(
              key: const ValueKey('conflict-action-keep-persisted'),
              label: labels.keepPersistedAction,
              variant: NoWaveButtonVariant.quiet,
              expand: true,
              onPressed: () => _commit(ConflictResolutionChoice.keepPersisted),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldDiffCard extends StatelessWidget {
  const _FieldDiffCard({
    required this.diff,
    required this.useIncoming,
    required this.persistedLabel,
    required this.incomingLabel,
    required this.onChanged,
  });

  final ConflictFieldDiff diff;
  final bool useIncoming;
  final String persistedLabel;
  final String incomingLabel;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: scheme.outlineVariant,
          width: NoWaveStroke.hairline,
        ),
        borderRadius: BorderRadius.circular(NoWaveRadius.surface),
      ),
      child: Padding(
        padding: const EdgeInsets.all(NoWaveSpacing.small),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              diff.field.name,
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              '$persistedLabel: ${diff.persistedValue}',
              style: NoWaveTypography.meta(
                context,
              ).copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              '$incomingLabel: ${diff.incomingValue}',
              style: NoWaveTypography.meta(context),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.xs,
              children: [
                NoWaveButton(
                  key: ValueKey('field-${diff.field.name}-persisted'),
                  label: persistedLabel,
                  variant: !useIncoming
                      ? NoWaveButtonVariant.primary
                      : NoWaveButtonVariant.secondary,
                  onPressed: () => onChanged(false),
                ),
                NoWaveButton(
                  key: ValueKey('field-${diff.field.name}-incoming'),
                  label: incomingLabel,
                  variant: useIncoming
                      ? NoWaveButtonVariant.primary
                      : NoWaveButtonVariant.secondary,
                  onPressed: () => onChanged(true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HunkCard extends StatelessWidget {
  const _HunkCard({
    required this.hunk,
    required this.selection,
    required this.persistedLabel,
    required this.incomingLabel,
    required this.bothLabel,
    required this.onSelectionChanged,
  });

  final DiffHunk hunk;
  final HunkSelection selection;
  final String persistedLabel;
  final String incomingLabel;
  final String bothLabel;
  final ValueChanged<HunkSelection> onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      key: ValueKey('conflict-hunk-${hunk.index}'),
      decoration: BoxDecoration(
        border: Border.all(
          color: scheme.outlineVariant,
          width: NoWaveStroke.hairline,
        ),
        borderRadius: BorderRadius.circular(NoWaveRadius.surface),
      ),
      child: Padding(
        padding: const EdgeInsets.all(NoWaveSpacing.small),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hunk.unifiedHeader,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontSize: NoWaveTypeScale.codeBlock,
              ),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            for (final line in hunk.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: NoWaveSpacing.xs),
                child: Text(
                  '${_prefixFor(line.kind)} ${line.text}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: NoWaveTypeScale.codeBlock,
                    color: _colorFor(line.kind, scheme),
                  ),
                ),
              ),
            const SizedBox(height: NoWaveSpacing.small),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.xs,
              children: [
                NoWaveButton(
                  key: ValueKey('hunk-${hunk.index}-persisted'),
                  label: persistedLabel,
                  variant: selection == HunkSelection.persisted
                      ? NoWaveButtonVariant.primary
                      : NoWaveButtonVariant.secondary,
                  onPressed: () => onSelectionChanged(HunkSelection.persisted),
                ),
                NoWaveButton(
                  key: ValueKey('hunk-${hunk.index}-incoming'),
                  label: incomingLabel,
                  variant: selection == HunkSelection.incoming
                      ? NoWaveButtonVariant.primary
                      : NoWaveButtonVariant.secondary,
                  onPressed: () => onSelectionChanged(HunkSelection.incoming),
                ),
                NoWaveButton(
                  key: ValueKey('hunk-${hunk.index}-both'),
                  label: bothLabel,
                  variant: selection == HunkSelection.both
                      ? NoWaveButtonVariant.primary
                      : NoWaveButtonVariant.secondary,
                  onPressed: () => onSelectionChanged(HunkSelection.both),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _prefixFor(DiffLineKind kind) => switch (kind) {
    DiffLineKind.context => ' ',
    DiffLineKind.removed => '-',
    DiffLineKind.added => '+',
  };

  Color _colorFor(DiffLineKind kind, ColorScheme scheme) => switch (kind) {
    DiffLineKind.context => scheme.onSurfaceVariant,
    DiffLineKind.removed => scheme.error,
    DiffLineKind.added => scheme.primary,
  };
}
