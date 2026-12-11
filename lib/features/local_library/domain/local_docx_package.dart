import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

/// Writing an Open Packaging Convention (OPC) container: what a `.docx` is.
///
/// An OPC package is an ordinary ZIP holding a fixed set of parts, and the one
/// a word processor reads first is `[Content_Types].xml`. This file knows how to
/// *write* that container and nothing about documents, so the Word-specific
/// mapping lives in `local_docx_document.dart` beside it.
///
/// Why hand-rolled rather than a package: the tree already speaks ZIP twice over
/// - `notion_zip.dart` reads one, and `package:archive` sits in the lock file as
/// `image`'s dependency. Neither is used here because **writing** a container
/// whose entries are all known before the first byte is written is a hundred
/// lines with no untrusted input in sight, while declaring `package:archive`
/// would make it the app's dependency for a job `dart:io` already covers (raw
/// deflate is in the standard library). And `notion_zip.dart` exists precisely
/// because a ZIP a stranger wrote cannot be trusted - which is the other half of
/// this format, and the half this file does not do.
/// See `docs/adr/0015-writing-a-word-document-and-refusing-to-read-it.md`.
///
/// What the writer guarantees, in the order a consumer notices it:
///
/// * local header, central directory record and end record agree on every name,
///   size, offset and CRC-32;
/// * entry names are UTF-8 and flagged as such (general-purpose bit 11);
/// * `[Content_Types].xml` is written first, as the ECMA-376 examples order a
///   package and as some readers assume;
/// * nothing is streamed, so sizes are known up front and **data descriptors are
///   never needed**: a reader that consults only the central directory sees
///   complete numbers for every entry.
class LocalDocxPart {
  const LocalDocxPart({required this.name, required this.text});

  /// The part's path inside the package, always with forward slashes.
  final String name;

  /// Its XML, with no BOM: the declaration says UTF-8 and that is what is
  /// written.
  final String text;
}

/// Serializes [parts] into the bytes of an OPC package.
Uint8List buildLocalDocxPackage(
  List<LocalDocxPart> parts, {
  required DateTime modified,
}) {
  final ordered = _contentTypesFirst(parts);
  var cursor = 0;
  final entries = <_Packed>[];
  for (final part in ordered) {
    final entry = _Packed.entry(part);
    entries.add(entry.atOffset(cursor));
    cursor += _localHeaderLength + entry.nameBytes.length + entry.packed.length;
  }

  final sink = BytesBuilder(copy: false);
  final directory = BytesBuilder(copy: false);
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final name = entry.nameBytes;
    sink.add(_u32(_localHeaderSignature));
    sink.add(_u16(_versionNeeded));
    sink.add(_u16(_utf8NameFlag));
    sink.add(_u16(entry.method));
    sink.add(_u16(_dosTime(modified)));
    sink.add(_u16(_dosDate(modified)));
    sink.add(_u32(entry.crc));
    sink.add(_u32(entry.packed.length));
    sink.add(_u32(entry.raw.length));
    sink.add(_u16(name.length));
    // No local extra field: nothing this writer stores needs one, and an entry
    // whose local and central extra fields differ is how a hand-edited package
    // starts.
    sink.add(_u16(0));
    sink.add(name);
    sink.add(entry.packed);

    directory.add(_u32(_centralEntrySignature));
    directory.add(_u16(_versionMadeBy));
    directory.add(_u16(_versionNeeded));
    directory.add(_u16(_utf8NameFlag));
    directory.add(_u16(entry.method));
    directory.add(_u16(_dosTime(modified)));
    directory.add(_u16(_dosDate(modified)));
    directory.add(_u32(entry.crc));
    directory.add(_u32(entry.packed.length));
    directory.add(_u32(entry.raw.length));
    directory.add(_u16(name.length));
    directory.add(_u16(0)); // extra field length
    directory.add(_u16(0)); // file comment length
    directory.add(_u16(0)); // disk number start
    directory.add(_u16(0)); // internal attributes
    directory.add(_u32(_archiveAttribute)); // external attributes
    directory.add(_u32(entry.offset));
    directory.add(name);
  }

  final directoryBytes = directory.takeBytes();
  final directoryStart = sink.length;
  sink.add(directoryBytes);

  sink.add(_u32(_endOfDirectorySignature));
  sink.add(_u16(0)); // this disk
  sink.add(_u16(0)); // disk the directory starts on
  sink.add(_u16(entries.length));
  sink.add(_u16(entries.length));
  sink.add(_u32(directoryBytes.length));
  sink.add(_u32(directoryStart));
  sink.add(_u16(0)); // no archive comment
  return sink.toBytes();
}

