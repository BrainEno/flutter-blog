import 'dart:convert';
import 'dart:typed_data';

/// The leaf types of the Notion import, in one file, so the readers can
/// depend on each other without depending on each other.
///
/// The import domain has four files that all talk about the same handful of
/// things: a chosen file, a reason a choice failed, a Markdown page, and the
/// text inside a Markdown file. Each of them declared one of those things,
/// and each of them needed one declared by another - so the four formed a
/// cycle that no file could be moved out of without a circular import.
///
/// The rule this file follows: a type that only holds data, and that no
/// reader needs behaviour from, belongs here. Everything with behaviour
/// stays with the reader that owns it.

/// A file the author chose on the device: a no-wave JSON bundle, a Markdown
/// page exported from Notion, a database CSV or an image beside it, or the
/// ZIP Notion's "Export → Markdown & CSV" produces.
class NotionImportFile {
  const NotionImportFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// One Markdown page: the file it came from, or the name a pasted page is
/// given, and its text.
class NotionMarkdownEntry {
  const NotionMarkdownEntry(this.name, this.text, {this.pasted = false});

  final String name;
  final String text;

  /// Pasted rather than read from a file: identified by its title.
  final bool pasted;
}

/// Why a choice could not become a bundle at all. The sheet words each kind;
/// [name] is the file it is about, when there is one.
enum NotionImportSourceError {
  /// More than may be chosen at once, more Markdown and CSV than one
  /// request carries, or a converted bundle too large for a request.
  tooLarge,

  /// Not `.json`, `.md`, `.csv`, `.zip` or an image - or more than one JSON
  /// bundle, or a JSON bundle mixed with other files.
  unsupportedFile,

  /// A JSON file that is not a no-wave bundle.
  invalidBundle,

  /// A ZIP that is cut short, split, encrypted, ZIP64 or otherwise unreadable.
  invalidZip,

  /// A ZIP listing more entries than the reader opens.
  tooManyEntries,

  /// More than 200 Markdown pages.
  tooManyPages,

  /// A Markdown file that is not UTF-8 text.
  invalidText,

  /// Two pages with the same identity: the same export chosen twice.
  duplicatePage,

  /// Nothing that can become an article: no page has a title.
  noPages,

  /// Only database CSVs: they carry properties, not articles.
  csvOnly,
}

class NotionImportSourceException implements Exception {
  const NotionImportSourceException(this.error, {this.name = ''});

  final NotionImportSourceError error;
  final String name;

  @override
  String toString() => 'NotionImportSourceException(${error.name}, $name)';
}

/// Strict UTF-8, like the desk: a mis-encoded file is refused rather than
/// imported with replacement characters in it.
String decodeMarkdown(NotionImportFile file) {
  try {
    return utf8.decode(file.bytes);
  } on FormatException {
    throw NotionImportSourceException(
      NotionImportSourceError.invalidText,
      name: file.name,
    );
  }
}
