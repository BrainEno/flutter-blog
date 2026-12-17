import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/data/local_library_import.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_docx_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:file_selector/file_selector.dart';

final _t0 = DateTime.utc(2026, 11, 29, 8);

LocalArticle _article({
  String id = 'local:0123456789abcdef',
  String title = '第一篇',
  String body = '正文一段。',
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

/// A file that exists only as answers from the three seams: no path is touched,
/// so no disk is involved and a size can be whatever the test needs.
class _FakeFile {
  _FakeFile({this.bytes = 1024, this.text = '{}', this.raw});

  int bytes;
  String text;

  /// Set to hand the seam bytes that are not text at all - a Word file, or a
  /// binary the author picked by mistake.
  Uint8List? raw;
  int reads = 0;
  int sizes = 0;

  LocalBackupPicker get pick =>
      () async => XFile('chosen-backup.json');

  LocalBackupSizer get size => (file) async {
    sizes++;
    return bytes;
  };

  LocalBackupReader get read => (file) async {
    reads++;
    return raw ?? Uint8List.fromList(utf8.encode(text));
  };
}

/// The text of a file that must be refused for `kind`, built from a real backup
/// so each case differs from a good file in exactly one way.
String _refusal(String kind) {
  final written = LocalArticleCodec.encodeBackup([_article()], _t0);
  switch (kind) {
    case 'notABackup':
      return '{"format":"someotherapp","version":2,"articles":[]}';
    case 'tampered':
      return written.replaceFirst('正文一段。', '正文被改。');
    case 'newerVersion':
      return written.replaceFirst(
        '"version": ${LocalArticleCodec.backupVersion}',
        '"version": 99',
      );
    case 'unknownAlgorithm':
      return written.replaceFirst('"fnv1a32:', '"sha256:');
    case 'missingChecksum':
      return written.replaceAll(RegExp(r'"checksum": "[^"]*",\s*'), '');
    case 'brokenRow':
      return written.replaceFirst('"title": "第一篇"', '"title": 7');
    default:
      return written;
  }
}

void main() {
  Future<LocalArticleBackup?> read(_FakeFile file) => LocalLibraryImporter(
    pick: file.pick,
    size: file.size,
    read: file.read,
  ).requestBackup();

  group('LocalLibraryImporter', () {
    test('a cancelled picker is a null answer, not an error', () async {
      final file = _FakeFile();
      final backup = await LocalLibraryImporter(
        pick: () async => null,
        size: file.size,
        read: file.read,
      ).requestBackup();
      expect(backup, isNull);
      // Sizing and reading are the parts that cost something, so a cancel may
      // not reach either of them.
      expect(file.sizes, 0);
      expect(file.reads, 0);
    });

    test('a Word file is refused by what it holds, not by its name', () async {
      final written = buildLocalLibraryDocx([_article()], now: _t0);
      final file = _FakeFile(bytes: written.bytes.length, raw: written.bytes);
      await expectLater(
        read(file),
        throwsA(
          predicate<LocalArticleFormatException>(
            (error) => error.issue == LocalArticleFormatIssue.wordDocument,
          ),
        ),
      );
    });

    test('a renamed Word file is still refused as a Word file', () async {
      final written = buildLocalLibraryDocx([_article()], now: _t0);
      final file = _FakeFile(bytes: written.bytes.length, raw: written.bytes);
      await expectLater(
        read(file),
        throwsA(
          predicate<LocalArticleFormatException>(
            (error) => error.issue == LocalArticleFormatIssue.wordDocument,
          ),
        ),
      );
    });

    test('bytes that are not text are refused as not a backup', () async {
      final file = _FakeFile(
        bytes: 8,
        raw: Uint8List.fromList([
          0xff,
          0xfe,
          0x00,
          0x01,
          0x02,
          0x03,
          0x04,
          0x05,
        ]),
      );
      await expectLater(
        read(file),
        throwsA(
          predicate<LocalArticleFormatException>(
            (error) => error.issue == LocalArticleFormatIssue.notABackup,
          ),
        ),
      );
    });

    test('a valid backup arrives proved, and the file was read once', () async {
      final file = _FakeFile(
        text: LocalArticleCodec.encodeBackup([_article()], _t0),
      );
      final backup = await read(file);
      expect(backup, isNotNull);
      expect(backup!.checksumState, LocalArticleBackupChecksum.verified);
      expect(backup.articles.single.title, '第一篇');
      expect(file.reads, 1);
    });

    test('an oversized file is refused before it is read', () async {
      final file = _FakeFile(bytes: AppLimits.localLibraryImportMaxBytes + 1);
      await expectLater(
        read(file),
        throwsA(
          isA<LocalArticleFormatException>().having(
            (e) => e.issue,
            'issue',
            LocalArticleFormatIssue.tooLarge,
          ),
        ),
      );
      expect(file.reads, 0, reason: '读了才拒绝，省不下那次内存');
    });

    test('the exact limit is not over the limit', () async {
      final file = _FakeFile(
        bytes: AppLimits.localLibraryImportMaxBytes,
        text: LocalArticleCodec.encodeBackup(const [], _t0),
      );
      expect(await read(file), isNotNull);
      expect(file.reads, 1);
    });

    test('each refusal carries the reason the screen asks for', () async {
      final cases = <String, LocalArticleFormatIssue>{
        'notABackup': LocalArticleFormatIssue.notABackup,
        'tampered': LocalArticleFormatIssue.editedOrTruncated,
        'newerVersion': LocalArticleFormatIssue.newerVersion,
        'unknownAlgorithm': LocalArticleFormatIssue.unknownAlgorithm,
        // Version 2 without the field it promises: same remedy as a mismatch.
        'missingChecksum': LocalArticleFormatIssue.editedOrTruncated,
        // A row the reader cannot use.
        'brokenRow': LocalArticleFormatIssue.malformed,
      };
      for (final entry in cases.entries) {
        final file = _FakeFile(text: _refusal(entry.key));
        await expectLater(
          read(file),
          throwsA(
            isA<LocalArticleFormatException>().having(
              (e) => e.issue,
              'issue',
              entry.value,
            ),
          ),
          reason: entry.key,
        );
      }
    });

    test('a bad file is still closed out: one prompt, one read', () async {
      // The picker is asked once per import, and the read happens once - a
      // retry here would re-ask the author for a file they already chose.
      final file = _FakeFile(text: _refusal('tampered'));
      await expectLater(
        read(file),
        throwsA(isA<LocalArticleFormatException>()),
      );
      expect(file.sizes, 1);
      expect(file.reads, 1);
    });
  });
}
