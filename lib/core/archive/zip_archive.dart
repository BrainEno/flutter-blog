import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import 'package:belog/core/archive/zip_format.dart';

/// Why an archive was refused.
///
/// Three answers, because a caller has three different things to say back: a file
/// that is not a well-formed archive is broken and needs no further explanation; a
/// file with more content than the caller decided to hold is a limit the caller
/// owns; and a file with more records than the caller agreed to walk is the same
/// kind of decision. Which field disagreed with which is carried in
/// [ZipArchiveFormatException.detail] for the log and never for the screen, because
/// nobody chooses a file by its offsets.
enum ZipArchiveProblem { malformed, tooLarge, tooManyEntries }

/// An archive, or one entry of it, that this reader refused.
final class ZipArchiveFormatException implements Exception {
  const ZipArchiveFormatException(
    this.problem,
    this.detail, {
    this.source = '',
  });

  final ZipArchiveProblem problem;

  /// Which record or field disagreed with which, for diagnostics.
  final String detail;

  /// What to name alongside the reason: the archive's own label when the whole file
  /// is at fault, or `export.zip!inner/page.md` when it is one entry. A caller
  /// cannot say which file a nested part came from unless the path carries it, and
  /// an author told「不是有效的 ZIP 文件」about the file they picked needs the name
  /// of the thing that is not valid.
  final String source;

  @override
  String toString() =>
      'ZipArchiveFormatException(${problem.name}: $detail'
      '${source.isEmpty ? '' : ' [$source]'})';
}

/// One file inside an archive, as its central directory record describes it.
///
/// A value record and nothing more: it holds the numbers, not the bytes, because a
/// record read from one file cannot be asked for content from another. [name] is a
/// path and never a destination - it is not joined onto a directory, not created,
/// and not used to decide what to read from the filesystem.
final class ZipArchiveEntry {
  const ZipArchiveEntry._({
    required this.name,
    required this.size,
    required this.compressedSize,
    required this.crc32,
    required this.method,
    required this.encrypted,
    required int localStart,
    required int directoryStart,
    required this.source,
  }) : _localStart = localStart,
       _directoryStart = directoryStart;

  /// Path inside the archive, with the slashes the writer used.
  final String name;

  /// The uncompressed length the record declares.
  final int size;

  /// The compressed length the record declares.
  final int compressedSize;

  /// The CRC-32 the record declares for the uncompressed bytes.
  final int crc32;

  /// The compression method the record declares.
  final int method;

  /// General-purpose bit 0: the payload is not the content.
  final bool encrypted;

  /// Where this entry's local header is declared to start, and where the directory
  /// starts - which is as far into the file as any entry's data may reach. Both are
  /// the record's claims, not facts about these bytes, so they are re-checked at
  /// [ZipArchive.read] instead of trusted here.
  final int _localStart;
  final int _directoryStart;

  /// `export.zip!inner/page.md`, so a refusal names something an author can find.
  final String source;

  /// Whether the method is one that can be turned into bytes here.
  bool get supported =>
      method == ZipFields.methodStored || method == ZipFields.methodDeflated;

  /// Whether the record carries ZIP64 placeholders instead of real numbers.
  ///
  /// The values live in an extra field this reader does not consult, and an archive
  /// that needs one is far past what any import here holds, so the answer is to
  /// refuse it rather than to trust a length of 4294967295.
  bool get zip64 =>
      size == ZipFields.zip64Marker32 ||
      compressedSize == ZipFields.zip64Marker32 ||
      _localStart == ZipFields.zip64Marker32;

  /// Whether content could come back at all, checked without touching the bytes.
  ///
  /// A caller that filters on this skips an unusable file instead of catching a
  /// refusal of it, which is how an archive of mixed content stays importable.
  bool get readable => !encrypted && !zip64 && supported;

  @override
  String toString() => 'ZipArchiveEntry($name, $size bytes)';
}

