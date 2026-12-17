import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_docx_package.dart';
import 'package:file_selector/file_selector.dart';

/// The picker seam: ask for files, answering an empty list when the author
/// cancelled without choosing any.
typedef LocalMarkdownPicker = Future<List<XFile>> Function();

/// The size seam, consulted before a file's bytes exist anywhere.
typedef LocalMarkdownSizer = Future<int> Function(XFile file);

/// The read seam: hand over the chosen file's bytes.
typedef LocalMarkdownReader = Future<Uint8List> Function(XFile file);

/// The clock seam: the file's modification time, or null when the platform
/// cannot say one.
typedef LocalMarkdownModTimeReader = Future<DateTime?> Function(XFile file);

/// Asks for files and reads them, as one batch, answering the domain's
/// [LocalMarkdownSelection] rather than a type of this layer's own: a second class
/// with that name here would have the port and this implementation agree on nothing
/// but the spelling, and the page - which is where the two meet - would not fail
/// until a file arrived. The analyzer found it; no test of mine would have, because
/// a fake importer was always closer to the domain than to a picker.
///
/// Four injected seams, for the reason [LocalLibraryImporter] has three: everything
/// that touches the platform is a seam, so a test can hold a selection of any size
/// and a file with any clock without a disk. Nothing here writes; the page decides
/// that with the author, later.
///
/// **The picker does not filter by extension**, the way the backup importer and the
/// Notion importer both already refuse to: a filter a platform implements badly
/// shows an empty list, and an empty list is a dead end with nothing to report.
/// Here the cost is also lower than the benefit, because `.md` is a convention and
/// not a format - an author's notes may be called `.markdown`, `.text`, or nothing
/// at all, and a file that turns out to be a Word document is refused **by name** in
/// the report instead of being hidden from the picker.
///
/// Two rules shape the answers:
///
/// * **Sizes are summed before anything is read.** A batch goes into memory
///   together or not at all, so the two batch limits are answered from `length()`
///   calls: the author hears "too big" before the app spends the memory the limit
///   exists to protect. Those two throw, because they describe the selection and
///   there is no single file to blame.
/// * **One bad file does not cancel the batch.** An oversized file, a file that is
///   not UTF-8 and a Word document are refused *by name* and listed, because an
///   author who picked ninety notes and three `.docx` files wants the ninety, and
///   wants to know which three missed.
class LocalLibraryMarkdownImporter implements LocalArticleMarkdownImporter {
  const LocalLibraryMarkdownImporter({
    LocalMarkdownPicker? pick,
    LocalMarkdownSizer? size,
    LocalMarkdownReader? read,
    LocalMarkdownModTimeReader? modified,
  }) : _pick = pick ?? _openFiles,
       _size = size ?? _lengthOf,
       _read = read ?? _readAsBytes,
       _modified = modified ?? _modifiedOf;

  final LocalMarkdownPicker _pick;
  final LocalMarkdownSizer _size;
  final LocalMarkdownReader _read;
  final LocalMarkdownModTimeReader _modified;

  @override
  /// Asks for files and reads them, or answers `null` when the author cancelled.
  ///
  /// Throws [LocalArticleMarkdownBatchLimit] for the two whole-selection limits,
  /// which have no single file to name.
  Future<LocalMarkdownSelection?> requestMarkdownFiles() async {
    final picked = await _pick();
    if (picked.isEmpty) return null;
    if (picked.length > AppLimits.markdownImportMaxFiles) {
      throw LocalArticleMarkdownBatchLimit(
        LocalArticleMarkdownIssue.tooManyFiles,
        fileCount: picked.length,
        totalBytes: 0,
      );
    }

    final sizes = <int>[];
    var total = 0;
    for (final file in picked) {
      final size = await _size(file);
      sizes.add(size);
      total += size;
    }
    if (total > AppLimits.markdownImportMaxTotalBytes) {
      throw LocalArticleMarkdownBatchLimit(
        LocalArticleMarkdownIssue.tooManyBytes,
        fileCount: picked.length,
        totalBytes: total,
      );
    }

    final files = <LocalArticleMarkdownFile>[];
    final refusals = <LocalArticleMarkdownRefusal>[];
    for (var index = 0; index < picked.length; index++) {
      final file = picked[index];
      if (sizes[index] > AppLimits.markdownImportMaxFileBytes) {
        // Named and skipped: the limit protects memory, and reading the rest of
        // the batch costs nothing the author did not ask for.
        refusals.add(
          LocalArticleMarkdownRefusal(
            fileName: file.name,
            issue: LocalArticleMarkdownIssue.tooLarge,
          ),
        );
        continue;
      }
      final contents = await _read(file);
      final text = _decodeText(contents);
      if (text == null) {
        refusals.add(
          LocalArticleMarkdownRefusal(
            fileName: file.name,
            issue: _refusalIssue(contents),
          ),
        );
        continue;
      }
      files.add(
        LocalArticleMarkdownFile(
          name: file.name,
          text: text,
          modifiedAt: await _modifiedSafe(file),
        ),
      );
    }
    return LocalMarkdownSelection(files: files, refusals: refusals);
  }

  /// What kind of bytes this is, decided by what they hold rather than by the
  /// extension the author kept.
  LocalArticleMarkdownIssue _refusalIssue(Uint8List contents) =>
      looksLikeLocalDocx(contents)
      ? LocalArticleMarkdownIssue.wordDocument
      : LocalArticleMarkdownIssue.notText;

  String? _decodeText(Uint8List contents) {
    try {
      return utf8.decode(contents);
    } on FormatException {
      return null;
    }
  }

  /// The modification time, or null when the platform cannot name one.
  ///
  /// A file the picker copied into cache has a real time; one handed over as bytes
  /// from a share target may have nothing to stat, and that is an *answer* rather
  /// than a failure to retry: an article whose file cannot be dated arrives with no
  /// date. Nothing here falls back to `DateTime.now()` - that would be the app
  /// inventing the one fact this field exists to keep honest.
  Future<DateTime?> _modifiedSafe(XFile file) async {
    try {
      return await _modified(file);
    } on Object {
      return null;
    }
  }
}

Future<List<XFile>> _openFiles() => openFiles();

Future<int> _lengthOf(XFile file) => file.length();

Future<Uint8List> _readAsBytes(XFile file) => file.readAsBytes();

Future<DateTime?> _modifiedOf(XFile file) async => file.lastModified();
