import 'dart:io';

import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Hands the written export to the platform share sheet.
typedef LocalExportSharer =
    Future<void> Function(List<XFile> files, String title);

Future<void> _shareWithSystemSheet(List<XFile> files, String title) async {
  await SharePlus.instance.share(ShareParams(title: title, files: files));
}

/// Writes a Local library export and opens the share sheet with it.
///
/// The contract is the one `DiagnosticsFileExporter` and `UserDataExporter`
/// already keep, and for the same reasons:
///
/// * the file lands in the app's **temporary** directory, because the copy the
///   author keeps is wherever the share sheet sends it;
/// * exactly one file per export, even when the library holds many articles -
///   a multi-file share is a promise about every receiving app on every
///   platform, and "it took the first one" is the failure mode that would lose
///   the author's work silently;
/// * earlier exports of ours are removed before a new one is written, and the
///   newest is kept until the next export, because some share targets read the
///   file after the sheet has already returned;
/// * failures **propagate** to the caller. Nothing is retried behind the
///   author's back, and what they are told is what the file system said.
///
/// DOCX is offered for **writing** and refused for reading: `LocalDocxDocument`
/// builds a real OPC package with its own loss report, because renaming a
/// Markdown file is not a conversion (ADR 0001 P2, ADR 0015). Reading one back
/// needs the hardened archive reader `notion_zip.dart` already is, generalized
/// out of Notion's policy, and that is its own slice.
///
/// The pages hold the [LocalArticleExporter] port, not this class: the Local
/// library has to work signed out and offline, so nothing here may reach a
/// client or a session - the same rule the article store keeps.
class LocalLibraryExporter implements LocalArticleExporter {
  LocalLibraryExporter({
    Future<Directory> Function()? temporaryDirectory,
    LocalExportSharer? share,
    DateTime Function()? clock,
  }) : _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory,
       _share = share ?? _shareWithSystemSheet,
       _clock = clock ?? DateTime.now;

  final Future<Directory> Function() _temporaryDirectory;
  final LocalExportSharer _share;
  final DateTime Function() _clock;

  /// True for a file name this exporter wrote: the prefix, then one format's own
  /// name, then that same format's own extension. Scoped to its own names
  /// because the temporary directory is shared with the other exporters -
  /// their scratch files are theirs to remove.
  static bool isExportFileName(String name) {
    if (!name.startsWith(localExportFilePrefix)) return false;
    final stem = name.substring(localExportFilePrefix.length);
    if (stem.startsWith(localAnthologyExportStem) && stem.endsWith('.md')) {
      return true;
    }
    // One enum decides both halves, so a format added to the sheet cannot become
    // a file this class writes without also becoming one it cleans up. The pair
    // has to be exact rather than "any name, any extension": a file that mixes
    // them was not written here, and this directory is not this class's to empty.
    return LocalLibraryExportFormat.values.any(
      (format) =>
          stem.startsWith('${format.name}-') &&
          stem.endsWith('.${localExportExtension(format)}'),
    );
  }

  @override
  Future<LocalExportFile> exportLibrary({
    required List<LocalArticle> articles,
    required LocalLibraryExportFormat format,
    required String shareTitle,
  }) async {
    final file = buildLocalLibraryExport(
      articles: articles,
      format: format,
      now: _clock(),
    );
    return exportFile(file: file, shareTitle: shareTitle);
  }

  @override
  Future<LocalExportFile> exportFile({
    required LocalExportFile file,
    required String shareTitle,
  }) async {
    final directory = await _temporaryDirectory();
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    await _removeStaleExports(directory);
    final path = '${directory.path}${Platform.pathSeparator}${file.fileName}';
    await File(path).writeAsBytes(file.contents, flush: true);
    await _share([
      XFile(path, mimeType: localExportMimeType(file.fileName)),
    ], shareTitle);
    return file;
  }

  Future<void> _removeStaleExports(Directory directory) async {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      if (!isExportFileName(name)) continue;
      try {
        await entity.delete();
      } on FileSystemException catch (error) {
        // Best effort: a leftover scratch file must not block the export the
        // author asked for. The OS reclaims the temporary directory anyway.
        AppLogger.debug(
          'stale local-library export kept: ${error.runtimeType}',
        );
      }
    }
  }
}
