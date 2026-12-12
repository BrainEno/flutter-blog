import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_docx_package.dart';
import 'package:file_selector/file_selector.dart';

/// The picker seam: ask for one file, or answer `null` when the author cancels.
typedef LocalBackupPicker = Future<XFile?> Function();

/// The size seam, checked before the file's text exists anywhere.
typedef LocalBackupSizer = Future<int> Function(XFile file);

/// The read seam: hand over the chosen file's bytes.
///
/// Bytes rather than text, because the author is allowed to pick anything and a
/// Word document is not decodable as text - the failure this seam's `String`
/// signature used to produce, where picking a `.docx` ended in a decoder error
/// instead of a sentence about the format.
typedef LocalBackupReader = Future<Uint8List> Function(XFile file);

/// Reads a backup file the author picked.
///
/// Three injected collaborators, for the same reason `LocalLibraryExporter` has
/// three: everything that touches the platform is a seam, so a test can hold a
/// file of any size without a disk and answer any text without a picker.
///
/// The picker does not filter by type, which is the Notion import's choice too
/// and for the same reason: a filter a platform implements badly shows an empty
/// list, and an empty list is a dead end with nothing to report. Here the cost
/// of not filtering is one sentence - `decodeBackup` refuses a file that is not
/// a Local backup and says which kind of file it met - so refusing is the safer
/// half of the trade.
///
/// The size is checked on the *file*, before its contents are read: reading a
/// String of any size is the failure being prevented, so what the author is
/// told is "it was not opened". Nothing here retries, and nothing here writes -
/// writing is a decision the page makes with the author, later.
class LocalLibraryImporter implements LocalArticleImporter {
  LocalLibraryImporter({
    LocalBackupPicker? pick,
    LocalBackupSizer? size,
    LocalBackupReader? read,
  }) : _pick = pick ?? _openOneFile,
       _size = size ?? _lengthOf,
       _read = read ?? _readAsBytes;

  final LocalBackupPicker _pick;
  final LocalBackupSizer _size;
  final LocalBackupReader _read;

  @override
  Future<LocalArticleBackup?> requestBackup() async {
    final file = await _pick();
    if (file == null) return null;
    final bytes = await _size(file);
    if (bytes > AppLimits.localLibraryImportMaxBytes) {
      throw LocalArticleFormatException(
        'backup file is $bytes bytes, over the '
        '${AppLimits.localLibraryImportMaxBytes} byte limit - it was not read',
        issue: LocalArticleFormatIssue.tooLarge,
      );
    }
    final contents = await _read(file);
    if (looksLikeLocalDocx(contents)) {
      // Recognized by what the container holds, not by the extension the author
      // kept: this build writes Word files and cannot yet read one, and saying
      // which half is missing beats a decode error about text.
      throw LocalArticleFormatException(
        'the chosen file is a Word document (an OPC package holding '
        '\'word/document.xml\'), which this build writes but cannot read back',
        issue: LocalArticleFormatIssue.wordDocument,
      );
    }
    String text;
    try {
      text = utf8.decode(contents);
    } on FormatException {
      // Not text, so not a backup either: `decodeBackup` reads JSON.
      throw LocalArticleFormatException(
        'the chosen file is not UTF-8 text, so it is not a Local backup',
        issue: LocalArticleFormatIssue.notABackup,
      );
    }
    return LocalArticleCodec.decodeBackup(text);
  }
}

Future<XFile?> _openOneFile() async => openFile();

Future<int> _lengthOf(XFile file) => file.length();

Future<Uint8List> _readAsBytes(XFile file) => file.readAsBytes();
