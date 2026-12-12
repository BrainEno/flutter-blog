import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/archive/zip_archive.dart';
import 'package:belog/core/archive/zip_format.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/zip_builder.dart';

/// The shared reader, tested on its own terms: what a stranger's archive has to
/// satisfy before this app treats it as content, and which questions the reader
/// deliberately leaves to whoever called it.
///
/// The Notion suite (`test/unit/blog/notion_markdown_test.dart`) exercises the same
/// code through that feature's policy; these cases pin the generic contract, because
/// a rule that is only ever tested through one caller is a rule that caller will
/// eventually bend.
void main() {
  final megabyte = 1024 * 1024;

  ZipArchive parse(
    List<int> bytes, {
    int maxEntries = 2000,
    String name = '',
  }) => ZipArchive.parse(
    Uint8List.fromList(bytes),
    maxEntries: maxEntries,
    name: name,
  );

  ZipArchiveEntry entryOf(ZipArchive archive, String name) =>
      archive.entries.firstWhere((entry) => entry.name == name);

  group('ZipArchive.parse', () {
    test(
      'a complete archive lists every entry, in order, without reading it',
      () {
        final archive = parse(
          buildZip([
            ZipEntry.text('a.md', '# A', deflate: false),
            ZipEntry.text('folder/b.md', '# B'),
            ZipEntry('folder/c.png', [9, 9, 9]),
            ZipEntry.text('sub/db.csv', 'Name,Tags', deflate: false),
          ], comment: 'exported by somebody'),
        );

        expect(archive.entries.map((entry) => entry.name), [
          'a.md',
          'folder/b.md',
          'folder/c.png',
          'sub/db.csv',
        ]);
        // The declared length is the record's, so a caller can plan with it before
        // paying for the inflation.
        expect(archive.entries.map((entry) => entry.size), [3, 3, 3, 9]);
        expect(archive.entries.every((entry) => entry.readable), isTrue);
      },
    );

    test('the whole archive has to be there', () {
      final whole = buildZip([ZipEntry.text('a.md', '# A')]);
      expect(
        () => parse(Uint8List.sublistView(whole, 0, whole.length - 3)),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
      expect(
        () => parse(utf8.encode('just some text, not an archive')),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
      expect(
        () => parse(<int>[]),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
    });

    test(
      'bytes appended after a valid archive do not make it two archives',
      () {
        final whole = buildZip([ZipEntry.text('a.md', '# A')]);
        expect(
          () => parse([...whole, ...utf8.encode('trailing')]),
          throwsA(_refused(ZipArchiveProblem.malformed)),
        );
      },
    );

    test(
      'a split or multi-disk archive is refused: the rest is not in hand',
      () {
        final bytes = buildZip([ZipEntry.text('a.md', '# A')]);
        final end = bytes.length - ZipFields.endOfDirectoryLength;
        // Either "this is disk 1 of several" or "the directory starts on another
        // disk"; both mean the numbers here are incomplete.
        for (final offset in [
          end + ZipFields.endDiskOffset,
          end + ZipFields.endDiskWithDirectoryOffset,
        ]) {
          final patch = Uint8List.fromList(bytes);
          patch[offset] = 1;
          expect(
            () => parse(patch),
            throwsA(
              isA<ZipArchiveFormatException>().having(
                (error) => error.detail,
                'detail',
                contains('disk'),
              ),
            ),
          );
        }
      },
    );

    test('ZIP64 is refused rather than read as a file of huge sizes', () {
      final bytes = Uint8List.fromList(
        buildZip([ZipEntry.text('a.md', '# A'), ZipEntry.text('b.md', '# B')]),
      );
      final data = ByteData.sublistView(bytes);
      final end = bytes.length - ZipFields.endOfDirectoryLength;
      // The end record's own placeholders: entries on this disk and total entries.
      data.setUint16(
        end + ZipFields.endEntriesOnDiskOffset,
        0xffff,
        Endian.little,
      );
      data.setUint16(
        end + ZipFields.endEntryCountOffset,
        0xffff,
        Endian.little,
      );
      expect(
        () => parse(bytes),
        throwsA(
          isA<ZipArchiveFormatException>().having(
            (error) => error.detail,
            'detail',
            contains('ZIP64'),
          ),
        ),
      );
    });

    test('a directory that does not run to the end record is corrupt', () {
      final bytes = Uint8List.fromList(
        buildZip([ZipEntry.text('a.md', '# A')]),
      );
      final data = ByteData.sublistView(bytes);
      final end = bytes.length - ZipFields.endOfDirectoryLength;
      // Claim the directory is one byte longer than it is.
      final size = data.getUint32(
        end + ZipFields.endDirectorySizeOffset,
        Endian.little,
      );
      data.setUint32(
        end + ZipFields.endDirectorySizeOffset,
        size + 1,
        Endian.little,
      );
      expect(
        () => parse(bytes),
        throwsA(
          isA<ZipArchiveFormatException>().having(
            (error) => error.detail,
            'detail',
            contains('does not run'),
          ),
        ),
      );
    });

    test('how many records to walk is the caller\'s, not the format\'s', () {
      final bytes = buildZip([
        for (var i = 0; i < 6; i++) ZipEntry.text('p$i.md', '# P$i'),
      ]);
      expect(parse(bytes, maxEntries: 6).entries, hasLength(6));
      expect(
        () => parse(bytes, maxEntries: 5),
        throwsA(_refused(ZipArchiveProblem.tooManyEntries)),
      );
    });

    test('names decode as UTF-8 when flagged, and both ways when not', () {
      final flagged = buildZip([ZipEntry.text('山/页.md', '# A')]);
      expect(parse(flagged).entries.single.name, '山/页.md');

      // Bit 11 cleared in both records: the bytes are still UTF-8, which is what
      // most writers that never heard of the flag emit.
      final unflagged = _patch(
        flagged,
        '山/页.md',
        flagsAnd: ~ZipFields.utf8NameFlag,
      );
      expect(parse(unflagged).entries.single.name, '山/页.md');

      // Bytes that cannot be UTF-8 at all are read as Latin-1 rather than refused,
      // because a zip from 1998 has an excuse for them. Same length, so only the
      // name's bytes change.
      final legacy = _patch(
        buildZip([ZipEntry.text('abcde.md', '# A')]),
        'abcde.md',
        flagsAnd: ~ZipFields.utf8NameFlag,
        nameBytes: latin1.encode('caféx.md'),
      );
      expect(parse(legacy).entries.single.name, 'caféx.md');
    });

    test('a record whose own fields run past the directory is refused', () {
      final bytes = buildZip([ZipEntry.text('a.md', '# A')]);
      // A name that reaches outside the directory, and a record whose comment
      // reaches outside it: both are the same failure seen from either end of one
      // 46-byte record, and a reader that walks on from either invents entries.
      expect(
        () => parse(_patch(bytes, 'a.md', nameLength: 200)),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
      expect(
        () => parse(_patch(bytes, 'a.md', entryCommentLength: 200)),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
    });

    test('a record that is not a record is refused', () {
      final bytes = buildZip([ZipEntry.text('a.md', '# A')]);
      expect(
        () => parse(_patch(bytes, 'a.md', clearSignature: true)),
        throwsA(
          isA<ZipArchiveFormatException>().having(
            (error) => error.detail,
            'detail',
            contains('does not start with a directory signature'),
          ),
        ),
      );
    });
  });

  group('ZipArchive.read', () {
    test('stored and deflated entries come back as written', () {
      final archive = parse(
        buildZip([
          ZipEntry.text('stored.md', '# Stored', deflate: false),
          ZipEntry.text('deflated.md', '# Deflated ' * 40),
        ]),
      );

      expect(
        utf8.decode(
          archive.read(entryOf(archive, 'stored.md'), maxBytes: megabyte),
        ),
        '# Stored',
      );
      expect(
        utf8.decode(
          archive.read(entryOf(archive, 'deflated.md'), maxBytes: megabyte),
        ),
        '# Deflated ' * 40,
      );
    });

    test('an extra field between the name and the data is honoured', () {
      // Real writers put timestamps and UNIX modes there, and the data starts after
      // them: a reader that assumes a bare 30-byte header reads the extra field as
      // content. The two lengths differ on purpose, because the format allows it and
      // only the local one shifts the data.
      final archive = parse(
        buildZip([
          ZipEntry.text(
            'a.md',
            '# A',
            extra: const [0x54, 0x55, 4, 0, 1, 2, 3, 4],
            directoryExtra: const [0x01, 0x00, 10, 0, ...List.filled(10, 7)],
          ),
        ]),
      );

      expect(
        utf8.decode(archive.read(archive.entries.single, maxBytes: megabyte)),
        '# A',
      );
    });

    test('an entry that defers its sizes to a data descriptor still reads', () {
      // Bit 3 means the local header's crc and sizes are placeholders and the real
      // ones are repeated after the data. Every unzip tool opens such a file,
      // because the central directory states the numbers either way - so refusing
      // it would be refusing a format feature this reader does not need.
      final archive = parse(
        _descriptorForm(
          buildZip([ZipEntry.text('a.md', '# A', deflate: false)]),
        ),
      );

      expect(
        utf8.decode(archive.read(archive.entries.single, maxBytes: megabyte)),
        '# A',
      );
    });

    test('content has to be the length the record declares', () {
      final archive = parse(
        buildZip([
          ZipEntry('a.md', utf8.encode('# A body'), declaredSize: 3),
          ZipEntry.text('b.md', '# B'),
        ]),
      );

      expect(
        () => archive.read(entryOf(archive, 'a.md'), maxBytes: megabyte),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
      // And the neighbour is still readable: one lying entry does not sink the file.
      expect(
        utf8.decode(archive.read(entryOf(archive, 'b.md'), maxBytes: megabyte)),
        '# B',
      );
    });

    test('content has to carry the checksum the record declares', () {
      final archive = parse(
        buildZip([
          ZipEntry.text('a.md', '# A', declaredCrc: 0x12345678),
          ZipEntry.text('b.md', '# B'),
        ]),
      );

      expect(
        () => archive.read(entryOf(archive, 'a.md'), maxBytes: megabyte),
        throwsA(
          isA<ZipArchiveFormatException>().having(
            (error) => error.detail,
            'detail',
            contains('crc-32'),
          ),
        ),
      );
      expect(
        utf8.decode(archive.read(entryOf(archive, 'b.md'), maxBytes: megabyte)),
        '# B',
      );
    });

    test('inflation stops at the cap instead of at the memory it would need', () {
      final archive = parse(
        buildZip([
          ZipEntry('bomb.md', Uint8List(9 * megabyte), declaredSize: 10),
        ]),
      );
      expect(archive.entries.single.size, 10);
      // The record is what lies and the stream is what keeps going: nothing about
      // the file hints at the nine megabytes it turns into, so only the cap - which
      // is consulted while inflating - stands between it and the process.

      expect(
        () => archive.read(archive.entries.single, maxBytes: 64 * 1024),
        throwsA(_refused(ZipArchiveProblem.tooLarge)),
      );
    });

    test(
      'a stored entry larger than the cap is refused before it is copied',
      () {
        final archive = parse(
          buildZip([ZipEntry('big.bin', Uint8List(4096), deflate: false)]),
        );

        expect(
          () => archive.read(archive.entries.single, maxBytes: 1024),
          throwsA(_refused(ZipArchiveProblem.tooLarge)),
        );
      },
    );

    test('an unusable entry is listed, not fatal', () {
      // The policy that makes this reader usable for a package format: an archive
      // carries files the caller has no use for, and one of them being encrypted or
      // compressed with a method nobody ships must not cost the caller the rest.
      final archive = parse(
        _withMethod(
          buildZip([
            ZipEntry('secret.md', utf8.encode('# S'), encrypted: true),
            ZipEntry.text('weird.md', '# W'),
            ZipEntry.text('a.md', '# A'),
          ]),
          'weird.md',
          method: 12,
        ),
      );

      expect(entryOf(archive, 'secret.md').readable, isFalse);
      expect(entryOf(archive, 'secret.md').encrypted, isTrue);
      expect(entryOf(archive, 'weird.md').supported, isFalse);
      expect(entryOf(archive, 'weird.md').readable, isFalse);
      expect(entryOf(archive, 'a.md').readable, isTrue);
      expect(
        utf8.decode(archive.read(entryOf(archive, 'a.md'), maxBytes: megabyte)),
        '# A',
      );
      expect(
        () => archive.read(entryOf(archive, 'secret.md'), maxBytes: megabyte),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
      expect(
        () => archive.read(entryOf(archive, 'weird.md'), maxBytes: megabyte),
        throwsA(
          isA<ZipArchiveFormatException>().having(
            (error) => error.detail,
            'detail',
            contains('neither stored nor deflated'),
          ),
        ),
      );
    });

    test('a record with ZIP64 placeholders is refused when read', () {
      // The directory says 4294967295; the real number is in an extra field this
      // reader does not consult, so trusting it would mean trusting a length of
      // four gigabytes. The rest of the archive stays available.
      final bytes = _patch(
        buildZip([ZipEntry.text('a.md', '# A'), ZipEntry.text('b.md', '# B')]),
        'a.md',
        size: ZipFields.zip64Marker32,
      );
      final marked = parse(bytes);
      expect(marked.entries.first.zip64, isTrue);
      expect(marked.entries.first.readable, isFalse);
      expect(
        () => marked.read(marked.entries.first, maxBytes: megabyte),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
      expect(
        utf8.decode(marked.read(marked.entries[1], maxBytes: megabyte)),
        '# B',
      );
    });

    test(
      'a local header that contradicts the directory is refused at read',
      () {
        final archive = parse(
          _brokenLocalHeader(buildZip([ZipEntry.text('a.md', '# A')])),
        );

        expect(archive.entries, hasLength(1));
        expect(
          () => archive.read(archive.entries.single, maxBytes: megabyte),
          throwsA(
            isA<ZipArchiveFormatException>().having(
              (error) => error.detail,
              'detail',
              contains('local header'),
            ),
          ),
        );
      },
    );

    test('an entry pointing outside the file is refused at read', () {
      final archive = parse(
        _brokenLocalHeader(
          buildZip([ZipEntry.text('a.md', '# A')]),
          offset: 400,
        ),
      );

      expect(
        () => archive.read(archive.entries.single, maxBytes: megabyte),
        throwsA(_refused(ZipArchiveProblem.malformed)),
      );
    });

    test('the refusal names the file and the path inside it', () {
      final inner = buildZip([ZipEntry.text('page.md', '# P', declaredCrc: 1)]);
      final outer = parse(
        buildZip([
          ZipEntry('Export-Part-1.zip', inner),
          ZipEntry.text('top.md', '# T'),
        ]),
        name: 'export.zip',
      );

      // Nothing here recursed: opening the part archive is the caller's decision,
      // and the label it passes is what makes a nested refusal findable.
      expect(
        outer.entries.map((entry) => entry.name),
        isNot(contains('page.md')),
      );
      final nested = parse(
        outer.read(entryOf(outer, 'Export-Part-1.zip'), maxBytes: megabyte),
        name: 'export.zip!Export-Part-1.zip',
      );
      expect(nested.entries.single.name, 'page.md');
      expect(
        nested.entries.single.source,
        'export.zip!Export-Part-1.zip!page.md',
      );

      expect(
        () => nested.read(nested.entries.single, maxBytes: megabyte),
        throwsA(
          isA<ZipArchiveFormatException>().having(
            (error) => error.source,
            'source',
            'export.zip!Export-Part-1.zip!page.md',
          ),
        ),
      );
    });
  });

  group('zipCrc32', () {
    test('matches the check value the specification publishes', () {
      // The standard CRC-32 of "123456789" is 0xCBF43926. A table built one bit off
      // would still round-trip against itself, so the answer is pinned to a value
      // nobody in this repository chose.
      expect(zipCrc32(utf8.encode('123456789')), 0xcbf43926);
      expect(zipCrc32(Uint8List(0)), 0);
    });
  });

  group('ZipFields', () {
    test('the offsets the reader indexes are the ones the format defines', () {
      // A wrong offset is not a policy disagreement, it is a corrupt read, so the
      // numbers are pinned rather than trusted: each record is laid out here in the
      // order the specification gives and indexed from that.
      final bytes = buildZip([
        ZipEntry.text('a.md', '# A'),
        ZipEntry.text('b.md', '# B', deflate: false),
      ]);
      final data = ByteData.sublistView(Uint8List.fromList(bytes));
      final end = bytes.length - ZipFields.endOfDirectoryLength;
      expect(
        data.getUint32(end, Endian.little),
        ZipFields.endOfDirectorySignature,
      );
      expect(
        data.getUint16(end + ZipFields.endEntryCountOffset, Endian.little),
        2,
      );

      final directoryStart = data.getUint32(
        end + ZipFields.endDirectoryStartOffset,
        Endian.little,
      );
      expect(
        data.getUint32(directoryStart, Endian.little),
        ZipFields.centralEntrySignature,
      );
      expect(
        data.getUint16(
          directoryStart + ZipFields.entryFlagsOffset,
          Endian.little,
        ),
        ZipFields.utf8NameFlag,
      );
      expect(
        data.getUint16(
          directoryStart + ZipFields.entryNameLengthOffset,
          Endian.little,
        ),
        'a.md'.length,
      );
      expect(
        utf8.decode(
          bytes.sublist(
            directoryStart + ZipFields.centralEntryLength,
            directoryStart + ZipFields.centralEntryLength + 'a.md'.length,
          ),
        ),
        'a.md',
      );

      final localStart = data.getUint32(
        directoryStart + ZipFields.entryLocalStartOffset,
        Endian.little,
      );
      expect(
        data.getUint32(localStart, Endian.little),
        ZipFields.localHeaderSignature,
      );
      expect(
        data.getUint16(localStart + ZipFields.localMethodOffset, Endian.little),
        ZipFields.methodDeflated,
      );
      expect(
        data.getUint16(
          localStart + ZipFields.localNameLengthOffset,
          Endian.little,
        ),
        'a.md'.length,
      );
      // The second record follows the first, and its local header says stored: the
      // layout is the same one the reader walks, so both agree.
      final second =
          directoryStart + ZipFields.centralEntryLength + 'a.md'.length;
      expect(
        data.getUint32(second, Endian.little),
        ZipFields.centralEntrySignature,
      );
      final secondLocal = data.getUint32(
        second + ZipFields.entryLocalStartOffset,
        Endian.little,
      );
      expect(
        data.getUint16(
          secondLocal + ZipFields.localMethodOffset,
          Endian.little,
        ),
        ZipFields.methodStored,
      );
      expect(
        data.getUint32(secondLocal, Endian.little),
        ZipFields.localHeaderSignature,
      );
    });
  });
}

Matcher _refused(ZipArchiveProblem problem) => isA<ZipArchiveFormatException>()
    .having((e) => e.problem, 'problem', problem);

/// One entry of [bytes], rewritten.
///
/// The fixtures this reader needs are archives that are *almost* right, and there is
/// no honest way to build those without editing bytes: a helper that only writes
/// valid files can test acceptance and nothing else. Every field that depends on the
/// patched one is recomputed, so a test fails for the field it means to break.
Uint8List _patch(
  List<int> bytes,
  String name, {
  int? flagsAnd,
  List<int>? nameBytes,
  int? nameLength,
  int? entryCommentLength,
  int? size,
  bool clearSignature = false,
}) {
  final out = Uint8List.fromList(bytes);
  final data = ByteData.sublistView(out);
  final end = out.length - ZipFields.endOfDirectoryLength;
  final directoryStart = data.getUint32(
    end + ZipFields.endDirectoryStartOffset,
    Endian.little,
  );
  for (final record in _records(data, directoryStart, end)) {
    if (_recordName(out, data, record) != name) continue;
    final localStart = data.getUint32(
      record + ZipFields.entryLocalStartOffset,
      Endian.little,
    );
    if (flagsAnd != null) {
      // The flags sit at offset 8 of a directory record and 6 of a local header, so
      // both are written: a reader that only fixed one would still see the other
      // claiming UTF-8.
      data.setUint16(
        record + ZipFields.entryFlagsOffset,
        data.getUint16(record + ZipFields.entryFlagsOffset, Endian.little) &
            flagsAnd,
        Endian.little,
      );
      data.setUint16(
        localStart + 6, // general-purpose flags, local header
        data.getUint16(localStart + 6, Endian.little) & flagsAnd,
        Endian.little,
      );
    }
    if (size != null) {
      data.setUint32(record + ZipFields.entrySizeOffset, size, Endian.little);
    }
    if (clearSignature) {
      data.setUint32(record, 0x08074b50, Endian.little);
    }
    if (entryCommentLength != null) {
      data.setUint16(
        record + ZipFields.entryCommentLengthOffset,
        entryCommentLength,
        Endian.little,
      );
    }
    // A name change moves the tail of the record and the offset of every later
    // entry, so only an equal-length rename is offered: enough for the encoding
    // tests, which are the ones that need to touch a name.
    if (nameLength != null) {
      // Only the declared length changes, which is exactly the kind of lie a
      // truncated or edited record carries: the name still ends where it ended, so
      // the claim that it runs 200 bytes is what has to be caught.
      data.setUint16(
        record + ZipFields.entryNameLengthOffset,
        nameLength,
        Endian.little,
      );
    }
    // A name change moves the tail of the record and the offset of every later
    // entry, so only an equal-length rename is offered: enough for the encoding
    // tests, which are the ones that need to touch a name.
    if (nameBytes != null) {
      expect(
        nameBytes.length,
        data.getUint16(record + ZipFields.entryNameLengthOffset, Endian.little),
        reason: 'patching a name keeps its length; the fixture says so',
      );
      out.setRange(
        record + ZipFields.centralEntryLength,
        record + ZipFields.centralEntryLength + nameBytes.length,
        nameBytes,
      );
      out.setRange(
        localStart + ZipFields.localHeaderLength,
        localStart + ZipFields.localHeaderLength + nameBytes.length,
        nameBytes,
      );
    }
    if (clearSignature) {
      // Nothing else in the file is worth asserting once the directory has no
      // records in it: the walk stops at this one.
      return out;
    }
    if (size != null) {
      // And the local header agrees with it, so the only lie left is the one this
      // fixture means to tell: what the entry claims about its content.
      data.setUint32(localStart + 22, size, Endian.little); // uncompressed size
    }
  }
  return out;
}

/// The central directory record starts of [bytes], walking from [directoryStart].
List<int> _records(ByteData data, int directoryStart, int end) {
  final starts = <int>[];
  var at = directoryStart;
  while (at + ZipFields.centralEntryLength <= end) {
    if (data.getUint32(at, Endian.little) != ZipFields.centralEntrySignature) {
      break;
    }
    starts.add(at);
    at =
        at +
        ZipFields.centralEntryLength +
        data.getUint16(at + ZipFields.entryNameLengthOffset, Endian.little) +
        data.getUint16(at + ZipFields.entryExtraLengthOffset, Endian.little) +
        data.getUint16(at + ZipFields.entryCommentLengthOffset, Endian.little);
  }
  return starts;
}

String _recordName(Uint8List out, ByteData data, int record) {
  final length = data.getUint16(
    record + ZipFields.entryNameLengthOffset,
    Endian.little,
  );
  return utf8.decode(
    out.sublist(
      record + ZipFields.centralEntryLength,
      record + ZipFields.centralEntryLength + length,
    ),
    allowMalformed: true,
  );
}

/// Rewrites one entry's method in both records, to stand in for a compression the
/// reader has no decoder for.
Uint8List _withMethod(List<int> bytes, String name, {required int method}) {
  final out = Uint8List.fromList(bytes);
  final data = ByteData.sublistView(out);
  final end = out.length - ZipFields.endOfDirectoryLength;
  final directoryStart = data.getUint32(
    end + ZipFields.endDirectoryStartOffset,
    Endian.little,
  );
  for (final record in _records(data, directoryStart, end)) {
    if (_recordName(out, data, record) != name) continue;
    data.setUint16(record + ZipFields.entryMethodOffset, method, Endian.little);
    final localStart = data.getUint32(
      record + ZipFields.entryLocalStartOffset,
      Endian.little,
    );
    data.setUint16(
      localStart + ZipFields.localMethodOffset,
      method,
      Endian.little,
    );
  }
  return out;
}

/// Sets bit 3 on the single entry and blanks the local header's numbers, which is
/// the shape a streamed writer leaves behind.
Uint8List _descriptorForm(List<int> bytes) {
  final out = Uint8List.fromList(bytes);
  final data = ByteData.sublistView(out);
  final end = out.length - ZipFields.endOfDirectoryLength;
  final directoryStart = data.getUint32(
    end + ZipFields.endDirectoryStartOffset,
    Endian.little,
  );
  final localStart = data.getUint32(
    directoryStart + ZipFields.entryLocalStartOffset,
    Endian.little,
  );
  data.setUint16(
    localStart + 6, // general-purpose flags, local header
    data.getUint16(localStart + 6, Endian.little) |
        ZipFields.dataDescriptorFlag,
    Endian.little,
  );
  data.setUint32(localStart + 14, 0, Endian.little); // crc-32
  data.setUint32(localStart + 18, 0, Endian.little); // compressed size
  data.setUint32(localStart + 22, 0, Endian.little); // uncompressed size
  return out;
}

/// Moves an entry's record to a local header that is not one, which is what a
/// half-written or hand-edited archive looks like.
Uint8List _brokenLocalHeader(List<int> bytes, {int offset = 0}) {
  final out = Uint8List.fromList(bytes);
  final data = ByteData.sublistView(out);
  final end = out.length - ZipFields.endOfDirectoryLength;
  final directoryStart = data.getUint32(
    end + ZipFields.endDirectoryStartOffset,
    Endian.little,
  );
  data.setUint32(
    directoryStart + ZipFields.entryLocalStartOffset,
    directoryStart - 4 + offset,
    Endian.little,
  );
  return out;
}
