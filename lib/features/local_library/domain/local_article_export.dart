import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_docx_document.dart';

/// The file shapes the Local library can write out.
///
/// All three are whole-library exports, so the author is choosing a format
/// rather than a scope - and [LocalLibraryExportFormat.backup] is the only one
/// this app can read back. The other two are for reading and publishing
/// elsewhere: they carry no structure this app could re-import, and the file
/// they produce says so by omitting it.
enum LocalLibraryExportFormat {
  /// One JSON file: every field of every article, importable again.
  backup,

  /// One Markdown file: front matter and body per article, concatenated.
  markdown,

  /// One plain-text file: title and body per article. Lossy by construction,
  /// and the loss is reported rather than hidden (see [LocalExportFile.notes]).
  text,

  /// One Word document: the whole library as an OPC package. The only format
  /// whose file is not text, which is why [LocalExportFile.contents] is bytes.
  /// Writing it is real OOXML; reading one back is not offered yet - the
  /// codec sniffs a `.docx` and says so (ADR 0015).
  docx,
}

/// The file an export produced: its name, its contents, and what the
/// conversion could not carry.
///
/// The name is the one the author sees in the share sheet, so it is chosen
/// here rather than by whoever writes the bytes.
class LocalExportFile {
  const LocalExportFile({
    required this.fileName,
    required this.contents,
    this.notes = const [],
  });

  final String fileName;

  /// The file's bytes. Three of the four formats are text and are written from
  /// [text]; DOCX is a ZIP of XML parts, so the container has to be able to hold
  /// something an author cannot read in a text editor.
  final Uint8List contents;

  /// [contents] read back as text, for the three text formats.
  String get text => utf8.decode(contents);

  /// What the file does not hold, one entry per distinct loss. Empty for a
  /// lossless write.
  final List<ConversionNote> notes;
}

/// Writing the Local library out to a file and handing it to the author's share
/// sheet.
///
/// A port rather than a class the pages build: the implementation touches the
/// file system and the platform sheet, and the Local library has to keep
/// working signed out and offline - the same reason [LocalArticleRepository] is
/// a port.
abstract interface class LocalArticleExporter {
  Future<LocalExportFile> exportLibrary({
    required List<LocalArticle> articles,
    required LocalLibraryExportFormat format,
    required String shareTitle,
  });

  /// Writes a pre-built [LocalExportFile] (such as a compiled Markdown
  /// anthology) and hands it to the platform share sheet.
  Future<LocalExportFile> exportFile({
    required LocalExportFile file,
    required String shareTitle,
  });
}

/// Prefix stem used for compiled Markdown anthology exports so stale-file
/// cleanup recognizes them alongside whole-library exports.
const String localAnthologyExportStem = 'anthology-';

/// Builds a named [LocalExportFile] for a compiled Markdown anthology.
LocalExportFile buildAnthologyExportFile({
  required String markdown,
  required DateTime now,
}) {
  final stamp = localExportStamp(now);
  return LocalExportFile(
    fileName: '$localExportFilePrefix$localAnthologyExportStem$stamp.md',
    contents: _bytes(markdown),
  );
}

/// Every file this feature writes starts with this prefix. It is also how a
/// previous export is recognised and removed, so scratch files do not pile up.
const String localExportFilePrefix = 'belog-local-';

/// `<YYYYMMDD>-<HHMMSS>` in local time.
///
/// Local rather than UTC because the name is what the author reads in the share
/// sheet, and their own clock is the reference they have.
String localExportStamp(DateTime instant) {
  String two(int value) => value.toString().padLeft(2, '0');
  final local = instant.toLocal();
  return '${local.year}${two(local.month)}${two(local.day)}-'
      '${two(local.hour)}${two(local.minute)}${two(local.second)}';
}

/// The extension a format's file carries.
String localExportExtension(LocalLibraryExportFormat format) =>
    switch (format) {
      LocalLibraryExportFormat.backup => 'json',
      LocalLibraryExportFormat.markdown => 'md',
      LocalLibraryExportFormat.text => 'txt',
      LocalLibraryExportFormat.docx => 'docx',
    };

/// The content type a share target is told about, from the file name.
String localExportMimeType(String fileName) {
  if (fileName.endsWith('.json')) return 'application/json';
  if (fileName.endsWith('.md')) return 'text/markdown';
  if (fileName.endsWith('.docx')) return kLocalDocxContentType;
  return 'text/plain';
}

/// Builds the whole export: one file, named, with the losses listed once.
///
/// Pure, so the shape stays unit-tested without a file system - the same split
/// `buildUserDataExport` uses.
LocalExportFile buildLocalLibraryExport({
  required List<LocalArticle> articles,
  required LocalLibraryExportFormat format,
  required DateTime now,
}) {
  final stamp = localExportStamp(now);
  final suffix = localExportExtension(format);
  final name = '$localExportFilePrefix${format.name}-$stamp.$suffix';
  if (format == LocalLibraryExportFormat.backup) {
    return LocalExportFile(
      fileName: name,
      contents: _bytes(LocalArticleCodec.encodeBackup(articles, now)),
    );
  }

  if (format == LocalLibraryExportFormat.docx) {
    // The one format whose bytes are not text: an OPC package of XML parts,
    // written with the same Markdown grammar the app renders with.
    final docx = buildLocalLibraryDocx(articles, now: now);
    return LocalExportFile(
      fileName: name,
      contents: docx.bytes,
      notes: docx.notes,
    );
  }

  if (format == LocalLibraryExportFormat.markdown) {
    // `encodeMarkdown` writes front matter for exactly the fields an article
    // has, so no field is dropped and there is nothing to report.
    return LocalExportFile(
      fileName: name,
      contents: _bytes(
        [
          for (final article in articles)
            LocalArticleCodec.encodeMarkdown(article),
        ].join('\n\n'),
      ),
    );
  }

  final encoded = [
    for (final article in articles) LocalArticleCodec.encodeText(article),
  ];
  // One line per kind of loss, not per article: what the author needs is "TXT
  // does not hold tags", and two copies of that sentence would read as two
  // problems. The first article to hit a code speaks for the rest, and the
  // order is the order the articles were written in.
  final notes = <ConversionNote>[];
  final reported = <ConversionNoteCode>{};
  for (final result in encoded) {
    for (final note in result.notes) {
      if (reported.add(note.code)) {
        notes.add(note);
      }
    }
  }
  return LocalExportFile(
    fileName: name,
    contents: _bytes([for (final result in encoded) result.value].join('\n\n')),
    notes: notes,
  );
}

/// Text as the bytes a file is written from.
Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));
