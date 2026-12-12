import 'dart:typed_data';

import 'package:belog/core/archive/zip_archive.dart';
import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/blog/domain/notion_import/notion_bundle.dart';
import 'package:belog/features/blog/domain/notion_import/notion_import_types.dart';
import 'package:belog/features/blog/domain/notion_import/notion_local_images.dart';

/// What a Notion export ZIP holds that an import can use.
class NotionZipContents {
  const NotionZipContents(this.entries, this.images);

  /// Markdown pages and the database CSVs beside them, in archive order.
  final List<NotionMarkdownEntry> entries;

  /// Image files by their path inside the export, read only when uploaded.
  final Map<String, NotionLocalImage> images;
}

/// The Markdown pages, database CSVs and images inside a Notion export ZIP,
/// read in memory.
///
/// The archive itself is walked by [ZipArchive], which is where the hostile-file
/// rules live; what is left here is what only Notion can decide:
///
/// * which files are content - `.md` pages and `.csv` databases, with macOS
///   resource forks and everything else skipped, and images kept by name without
///   being inflated;
/// * that an export arrives as part archives nested one level deep, so a `.zip`
///   inside is read as the same archive rather than as a file, down to
///   [AppLimits.notionZipMaxDepth] and no further;
/// * the budgets, which are Notion's and not the format's: at most
///   [AppLimits.notionZipMaxEntries] records, at most [NotionBundle.maxPages]
///   pages, and at most [NotionBundle.maxRequestBytes] of text across every part
///   of the export together - the size a single request could carry anyway;
/// * the vocabulary of refusal, so an author sees「这个 Notion 导出不完整」rather
///   than a parse error.
///
/// A file larger than [AppLimits.notionImportMaxSourceBytes] is refused before
/// anything is read from it, nested part archives included. Nothing is written to
/// disk, and no path inside the archive is used for anything but a name.
NotionZipContents readNotionZip(Uint8List bytes, {String name = ''}) {
  final budget = _Budget();
  final entries = <NotionMarkdownEntry>[];
  final images = <String, NotionLocalImage>{};
  _read(bytes, name, budget, entries, images, depth: 0);
  return NotionZipContents(entries, images);
}

/// What one export may cost, shared by every archive inside it: Notion splits a
/// large workspace into part archives, and the cap is on the workspace.
class _Budget {
  int inflated = 0;
  int pages = 0;
}

void _read(
  Uint8List bytes,
  String name,
  _Budget budget,
  List<NotionMarkdownEntry> entries,
  Map<String, NotionLocalImage> images, {
  required int depth,
}) {
  if (bytes.length > AppLimits.notionImportMaxSourceBytes) {
    throw NotionImportSourceException(
      NotionImportSourceError.tooLarge,
      name: name,
    );
  }
  final archive = _refusing(
    () => ZipArchive.parse(
      bytes,
      maxEntries: AppLimits.notionZipMaxEntries,
      name: name,
    ),
  );

  for (final entry in archive.entries) {
    final path = entry.name;
    final lower = path.toLowerCase();
    // A `.md` name is a page whether or not it can be read, and it is counted
    // before it is inflated: the budget has to stop a directory full of pages
    // that would each have been fine on its own.
    final isMarkdown = lower.endsWith('.md');
    final isText = isMarkdown || lower.endsWith('.csv');
    final isImage = isNotionImageFileName(lower);
    final isArchive =
        lower.endsWith('.zip') && depth < AppLimits.notionZipMaxDepth;
    if ((!isText && !isArchive && !isImage) ||
        RegExp(r'(^|/)__MACOSX/').hasMatch(path)) {
      continue;
    }
    if (isMarkdown && ++budget.pages > NotionBundle.maxPages) {
      throw NotionImportSourceException(
        NotionImportSourceError.tooManyPages,
        name: name,
      );
    }

    if (isImage) {
      // Read later, if at all; an image too large to upload is never read.
      images.putIfAbsent(
        path,
        () => NotionLocalImage(
          name: path,
          size: entry.size,
          read: () {
            if (entry.size > AppLimits.mediaUploadMaxBytes) {
              throw NotionImportSourceException(
                NotionImportSourceError.tooLarge,
                name: entry.source,
              );
            }
            return _refusing(
              () =>
                  archive.read(entry, maxBytes: AppLimits.mediaUploadMaxBytes),
            );
          },
        ),
      );
      continue;
    }

    // A nested part archive is read whole, then walked with the same text
    // budget; only its Markdown and CSV count toward that budget.
    final limit = isArchive
        ? AppLimits.notionImportMaxSourceBytes
        : NotionBundle.maxRequestBytes - budget.inflated;
    final content = _refusing(() => archive.read(entry, maxBytes: limit));
    if (isArchive) {
      _read(content, path, budget, entries, images, depth: depth + 1);
      continue;
    }
    budget.inflated += content.length;
    if (budget.inflated > NotionBundle.maxRequestBytes) {
      throw NotionImportSourceException(
        NotionImportSourceError.tooLarge,
        name: name,
      );
    }
    entries.add(
      NotionMarkdownEntry(
        path,
        decodeMarkdown(NotionImportFile(name: path, bytes: content)),
      ),
    );
  }
}

/// The core reader's reasons, translated into the ones this feature's callers
/// already know how to show. The name travels with it: which file was refused is
/// the only part of the message an author can do something about.
T _refusing<T>(T Function() body) {
  try {
    return body();
  } on ZipArchiveFormatException catch (error) {
    throw NotionImportSourceException(switch (error.problem) {
      ZipArchiveProblem.tooLarge => NotionImportSourceError.tooLarge,
      ZipArchiveProblem.tooManyEntries =>
        NotionImportSourceError.tooManyEntries,
      ZipArchiveProblem.malformed => NotionImportSourceError.invalidZip,
    }, name: error.source);
  }
}
