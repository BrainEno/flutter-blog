import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// The copy of the Local library's export feature, in one place because the
/// sheet that asks and the page that reports the result have to describe the
/// same files. A format whose description disagrees with the notice under the
/// list is worse than no description at all.
String localLibraryExportName(
  AppLocalizations l10n,
  LocalLibraryExportFormat format,
) => switch (format) {
  LocalLibraryExportFormat.backup => l10n.localExportBackupName,
  LocalLibraryExportFormat.markdown => l10n.localExportMarkdownName,
  LocalLibraryExportFormat.text => l10n.localExportTextName,
  LocalLibraryExportFormat.docx => l10n.localExportDocxName,
};

/// What one format does not carry, said before the author picks it.
String localLibraryExportShape(
  AppLocalizations l10n,
  LocalLibraryExportFormat format,
) => switch (format) {
  LocalLibraryExportFormat.backup => l10n.localExportBackupShape,
  LocalLibraryExportFormat.markdown => l10n.localExportMarkdownShape,
  LocalLibraryExportFormat.text => l10n.localExportTextShape,
  LocalLibraryExportFormat.docx => l10n.localExportDocxShape,
};

/// What one conversion could not carry across, in the author's language.
///
/// The note's own `detail` is English prose from the codec and is not shown:
/// the catalog is what makes this readable in both languages (the rule
/// `ui_copy_literals` keeps for every other screen).
///
/// Named for the *conversion*, not for the export, because both directions report
/// the same codes: the writer says what a format drops, and the Markdown reader
/// that arrived with P5 says what a file did not carry. It returns [String] rather
/// than a nullable since then - the three read-direction codes used to answer
/// `null` on the promise that "the day a Markdown reader lands, the compiler asks
/// for its wording", and that day is this one, so the promise is kept and no
/// caller has to filter a null out of its own notice list.
String localArticleConversionNote(
  AppLocalizations l10n,
  ConversionNoteCode code,
) => switch (code) {
  ConversionNoteCode.metadataDropped => l10n.localExportNoteMetadataDropped,
  ConversionNoteCode.formatFlattened => l10n.localExportNoteFormatFlattened,
  ConversionNoteCode.mediaDropped => l10n.localExportNoteMediaDropped,
  ConversionNoteCode.titleInferred => l10n.localArticleNoteTitleInferred,
  ConversionNoteCode.unknownKey => l10n.localArticleNoteUnknownKey,
  ConversionNoteCode.dateIgnored => l10n.localArticleNoteDateIgnored,
};

/// Asks which file the library should be written as, and answers the choice.
///
/// Cancel is the sheet's own dismissal (drag or tap outside): three options is
/// a short list, and a fourth "不导出" row next to them is a button that does
/// nothing - the same reason the reader's text-size sheet has no cancel.
Future<LocalLibraryExportFormat?> showLocalLibraryExportSheet(
  BuildContext context,
) => showModalBottomSheet<LocalLibraryExportFormat>(
  context: context,
  useSafeArea: true,
  builder: (_) => const _LocalLibraryExportSheet(),
);

class _LocalLibraryExportSheet extends StatelessWidget {
  const _LocalLibraryExportSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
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
                l10n.localExportTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(l10n.localExportHint, style: NoWaveTypography.meta(context)),
            const SizedBox(height: NoWaveSpacing.large),
            for (final format in LocalLibraryExportFormat.values)
              _FormatRow(format: format),
          ],
        ),
      ),
    );
  }
}

class _FormatRow extends StatelessWidget {
  const _FormatRow({required this.format});

  final LocalLibraryExportFormat format;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    void choose() => Navigator.of(context).pop(format);
    return InkWell(
      key: ValueKey('local-export-format-${format.name}'),
      onTap: choose,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: NoWaveSpacing.small),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              localLibraryExportName(l10n, format),
              style: NoWaveTypography.title(context),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              localLibraryExportShape(l10n, format),
              style: NoWaveTypography.meta(
                context,
              ).copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
