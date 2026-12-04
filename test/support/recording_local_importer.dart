import 'dart:async';

import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';

/// A [LocalArticleImporter] that answers what the test needs: no picker, no
/// file system, no read.
///
/// The mirror of `RecordingLocalArticleExporter`, and the same trick buys the
/// same thing: a widget test can drive a whole import - including a refusal -
/// by handing the page a backup as text, and then assert what the library looks
/// like afterwards. That is only honest because the page runs the *real* codec
/// and the *real* plan over these bytes; a fake that returned a finished
/// `LocalArticleBackup` would let a page pass a test with no import in it.
class RecordingLocalArticleImporter implements LocalArticleImporter {
  RecordingLocalArticleImporter({
    this.text,
    this.cancelled = false,
    this.failWith,
    this.gate,
  });

  /// The file's contents, exactly as an author's backup file would hold them.
  String? text;

  /// True answers `null`, which is the author closing the picker.
  bool cancelled;

  /// Thrown instead of reading anything, for a picker or a size-cap refusal.
  Object? failWith;

  /// When set, the read waits for this before answering, so a test can hold
  /// the flow mid-air - which is the only way to ask what a second tap does.
  Completer<void>? gate;

  /// One entry per prompt, so a test can say the sheet was opened once and not
  /// twice - the button is disabled while a read is in flight.
  int calls = 0;

  @override
  Future<LocalArticleBackup?> requestBackup() async {
    calls++;
    await gate?.future;
    final failure = failWith;
    if (failure != null) throw failure;
    if (cancelled) return null;
    final contents = text;
    if (contents == null) {
      throw const LocalArticleFormatException(
        'no file was offered to this fake importer',
        issue: LocalArticleFormatIssue.notABackup,
      );
    }
    return LocalArticleCodec.decodeBackup(contents);
  }
}
