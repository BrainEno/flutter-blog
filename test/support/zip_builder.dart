import 'dart:convert';
import 'dart:io' show ZLibEncoder;
import 'dart:typed_data';

/// One entry for [buildZip].
class ZipEntry {
  const ZipEntry(
    this.name,
    this.content, {
    this.deflate = true,
    this.encrypted = false,
    this.declaredSize,
    this.declaredCrc,
    this.extra = const [],
    this.directoryExtra,
  });

  /// A text entry, encoded as UTF-8 - which is what every fixture that stands for
  /// a Markdown page needs.
  ZipEntry.text(
    String name,
    String text, {
    bool deflate = true,
    bool encrypted = false,
    int? declaredSize,
    int? declaredCrc,
    List<int> extra = const [],
    List<int>? directoryExtra,
  }) : this(
         name,
         utf8.encode(text),
         deflate: deflate,
         encrypted: encrypted,
         declaredSize: declaredSize,
         declaredCrc: declaredCrc,
         extra: extra,
         directoryExtra: directoryExtra,
       );

  final String name;
  final List<int> content;
  final bool deflate;
  final bool encrypted;

  /// Overrides the uncompressed size written to the headers, to build a file that
  /// lies about itself.
  final int? declaredSize;

  /// Overrides the checksum written to the headers, to build a file whose content
  /// arrived changed. Left null the entry is written honestly, which is what most
  /// fixtures need: the reader checks CRC-32 now, so a helper that wrote zeros
  /// could not express "this archive is fine" at all.
  final int? declaredCrc;

  /// Extra-field bytes written after the name in the *local* header, which is where
  /// real writers put the timestamps and UNIX mode a zip accumulates. Data starts
  /// after it, so a reader that ignores it reads the wrong bytes - which is why this
  /// is settable and not always empty.
  final List<int> extra;

  /// The same field in the central directory record, which the format allows to
  /// differ from the local one; defaults to [extra].
  final List<int>? directoryExtra;
}

/// A minimal ZIP writer for tests: stored or raw-DEFLATE entries, UTF-8 names, a
/// central directory and an end record.
Uint8List buildZip(List<ZipEntry> entries, {String comment = ''}) {
  final out = BytesBuilder();
  final directory = BytesBuilder();
  void u16(BytesBuilder b, int v) =>
      b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  void u32(BytesBuilder b, int v) =>
      b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());

  for (final entry in entries) {
    final name = utf8.encode(entry.name);
    final content = Uint8List.fromList(entry.content);
    final data = entry.deflate
        ? Uint8List.fromList(ZLibEncoder(raw: true).convert(content))
        : content;
    final size = entry.declaredSize ?? content.length;
    final crc = entry.declaredCrc ?? zipTestCrc32(content);
    final flags = 0x800 | (entry.encrypted ? 0x1 : 0);
    final method = entry.deflate ? 8 : 0;
    final offset = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, flags);
    u16(out, method);
    u32(out, 0);
    u32(out, crc);
    u32(out, data.length);
    u32(out, size);
    u16(out, name.length);
    u16(out, entry.extra.length);
    out
      ..add(name)
      ..add(entry.extra)
      ..add(data);

    u32(directory, 0x02014b50);
    u16(directory, 20);
    u16(directory, 20);
    u16(directory, flags);
    u16(directory, method);
    u32(directory, 0);
    u32(directory, crc);
    u32(directory, data.length);
    u32(directory, size);
    u16(directory, name.length);
    u16(directory, entry.directoryExtra?.length ?? entry.extra.length);
    u16(directory, 0);
    u16(directory, 0);
    u16(directory, 0);
    u32(directory, 0);
    u32(directory, offset);
    directory
      ..add(name)
      // BytesBuilder has add(), not addAll().
      ..add(entry.directoryExtra ?? entry.extra);
  }
  final start = out.length;
  final directoryBytes = directory.takeBytes();
  out.add(directoryBytes);
  final commentBytes = utf8.encode(comment);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, entries.length);
  u16(out, entries.length);
  u32(out, directoryBytes.length);
  u32(out, start);
  u16(out, commentBytes.length);
  out.add(commentBytes);
  return out.takeBytes();
}

/// CRC-32, written out here on purpose.
///
/// The helper's job is to say what a *correct* archive looks like, and computing it
/// with the same function the reader under test uses would make the check
/// tautological - a broken `zipCrc32` would then pass every suite. This is the
/// independent oracle; `local_docx_test.dart` keeps its own for the same reason.
int zipTestCrc32(List<int> bytes) {
  final table = _testCrcTable;
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc = table[(crc ^ byte) & 0xff] ^ (crc >> 8);
  }
  return crc ^ 0xffffffff;
}

/// The same polynomial as a 256-entry table, which is what makes a nine-megabyte
/// fixture affordable in a test suite.
final List<int> _testCrcTable = List<int>.generate(256, (i) {
  var c = i;
  for (var bit = 0; bit < 8; bit++) {
    c = (c & 1) == 1 ? (0xedb88320 ^ (c >> 1)) : (c >> 1);
  }
  return c;
});
