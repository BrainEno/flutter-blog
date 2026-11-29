import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/presentation/sources/article_source_labels.dart';
import 'package:flutter/material.dart';

/// One row of the device library.
///
/// Everything about it is one tap deep at most: the row opens the editor, the
/// overflow holds export, publish and delete. Delete is *not* reachable without
/// the confirmation the page shows - this widget only asks for it.
class LocalLibraryTile extends StatelessWidget {
  const LocalLibraryTile({
    super.key,
    required this.article,
    required this.onOpen,
    required this.onDelete,
    required this.onPublish,
    required this.onExport,
    required this.exportFormats,
    this.publishTargets = const [],
    this.isPublishing = false,
  });

  final Article article;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final void Function(ArticleSourceId target, bool copyOnly) onPublish;
  final void Function(ArticleFileFormat format) onExport;
  final List<ArticleFileFormat> exportFormats;
  final List<ArticleSourceId> publishTargets;
  final bool isPublishing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = [
      if (article.folder != null && article.folder!.isNotEmpty) article.folder!,
      formatDate(context, article.updatedAt),
      if (article.sync != ArticleSyncState.localOnly)
        article.sync.label(context),
    ].join(' · ');
    return Semantics(
      button: true,
      label: article.title,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: NoWaveSpacing.medium),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      article.title.isEmpty
                          ? context.l10n.unknownValue
                          : article.title,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (article.summary.isNotEmpty) ...[
                      const SizedBox(height: NoWaveSpacing.xs),
                      Text(
                        article.summary,
                        style: Theme.of(context).textTheme.bodyMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: NoWaveSpacing.xs),
                    Text(subtitle, style: NoWaveTypography.meta(context)),
                    const SizedBox(height: NoWaveSpacing.xs),
                    Row(
                      children: [
                        ArticleStateMarks(article: article),
                        if (isPublishing) ...[
                          const SizedBox(width: NoWaveSpacing.small),
                          SizedBox(
                            width: NoWaveIconSize.inline,
                            height: NoWaveIconSize.inline,
                            child: CircularProgressIndicator(
                              strokeWidth: NoWaveStroke.focus,
                              color: scheme.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<_RowAction>(
                tooltip: context.l10n.localEditorMore,
                enabled: !isPublishing,
                onSelected: (action) {
                  switch (action) {
                    case _RowAction.delete:
                      onDelete();
                    case _RowAction.publishNowave:
                      onPublish(ArticleSourceId.nowave, false);
                    case _RowAction.copyNowave:
                      onPublish(ArticleSourceId.nowave, true);
                    case _RowAction.publishNotion:
                      onPublish(ArticleSourceId.notion, false);
                    case _RowAction.copyNotion:
                      onPublish(ArticleSourceId.notion, true);
                    case _RowAction.exportMarkdown:
                      onExport(ArticleFileFormat.markdown);
                    case _RowAction.exportText:
                      onExport(ArticleFileFormat.text);
                    case _RowAction.exportDocx:
                      onExport(ArticleFileFormat.docx);
                  }
                },
                itemBuilder: (context) => [
                  for (final target in publishTargets) ...[
                    PopupMenuItem(
                      value: target == ArticleSourceId.nowave
                          ? _RowAction.publishNowave
                          : _RowAction.publishNotion,
                      child: Text(
                        target == ArticleSourceId.notion
                            ? context.l10n.localEditorPublishToNotion
                            : context.l10n.localEditorPublishToNowave,
                      ),
                    ),
                    PopupMenuItem(
                      value: target == ArticleSourceId.nowave
                          ? _RowAction.copyNowave
                          : _RowAction.copyNotion,
                      child: Text(context.l10n.publishCopyOnly),
                    ),
                  ],
                  PopupMenuItem(
                    value: _RowAction.exportMarkdown,
                    child: Text(context.l10n.localExportMarkdown),
                  ),
                  PopupMenuItem(
                    value: _RowAction.exportDocx,
                    child: Text(context.l10n.localExportDocx),
                  ),
                  PopupMenuItem(
                    value: _RowAction.exportText,
                    child: Text(context.l10n.formatText),
                  ),
                  PopupMenuItem(
                    value: _RowAction.delete,
                    child: Text(context.l10n.actionDelete),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _RowAction {
  delete,
  publishNowave,
  copyNowave,
  publishNotion,
  copyNotion,
  exportMarkdown,
  exportText,
  exportDocx,
}