/// A ZIP archive whose directory has been located and walked.
///
/// Reading an archive a stranger wrote is where a hostile file meets the app, and
/// these are the rules `notion_zip.dart` was written to hold, gathered here so every
/// source holds them once:
///
/// * the file ends in a complete end record - a download that stopped half-way is
///   refused rather than read as a smaller archive;
/// * the directory is where the end record says it is, and runs exactly to it;
/// * split and multi-disk archives are refused, because their other disks are not
///   in hand;
/// * ZIP64 in the end record is refused, because its real numbers live in a record
///   this reader does not go looking for;
/// * at most `maxEntries` records are walked;
/// * every record is complete, inside the directory, and its name decodes.
///
/// What an *entry* has to satisfy to yield content is decided by [read], not while
/// the directory is walked. That ordering is the whole point of the split: an archive
/// can carry a thousand files this caller has no use for, and one broken one among
/// them - a stray `.DS_Store`, a macOS resource fork, a file some tool left with a
/// bad offset - should not cost the author the content that did arrive intact.
/// Refusing the archive for it would be the worse failure.
///
/// Also deliberately not decided here: which entries matter, what their names mean,
/// and how much content a source may hold in total. The callers disagree about all
/// three - Notion wants Markdown, CSV and the images its pages reference, while an
/// OPC package wants its parts by exact name and treats the rest as noise.
final class ZipArchive {
  const ZipArchive._(this._bytes, this.entries, this.name);

  final Uint8List _bytes;

  /// The entries, in archive order: the order the writer put them in.
  final List<ZipArchiveEntry> entries;

  /// The label the caller gave the file, echoed into every entry's source.
  final String name;