/// Whether these bytes are a Word document, judged by what the file holds rather
/// than by the name the author gave it.
///
/// Deliberately shallow: the ZIP signature, then the name of the part a Word
/// document always has. That is enough to answer "this is a Word file, and this
/// build cannot read one" instead of handing the bytes to a text decoder - which
/// is the failure this exists to prevent. It claims nothing about the package
/// being valid, because nothing here unpacks it: an unreadable archive that
/// merely mentions those bytes in its first kilobytes gets the same sentence,
/// and the sentence stays true.
bool looksLikeLocalDocx(List<int> bytes) {
  if (bytes.length < 4) return false;
  if (_le32(bytes) != _localHeaderSignature) return false;
  final window = bytes.take(_sniffWindow);
  final printable = StringBuffer();
  for (final byte in window) {
    final visible = byte >= 0x20 && byte <= 0x7e;
    printable.write(visible ? String.fromCharCode(byte) : ' ');
  }
  final text = printable.toString();
  return text.contains(_documentPartName) || text.contains(_contentTypesName);
}

/// How far [looksLikeLocalDocx] reads. A package written by Word lists its parts
/// at the front, so a small document's central directory is inside this window
/// too; the number only bounds how much of a stranger's file is looked at.
const int _sniffWindow = 8 * 1024;

/// The part every Word document has, and the name a `.docx` is recognized by.
const String _documentPartName = 'word/document.xml';

const String _contentTypesName = '[Content_Types].xml';

const int _localHeaderSignature = 0x04034b50;
const int _centralEntrySignature = 0x02014b50;
const int _endOfDirectorySignature = 0x06054b50;
const int _versionNeeded = 20;
const int _versionMadeBy = 20;
const int _utf8NameFlag = 0x0800;
const int _archiveAttribute = 0x20;
const int _methodStored = 0;
const int _methodDeflated = 8;
const int _localHeaderLength = 30;

/// One entry, ready to be written twice: once as data, once as a directory row.
class _Packed {
  _Packed._({
    required this.nameBytes,
    required this.raw,
    required this.packed,
    required this.method,
    required this.crc,
    required this.offset,
  });

  factory _Packed.entry(LocalDocxPart part) {
    final raw = Uint8List.fromList(utf8.encode(part.text));
    final deflated = _deflate(raw);
    // `_deflate` answers with the input itself when packing would not be
    // smaller, which is also the entry a reader has least work to do with.
    final stored = identical(deflated, raw);
    return _Packed._(
      nameBytes: Uint8List.fromList(utf8.encode(part.name)),
      raw: raw,
      packed: stored ? raw : Uint8List.fromList(deflated),
      method: stored ? _methodStored : _methodDeflated,
      crc: _crc32(raw),
      offset: 0,
    );
  }

  /// The same entry, knowing where its local header will start.
  _Packed atOffset(int value) => _Packed._(
    nameBytes: nameBytes,
    raw: raw,
    packed: packed,
    method: method,
    crc: crc,
    offset: value,
  );

  final Uint8List nameBytes;
  final Uint8List raw;
  final Uint8List packed;
  final int method;
  final int crc;
  final int offset;
}

/// Deflate, without the zlib wrapper a ZIP entry does not want.
///
/// Compression is an optimization here, never a requirement: an entry stored in
/// full is still a correct package, while a thrown exception would be a library
/// that could not be exported at all.
List<int> _deflate(Uint8List raw) {
  try {
    final packed = const ZLibCodec(level: 6, raw: true).encode(raw);
    return packed.length >= raw.length ? raw : packed;
  } catch (_) {
    return raw;
  }
}

/// Places `[Content_Types].xml` first and keeps everything else in the order it
/// was given, so the caller's list stays the readable one.
List<LocalDocxPart> _contentTypesFirst(List<LocalDocxPart> parts) => [
  for (final part in parts)
    if (part.name == _contentTypesName) part,
  for (final part in parts)
    if (part.name != _contentTypesName) part,
];

Uint8List _u16(int value) {
  return Uint8List.fromList([value & 0xff, (value >> 8) & 0xff]);
}

Uint8List _u32(int value) {
  return Uint8List.fromList([
    value & 0xff,
    (value >> 8) & 0xff,
    (value >> 16) & 0xff,
    (value >> 24) & 0xff,
  ]);
}

/// Little-endian, which is how every integer in a ZIP is written.
int _le32(List<int> bytes) {
  return bytes[0] | (bytes[1] << 8) | (bytes[2] << 16) | (bytes[3] << 24);
}

/// MS-DOS time: two-second resolution, which is all the format stores.
int _dosTime(DateTime instant) {
  final local = instant.toLocal();
  return (local.hour << 11) | (local.minute << 5) | (local.second ~/ 2);
}

/// MS-DOS date: years count from 1980, the format's epoch.
int _dosDate(DateTime instant) {
  final local = instant.toLocal();
  final year = local.year < 1980 ? 1 : local.year - 1980;
  return (year << 9) | (local.month << 5) | local.day;
}

/// CRC-32 as ISO 3309 and the ZIP specification define it.
///
/// This is an arrived-intact check, not a signature: it says the bytes are the
/// ones that were written, and nothing about who wrote them.
int _crc32(Uint8List bytes) {
  final table = _crcTable;
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc = table[(crc ^ byte) & 0xff] ^ (crc >> 8);
  }
  return crc ^ 0xffffffff;
}

final List<int> _crcTable = () {
  final table = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var bit = 0; bit < 8; bit++) {
      c = (c & 1) == 1 ? (0xedb88320 ^ (c >> 1)) : (c >> 1);
    }
    table[i] = c;
  }
  return table;
}();
