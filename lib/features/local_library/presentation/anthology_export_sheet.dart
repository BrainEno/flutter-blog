import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:belog/features/local_library/domain/local_markdown_exporter.dart';
import 'package:flutter/material.dart';

/// User-facing labels for [AnthologyExportSheet].
class AnthologyExportLabels {
  const AnthologyExportLabels({
    this.title = 'Compile Markdown anthology',
    this.subtitle =
        'Configure ordering and metadata options before exporting a single manuscript.',
    this.orderSectionTitle = 'Article order',
    this.optionsSectionTitle = 'Export options',
    this.previewSectionTitle = 'Table of contents preview',
    this.orderUpdatedDesc = 'Recently updated',
    this.orderAuthoredAsc = 'Chronological',
    this.orderTitleAsc = 'Alphabetical',
    this.includeTocLabel = 'Include table of contents',
    this.includeMetadataLabel = 'Include date & tag metadata',
    this.includeStatsLabel = 'Include word & reading stats',
    this.groupByFolderLabel = 'Group by folder',
    this.articlesCountLabel = 'Articles',
    this.wordsCountLabel = 'Word units',
    this.readingTimeLabel = 'Est. reading',
    this.minutesUnit = 'min',
    this.exportAction = 'Export anthology',
    this.cancelAction = 'Cancel',
    this.emptyArticlesMessage = 'Select at least one article to compile.',
  });

  final String title;
  final String subtitle;
  final String orderSectionTitle;
  final String optionsSectionTitle;
  final String previewSectionTitle;
  final String orderUpdatedDesc;
  final String orderAuthoredAsc;
  final String orderTitleAsc;
  final String includeTocLabel;
  final String includeMetadataLabel;
  final String includeStatsLabel;
  final String groupByFolderLabel;
  final String articlesCountLabel;
  final String wordsCountLabel;
  final String readingTimeLabel;
  final String minutesUnit;
  final String exportAction;
  final String cancelAction;
  final String emptyArticlesMessage;
}

/// Presents [AnthologyExportSheet] and returns the [CompiledAnthology] when
/// confirmed.
Future<CompiledAnthology?> showAnthologyExportSheet(
  BuildContext context, {
  required List<LocalArticle> articles,
  required String anthologyTitle,
  String subtitle = '',
  AnthologyExportLabels labels = const AnthologyExportLabels(),
}) => showModalBottomSheet<CompiledAnthology>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheetContext) => AnthologyExportSheet(
    articles: articles,
    anthologyTitle: anthologyTitle,
    subtitle: subtitle,
    labels: labels,
    onExport: (compiled) => Navigator.of(sheetContext).pop(compiled),
    onCancel: () => Navigator.of(sheetContext).pop(),
  ),
);

/// Interactive configuration and live preview sheet for [LocalAnthologyCompiler].
class AnthologyExportSheet extends StatefulWidget {
  const AnthologyExportSheet({
    super.key,
    required this.articles,
    required this.anthologyTitle,
    required this.onExport,
    this.subtitle = '',
    this.onCancel,
    this.labels = const AnthologyExportLabels(),
  });

  final List<LocalArticle> articles;
  final String anthologyTitle;
  final String subtitle;
  final ValueChanged<CompiledAnthology> onExport;
  final VoidCallback? onCancel;
  final AnthologyExportLabels labels;

  @override
  State<AnthologyExportSheet> createState() => _AnthologyExportSheetState();
}

class _AnthologyExportSheetState extends State<AnthologyExportSheet> {
  SeriesOrderMode _orderMode = SeriesOrderMode.chronological;
  bool _includeToc = true;
  bool _includeMetadata = true;
  bool _includeStats = true;
  bool _groupByFolder = false;
  late CompiledAnthology _compiled;

  @override
  void initState() {
    super.initState();
    _compiled = _compile();
  }

  CompiledAnthology _compile() => LocalAnthologyCompiler.compile(
    widget.articles,
    options: AnthologyCompileOptions(
      title: widget.anthologyTitle,
      subtitle: widget.subtitle,
      orderMode: _orderMode,
      includeTableOfContents: _includeToc,
      includeMetadataHeaders: _includeMetadata,
      includeReadingStats: _includeStats,
      groupByFolder: _groupByFolder,
    ),
  );

  void _updateOptions(VoidCallback mutate) {
    setState(() {
      mutate();
      _compiled = _compile();
    });
  }

  String _orderLabel(SeriesOrderMode mode) {
    switch (mode) {
      case SeriesOrderMode.recentlyUpdated:
        return widget.labels.orderUpdatedDesc;
      case SeriesOrderMode.chronological:
        return widget.labels.orderAuthoredAsc;
      case SeriesOrderMode.alphabetical:
        return widget.labels.orderTitleAsc;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labels = widget.labels;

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
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.xs,
              children: [
                NoWaveBadge(
                  label:
                      '${labels.articlesCountLabel}: ${_compiled.articleCount}',
                  tone: NoWaveBadgeTone.emphasize,
                ),
                NoWaveBadge(
                  label:
                      '${labels.wordsCountLabel}: ${_compiled.totalWordUnits}',
                  tone: NoWaveBadgeTone.neutral,
                ),
                NoWaveBadge(
                  label:
                      '${labels.readingTimeLabel}: ${_compiled.totalReadingMinutes} ${labels.minutesUnit}',
                  tone: NoWaveBadgeTone.neutral,
                ),
              ],
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              labels.orderSectionTitle,
              style: Theme.of(
                context,
              ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            Wrap(
              spacing: NoWaveSpacing.small,
              runSpacing: NoWaveSpacing.small,
              children: SeriesOrderMode.values
                  .map(
                    (mode) => ChoiceChip(
                      label: Text(_orderLabel(mode)),
                      selected: _orderMode == mode,
                      onSelected: (_) => _updateOptions(() {
                        _orderMode = mode;
                      }),
                    ),
                  )
                  .toList(growable: false),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              labels.optionsSectionTitle,
              style: Theme.of(
                context,
              ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(labels.includeTocLabel),
              value: _includeToc,
              onChanged: (v) => _updateOptions(() => _includeToc = v),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(labels.includeMetadataLabel),
              value: _includeMetadata,
              onChanged: (v) => _updateOptions(() => _includeMetadata = v),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(labels.includeStatsLabel),
              value: _includeStats,
              onChanged: (v) => _updateOptions(() => _includeStats = v),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(labels.groupByFolderLabel),
              value: _groupByFolder,
              onChanged: (v) => _updateOptions(() => _groupByFolder = v),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            Text(
              labels.previewSectionTitle,
              style: Theme.of(
                context,
              ).textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: NoWaveSpacing.small),
            if (_compiled.tocEntries.isEmpty)
              Text(
                labels.emptyArticlesMessage,
                style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              ...List.generate(_compiled.tocEntries.length, (idx) {
                final entry = _compiled.tocEntries[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: NoWaveSpacing.xs),
                  child: Text(
                    '${idx + 1}. ${entry.title} (${entry.readingMinutes} ${labels.minutesUnit})',
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
                  ),
                );
              }),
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
                  label: labels.exportAction,
                  variant: NoWaveButtonVariant.primary,
                  onPressed: widget.articles.isEmpty
                      ? null
                      : () => widget.onExport(_compiled),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