  /// Walks [bytes] as an archive.
  ///
  /// [maxEntries] is the caller's tolerance rather than a format fact: a directory
  /// of two million entries costs nothing to write and everything to walk, so
  /// whoever has to wait decides how many are too many. [name] labels the file in
  /// every refusal, because a message that says "invalid archive" without naming
  /// the file is nothing an author can act on.
  static ZipArchive parse(
    Uint8List bytes, {
    required int maxEntries,
    String name = '',
  }) {
    final data = ByteData.sublistView(bytes);
    int u16(int at) => data.getUint16(at, Endian.little);
    int u32(int at) => data.getUint32(at, Endian.little);

    final end = _findEndRecord(bytes, name);
    final count = u16(end + ZipFields.endEntryCountOffset);
    final directorySize = u32(end + ZipFields.endDirectorySizeOffset);
    final directoryStart = u32(end + ZipFields.endDirectoryStartOffset);
    if (u16(end + ZipFields.endDiskOffset) != 0 ||
        u16(end + ZipFields.endDiskWithDirectoryOffset) != 0 ||
        u16(end + ZipFields.endEntriesOnDiskOffset) != count) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'the end record points at a disk this reader does not hold',
        source: name,
      );
    }
    if (count == ZipFields.zip64Marker16 ||
        directorySize == ZipFields.zip64Marker32 ||
        directoryStart == ZipFields.zip64Marker32) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'ZIP64 keeps its real numbers outside the records read here',
        source: name,
      );
    }
    if (directoryStart + directorySize != end) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'the directory does not run from ${_hex(directoryStart)} '
        '(${_hex(directorySize)} bytes) to the end record at ${_hex(end)}',
        source: name,
      );
    }
    if (count > maxEntries) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.tooManyEntries,
        '$count entries, above the $maxEntries this caller will walk',
        source: name,
      );
    }

    final entries = <ZipArchiveEntry>[];
    var at = directoryStart;
    for (var index = 0; index < count; index++) {
      if (at + ZipFields.centralEntryLength > end) {
        throw ZipArchiveFormatException(
          ZipArchiveProblem.malformed,
          'entry $index runs past the directory',
          source: name,
        );
      }
      if (u32(at) != ZipFields.centralEntrySignature) {
        throw ZipArchiveFormatException(
          ZipArchiveProblem.malformed,
          'entry $index does not start with a directory signature',
          source: name,
        );
      }
      final nameLength = u16(at + ZipFields.entryNameLengthOffset);
      final nameStart = at + ZipFields.centralEntryLength;
      if (nameStart + nameLength > end) {
        throw ZipArchiveFormatException(
          ZipArchiveProblem.malformed,
          'entry $index names a path that runs past the directory',
          source: name,
        );
      }
      final flags = u16(at + ZipFields.entryFlagsOffset);
      final rawName = bytes.sublist(nameStart, nameStart + nameLength);
      final path = flags & ZipFields.utf8NameFlag != 0
          ? utf8.decode(rawName, allowMalformed: true)
          : _decodeLegacyName(rawName);
      final next =
          nameStart +
          nameLength +
          u16(at + ZipFields.entryExtraLengthOffset) +
          u16(at + ZipFields.entryCommentLengthOffset);
      if (next > end) {
        throw ZipArchiveFormatException(
          ZipArchiveProblem.malformed,
          'entry $index overruns the directory',
          source: name,
        );
      }

      entries.add(
        ZipArchiveEntry._(
          name: path,
          size: u32(at + ZipFields.entrySizeOffset),
          compressedSize: u32(at + ZipFields.entryCompressedSizeOffset),
          crc32: u32(at + ZipFields.entryCrcOffset),
          method: u16(at + ZipFields.entryMethodOffset),
          encrypted: flags & ZipFields.encryptedFlag != 0,
          localStart: u32(at + ZipFields.entryLocalStartOffset),
          directoryStart: directoryStart,
          source: name.isEmpty ? path : '$name!$path',
        ),
      );
      at = next;
    }
    return ZipArchive._(bytes, entries, name);
  }

  /// The bytes of [entry], never more than [maxBytes] of them.
  ///
  /// [entry] has to be one this archive listed: its offsets index these bytes.
  ///
  /// Four things have to agree before content is returned: the entry is one that
  /// can be decoded, its local header is a second statement that matches the
  /// directory's, the data it points at lies inside the file ahead of the
  /// directory, and what comes out is the declared length with the declared CRC-32.
  /// The cap is enforced while inflating rather than after, because an entry whose
  /// record claims a small size and whose stream expands without end should stop at
  /// the limit rather than at the memory it would have needed.
  ///
  /// A ZIP entry may carry bit 3 - "the sizes are in a data descriptor after the
  /// data" - and this reader accepts it, because the descriptor only replaces the
  /// numbers in the *local* header. The central directory still states them, and
  /// this reads the directory.
  Uint8List read(ZipArchiveEntry entry, {required int maxBytes}) {
    if (!entry.readable) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        entry.encrypted
            ? 'the entry is encrypted and this app has no password to try'
            : entry.zip64
            ? 'the entry carries ZIP64 placeholders'
            : 'compression method ${entry.method} is neither stored nor '
                  'deflated',
        source: entry.source,
      );
    }
    final dataStart = _dataStartOf(entry);
    final raw = Uint8List.sublistView(
      _bytes,
      dataStart,
      dataStart + entry.compressedSize,
    );
    final content = entry.method == ZipFields.methodDeflated
        ? _inflate(raw, maxBytes, entry.source)
        : _stored(raw, maxBytes, entry.source);
    if (content.length != entry.size) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'the entry declares ${entry.size} bytes and holds ${content.length}',
        source: entry.source,
      );
    }
    final actual = zipCrc32(content);
    if (actual != entry.crc32) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'the entry declares crc-32 ${_hex(entry.crc32)} and its bytes hash to '
        '${_hex(actual)}',
        source: entry.source,
      );
    }
    return content;
  }

  /// The local header is an independent statement about the same entry, so it is
  /// checked against the record being read: no signature there, a method that
  /// disagrees, or data reaching into the directory means the two halves of the
  /// file cannot both be true.
  int _dataStartOf(ZipArchiveEntry entry) {
    final data = ByteData.sublistView(_bytes);
    final local = entry._localStart;
    if (local + ZipFields.localHeaderLength > entry._directoryStart ||
        data.getUint32(local, Endian.little) !=
            ZipFields.localHeaderSignature) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'points at ${_hex(local)}, which is not a local header',
        source: entry.source,
      );
    }
    if (data.getUint16(local + ZipFields.localMethodOffset, Endian.little) !=
        entry.method) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'its local header names a different compression method',
        source: entry.source,
      );
    }
    final start =
        local +
        ZipFields.localHeaderLength +
        data.getUint16(local + ZipFields.localNameLengthOffset, Endian.little) +
        data.getUint16(local + ZipFields.localExtraLengthOffset, Endian.little);
    if (start + entry.compressedSize > entry._directoryStart ||
        start + entry.compressedSize > _bytes.length) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'holds ${_hex(entry.compressedSize)} bytes that do not fit before the '
        'directory',
        source: entry.source,
      );
    }
    return start;
  }

  /// Finds the end record, requiring that its comment runs to the last byte.
  ///
  /// A signature found earlier than that is either content that happens to start
  /// with those four bytes or an archive somebody appended to, and neither is a
  /// thing to read entries out of. Scanning back from where the shortest legal
  /// record ends means the first hit is the only honest one.
  static int _findEndRecord(Uint8List bytes, String name) {
    if (bytes.length < ZipFields.endOfDirectoryLength) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.malformed,
        'too short to hold an end record',
        source: name,
      );
    }
    final data = ByteData.sublistView(bytes);
    final lowest =
        bytes.length -
        ZipFields.endOfDirectoryLength -
        ZipFields.maxCommentLength;
    for (
      var p = bytes.length - ZipFields.endOfDirectoryLength;
      p >= 0 && p >= lowest;
      p--
    ) {
      if (data.getUint32(p, Endian.little) !=
          ZipFields.endOfDirectorySignature) {
        continue;
      }
      final comment = data.getUint16(
        p + ZipFields.endCommentLengthOffset,
        Endian.little,
      );
      if (p + ZipFields.endOfDirectoryLength + comment == bytes.length) {
        return p;
      }
    }
    throw ZipArchiveFormatException(
      ZipArchiveProblem.malformed,
      'no end record whose comment ends the file',
      source: name,
    );
  }
}

