import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:file_selector/file_selector.dart';

/// The picker seam: ask for one file, or answer `null` when the author cancels.
typedef LocalBackupPicker = Future<XFile?> Function();

/// The size seam, checked before the file's text exists anywhere.
typedef LocalBackupSizer = Future<int> Function(XFile file);

/// The read seam: turn the chosen file into text.
typedef LocalBackupReader = Future<String> Function(XFile file);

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
       _read = read ?? _readAsText;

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
    return LocalArticleCodec.decodeBackup(await _read(file));
  }
}

Future<XFile?> _openOneFile() async => openFile();

Future<int> _lengthOf(XFile file) => file.length();

Future<String> _readAsText(XFile file) => file.readAsString();
