import 'package:belog/features/blog/domain/entities/article.dart';

/// What a document file holds, as far as this app can represent it.
///
/// A format is not a promise of fidelity. Each member below is a different
/// contract, and the reader says which one it got rather than relabelling
/// everything "Markdown":
///
/// * [markdown] - the author's own Markdown, byte for byte;
/// * [text] - plain text, promoted to Markdown by escaping nothing (plain text
///   is a valid Markdown subset, so nothing is lost);
/// * [docx] - Word: headings, emphasis and lists are recovered from the file's
///   own styles; anything else is dropped and counted;
/// * [json] - this app's own backup envelope, which round-trips everything it
///   stores including sync state and publication links.
enum ArticleFileFormat {
  markdown('md', 'text/markdown'),
  text('txt', 'text/plain'),
  docx(
    'docx',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  ),
  json('json', 'application/json');

  const ArticleFileFormat(this.extension, this.mimeType);

  /// The extension without a dot, lower case.
  final String extension;

  final String mimeType;

  /// Picks the format from a file name. Null when the extension is not one of
  /// ours: a picker that only checks "is it a file" must not then treat a PDF
  /// as plain text.
  static ArticleFileFormat? fromFileName(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return null;
    final extension = name.substring(dot + 1).toLowerCase();
    for (final format in ArticleFileFormat.values) {
      if (format.extension == extension) return format;
    }
    return null;
  }

  /// The file name an article is saved under: the title, reduced to
  /// characters every platform accepts, plus [extension].
  String fileNameFor(String title) {
    final cleaned = title
        .trim()
        // Path separators, control characters and the reserved set on
        // Windows/macOS/exFAT. Keeping the title readable matters more than
        // keeping every character.
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final base = cleaned.isEmpty ? 'article' : cleaned;
    final cut = base.length > 80 ? base.substring(0, 80).trim() : base;
    return '$cut.$extension';
  }
}

/// The parsed result of an import: an article draft plus what was lost.
class ImportedArticle {
  const ImportedArticle({
    required this.title,
    required this.body,
    required this.format,
    this.summary = '',
    this.tags = const [],
    this.folder = '',
    this.isDraft = true,
    this.contentLoss = ContentLoss.none,
    this.provenance,
  });

  final String title;
  final String body;
  final String summary;
  final List<String> tags;
  final String folder;
  final bool isDraft;

  /// The format the file was actually in.
  final ArticleFileFormat format;

  /// What the conversion dropped. [ContentLoss.none] is the only value that
  /// lets the editor claim the imported text is the document.
  final ContentLoss contentLoss;

  /// Where the content came from (`docx`), shown once in the editor so the
  /// author knows the body is a conversion rather than the original file.
  final String? provenance;

  @override
  String toString() =>
      'ImportedArticle($format, "${title.length > 40 ? '${title.substring(0, 40)}…' : title}", '
      'loss=${contentLoss.isNone ? 'none' : contentLoss.notes.join(',')})';
}

/// A file this app cannot read, with the reason a screen can act on.
class ArticleFileException implements Exception {
  const ArticleFileException(this.reason, {this.detail});

  final ArticleFileError reason;

  /// Diagnostic only; never shown to the user.
  final String? detail;

  @override
  String toString() =>
      'ArticleFileException($reason${detail == null ? '' : ': $detail'})';
}

enum ArticleFileError {
  /// The extension is not one this app handles.
  unsupportedType,

  /// The extension is ours but the bytes are not (a renamed file, a truncated
  /// ZIP, a text file that is not UTF-8).
  unreadable,

  /// The file is larger than the app will hold in memory.
  tooLarge,

  /// A DOCX whose `word/document.xml` is absent or malformed.
  malformedDocx,

  /// A JSON backup whose envelope is not one this app wrote.
  notABackup,

  /// Nothing readable inside (an empty file, a DOCX of empty paragraphs).
  empty,
}
