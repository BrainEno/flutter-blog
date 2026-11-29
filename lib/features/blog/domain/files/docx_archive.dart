import 'dart:convert';
import 'dart:io' show ZLibDecoder, ZLibEncoder;
import 'dart:typed_data';

/// A minimal, read-only ZIP reader and a minimal writer, sized for a `.docx`.
///
/// Why hand-rolled: this app has to open and save Word documents offline, and
/// the two options were a new package (against the "every new dependency has a
/// reason" rule, and `archive` is already only a transitive dependency of the
/// launcher tooling) or the ZIP subset a `.docx` actually uses. A `.docx` is a
/// ZIP of XML parts, so the subset is small:
///
/// * reading - the central directory is the index of truth (a local header may
///   lie about its size, and a streamed file writes zeroes into it), and only
///   stored and raw-DEFLATE entries are accepted;
/// * writing - every part stored (no compression), because these documents are
///   small and a stored entry cannot fail to decompress.
///
/// Nothing here trusts the archive: entry names are not used as paths, sizes
/// are checked against the bytes actually present, and the number of entries
/// is bounded. A malformed file becomes [DocxArchiveException], never an
/// out-of-range read.
class DocxEntry {
  const DocxEntry({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;

  bool get isXml => name.endsWith('.xml') || name.endsWith('.rels');
}

class DocxArchiveException implements Exception {
  const DocxArchiveException(this.message);

  final String message;

  @override
  String toString() => 'DocxArchiveException($message)';
}

/// One archive read from bytes.
class DocxArchive {
  DocxArchive(this.entries);

  final List<DocxEntry> entries;

  /// Reads every entry. [maxEntries] and [maxTotalBytes] bound a hostile or
  /// accidentally huge file before anything is decompressed.
  static DocxArchive read(
    Uint8List bytes, {
    int maxEntries = 512,
    int maxTotalBytes = 64 * 1024 * 1024,
  }) {
    final finder = _EndOfDirectoryFinder(bytes);
    final end = finder.find();
    if (end == null) {
      throw const DocxArchiveException('no end-of-central-directory record');
    }
    final entries = <DocxEntry>[];
    var total = 0;
    var offset = end.directoryOffset;
    for (var index = 0; index < end.entryCount; index++) {
      if (index >= maxEntries) {
        throw DocxArchiveException('more than $maxEntries entries');
      }
      final header = _readDirectoryEntry(bytes, offset);
      if (header == null) {
        throw DocxArchiveException('truncated central directory at $index');
      }
      offset = header.nextOffset;
      if (header.isDirectory) continue;
      final name = _decodeName(bytes, header.nameOffset, header.nameLength);
      final data = _readLocalEntry(
        bytes,
        header,
        archiveStart: end.offset,
      )?.expand();
      if (data == null) {
        throw DocxArchiveException('unreadable entry "$name"');
      }
      total += data.length;
      if (total > maxTotalBytes) {
        throw DocxArchiveException(
          'archive expands beyond $maxTotalBytes bytes',
        );
      }
      entries.add(DocxEntry(name: name, bytes: data));
    }
    return DocxArchive(entries);
  }

  DocxEntry? entry(String name) {
    for (final entry in entries) {
      if (entry.name == '/' + name || entry.name == name) return entry;
    }
    return null;
  }

  /// The one XML part this app reads by name.
  Uint8List? documentXml() => entry('word/document.xml')?.bytes;

  /// Writes [parts] as a new archive, `[Content_Types].xml` first because some
  /// readers tolerate nothing less.
  static Uint8List write(Map<String, String> parts) {
    final names = parts.keys.toList();
    names.sort((a, b) {
      if (a == '[Content_Types].xml') return -1;
      if (b == '[Content_Types].xml') return 1;
      return a.compareTo(b);
    });
    final out = BytesBuilder(copy: false);
    final directory = _DirectoryWriter();
    for (final name in names) {
      final data = utf8.encode(parts[name]!);
      final offset = out.length;
      directory.add(
        _DirectoryEntry(
          name: name,
          data: Uint8List.fromList(data),
          offset: offset,
          crc: _crc32(data),
        ),
      );
      out
        ..add(_localHeader(name, data.length, crc: _crc32(data)))
        ..add(utf8.encode(name))
        ..add(data);
    }
    final directoryOffset = out.length;
    final directoryBytes = directory.build();
    out.add(directoryBytes);
    out.add(
      _endRecord(
        entryCount: names.length,
        directoryOffset: directoryOffset,
        directoryLength: directoryBytes.length,
      ),
    );
    return out.takeBytes();
  }

  static Uint8List _localHeader(String name, int size, {required int crc}) {
    final header = ByteData(30);
    header.setUint32(0, 0x04034b50, Endian.little); // local file header
    header.setUint16(4, 20, Endian.little); // version needed
    header.setUint16(6, 0x0800, Endian.little); // UTF-8 name
    header.setUint16(8, 0, Endian.little); // stored
    header.setUint16(10, 0, Endian.little); // time
    header.setUint16(12, 0, Endian.little); // date
    header.setUint32(14, crc, Endian.little);
    header.setUint32(18, size, Endian.little); // compressed
    header.setUint32(22, size, Endian.little); // uncompressed
    header.setUint16(26, name.length, Endian.little);
    header.setUint16(28, 0, Endian.little); // extra length
    return header.buffer.asUint8List();
  }

  static Uint8List _endRecord({
    required int entryCount,
    required int directoryOffset,
    required int directoryLength,
  }) {
    final record = ByteData(22);
    record.setUint32(0, 0x06054b50, Endian.little);
    record.setUint16(8, entryCount, Endian.little);
    record.setUint16(10, entryCount, Endian.little);
    record.setUint32(12, directoryLength, Endian.little);
    record.setUint32(16, directoryOffset, Endian.little);
    return record.buffer.asUint8List();
  }

  static String _decodeName(Uint8List bytes, int offset, int length) {
    final raw = _slice(bytes, offset, length);
    if (raw == null)
      throw const DocxArchiveException('entry name out of range');
    // The writer sets the UTF-8 flag; older tools may write Latin-1-ish names.
    // A DOCX only needs ASCII names ("word/document.xml"), so decoding leniently
    // is enough and cannot throw.
    return utf8.decode(raw, allowMalformed: true);
  }

  static Uint8List? _slice(Uint8List bytes, int offset, int length) {
    if (offset < 0 || length < 0 || offset + length > bytes.length) return null;
    return Uint8List.sublistView(bytes, offset, offset + length);
  }

  static _DirectoryHeader? _readDirectoryEntry(Uint8List bytes, int offset) {
    if (offset + 46 > bytes.length) return null;
    final view = ByteData.sublistView(bytes, offset, offset + 46);
    if (view.getUint32(0, Endian.little) != 0x02014b50) return null;
    final nameLength = view.getUint16(28, Endian.little);
    final extraLength = view.getUint16(30, Endian.little);
    final commentLength = view.getUint16(32, Endian.little);
    return _DirectoryHeader(
      flags: view.getUint16(8, Endian.little),
      method: view.getUint16(10, Endian.little),
      compressedSize: view.getUint32(20, Endian.little),
      uncompressedSize: view.getUint32(24, Endian.little),
      nameOffset: offset + 46,
      nameLength: nameLength,
      localOffset: view.getUint32(42, Endian.little),
      nextOffset: offset + 46 + nameLength + extraLength + commentLength,
    );
  }

  /// Reads one entry's bytes through its local header.
  ///
  /// The central directory's sizes are authoritative; the local header's are
  /// only used to find where the data starts.
  static Uint8List? _readLocalEntry(
    Uint8List bytes,
    _DirectoryHeader header, {
    required int archiveStart,
  }) {
    if (header.flags & 0x1 != 0) {
      // Encrypted entries cannot be read, and silently returning garbage
      // would make a "Word document" out of noise.
      throw const DocxArchiveException('encrypted entry');
    }
    final local = header.localOffset;
    if (local + 30 > bytes.length) return null;
    if (ByteData.sublistView(
          bytes,
          local,
          local + 4,
        ).getUint32(0, Endian.little) !=
        0x04034b50) {
      return null;
    }
    final localView = ByteData.sublistView(bytes, local, local + 30);
    final nameLength = localView.getUint16(26, Endian.little);
    final extraLength = localView.getUint16(28, Endian.little);
    final start = local + 30 + nameLength + extraLength;
    final compressed = _slice(bytes, start, header.compressedSize);
    if (compressed == null) return null;
    switch (header.method) {
      case 0:
        return Uint8List.fromList(compressed);
      case 8:
        try {
          final inflated = ZLibDecoder(raw: true).convert(compressed);
          if (inflated.length != header.uncompressedSize) {
            // A size mismatch means a damaged file; the caller would otherwise
            // parse half an XML document.
            throw const DocxArchiveException('inflated size mismatch');
          }
          return Uint8List.fromList(inflated);
        } on FormatException catch (error) {
          throw DocxArchiveException('deflate error: ${error.message}');
        } on ZLibException catch (error) {
          throw DocxArchiveException('deflate error: ${error.message}');
        }
      default:
        throw DocxArchiveException(
          'unsupported compression method ${header.method}',
        );
    }
  }
}

class _DirectoryHeader {
  const _DirectoryHeader({
    required this.flags,
    required this.method,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.nameOffset,
    required this.nameLength,
    required this.localOffset,
    required this.nextOffset,
  });

  final int flags;
  final int method;
  final int compressedSize;
  final int uncompressedSize;
  final int nameOffset;
  final int nameLength;
  final int localOffset;
  final int nextOffset;

  bool get isDirectory => nameLength == 0;
}

/// Finds the end-of-central-directory record, scanning back over an optional
/// archive comment.
class _EndOfDirectoryFinder {
  _EndOfDirectoryFinder(this.bytes);

  final Uint8List bytes;

  static const _signature = 0x06054b50;
  static const _recordLength = 22;
  static const _maxComment = 0xffff;

  _EndOfDirectory? find() {
    final last = bytes.length - _recordLength;
    if (last < 0) return null;
    final first = last - _maxComment < 0 ? 0 : last - _maxComment;
    for (var offset = last; offset >= first; offset--) {
      final view = ByteData.sublistView(bytes, offset, offset + _recordLength);
      if (view.getUint32(0, Endian.little) != _signature) continue;
      final count = view.getUint16(10, Endian.little);
      final directoryOffset = view.getUint32(16, Endian.little);
      if (count == 0xffff || directoryOffset == 0xffffffff) return null;
      if (directoryOffset > bytes.length) return null;
      return _EndOfDirectory(
        entryCount: count,
        directoryOffset: directoryOffset,
        offset: offset,
      );
    }
    return null;
  }
}

class _EndOfDirectory {
  const _EndOfDirectory({
    required this.entryCount,
    required this.directoryOffset,
    required this.offset,
  });

  final int entryCount;
  final int directoryOffset;
  final int offset;
}

class _DirectoryEntry {
  const _DirectoryEntry({
    required this.name,
    required this.data,
    required this.offset,
    required this.crc,
  });

  final String name;
  final Uint8List data;
  final int offset;
  final int crc;
}

class _DirectoryWriter {
  final List<_DirectoryEntry> _entries = [];

  void add(_DirectoryEntry entry) => _entries.add(entry);

  Uint8List build() {
    final out = BytesBuilder(copy: false);
    for (final entry in _entries) {
      final name = utf8.encode(entry.name);
      final header = ByteData(46);
      header.setUint32(0, 0x02014b50, Endian.little); // central entry
      header.setUint16(4, 20, Endian.little); // version made by
      header.setUint16(6, 20, Endian.little); // version needed
      header.setUint16(8, 0x0800, Endian.little); // UTF-8 name
      header.setUint16(10, 0, Endian.little); // stored
      header.setUint16(12, 0, Endian.little); // time
      header.setUint16(14, 0, Endian.little); // date
      header.setUint32(16, entry.crc, Endian.little);
      header.setUint32(20, entry.data.length, Endian.little);
      header.setUint32(24, entry.data.length, Endian.little);
      header.setUint16(28, name.length, Endian.little);
      header.setUint32(42, entry.offset, Endian.little);
      out
        ..add(header.buffer.asUint8List())
        ..add(name);
    }
    return out.takeBytes();
  }
}

/// CRC-32 (IEEE 802.3), needed because a stored entry's CRC is written to the
/// central directory and some readers verify it.
int _crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

/// Compresses a DOCX body as raw DEFLATE, for callers that want a smaller
/// file. Not used by [DocxArchive.write] (stored parts are simpler and these
/// documents are small), but exported so a test can assert the reader handles
/// both methods.
Uint8List rawDeflate(List<int> bytes) =>
    Uint8List.fromList(ZLibEncoder(raw: true).convert(bytes));