/// Names written without the UTF-8 flag. A writer that sets no flag is usually
/// writing UTF-8 anyway, so try that strictly and fall back to Latin-1 rather than
/// refusing a file that is only mislabelled.
String _decodeLegacyName(List<int> raw) {
  try {
    return utf8.decode(raw);
  } on FormatException {
    return latin1.decode(raw);
  }
}

Uint8List _stored(List<int> raw, int maxBytes, String source) {
  if (raw.length > maxBytes) {
    throw ZipArchiveFormatException(
      ZipArchiveProblem.tooLarge,
      'the entry holds ${raw.length} bytes above the $maxBytes allowed here',
      source: source,
    );
  }
  return Uint8List.fromList(raw);
}

/// Raw DEFLATE, fed in pieces and stopped as soon as the output passes [maxBytes].
Uint8List _inflate(Uint8List input, int maxBytes, String source) {
  final sink = _CappedSink(maxBytes, source);
  final conversion = ZLibDecoder(raw: true).startChunkedConversion(sink);
  try {
    for (var offset = 0; offset < input.length; offset += _chunk) {
      final stop = offset + _chunk < input.length
          ? offset + _chunk
          : input.length;
      conversion.add(Uint8List.sublistView(input, offset, stop));
    }
    conversion.close();
  } on ZipArchiveFormatException {
    rethrow;
  } catch (_) {
    throw ZipArchiveFormatException(
      ZipArchiveProblem.malformed,
      'the deflate stream is not one',
      source: source,
    );
  }
  return sink.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.limit, this.source);

  final int limit;
  final String source;
  final _bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (_bytes.length + chunk.length > limit) {
      throw ZipArchiveFormatException(
        ZipArchiveProblem.tooLarge,
        'inflated past the $limit bytes allowed here',
        source: source,
      );
    }
    _bytes.add(chunk);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _bytes.takeBytes();
}

const int _chunk = 64 * 1024;

String _hex(int value) => '0x${value.toRadixString(16)}';
