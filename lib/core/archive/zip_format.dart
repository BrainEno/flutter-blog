/// The parts of the ZIP format that are facts rather than choices.
///
/// Two files in this app have to agree with the same numbers: the OPC writer in
/// `local_docx_package.dart`, which produces a container a word processor has to
/// accept, and the reader in `zip_archive.dart`, which has to accept containers
/// other programs produced. Keeping the numbers in one place is the point: a ZIP
/// whose directory says one offset and whose local header says another is not a
/// file with two opinions, it is a corrupt file, and the code that detects that
/// must be the code that shares the definition.
///
/// These do **not** belong in `AppLimits`. `AppLimits` holds what the client may
/// decide - page sizes, how much of a stranger's file to look at, how many
/// entries to tolerate. A record signature is not a decision: changing one here
/// produces a file no reader opens rather than a different policy.
///
/// Field layout, for the record, in the order the numbers below index it:
///
/// * local file header - signature, version needed, flags, method, time, date,
///   crc-32, compressed size, uncompressed size, name length, extra length;
/// * central directory record - signature, version made by, version needed,
///   flags, method, time, date, crc-32, compressed size, uncompressed size, name
///   length, extra length, comment length, disk number start, internal
///   attributes, external attributes, relative offset of local header;
/// * end of central directory - signature, disk number, disk with directory,
///   entries on this disk, total entries, directory size, directory offset,
///   comment length.
abstract final class ZipFields {
  /// Records carry the version whose fields are used here: 20 means "the original
  /// fields only", which is everything this app writes and everything it reads.
  static const int version = 20;

  /// The directory's "written by" version. The same number, kept apart because
  /// the two fields answer different questions.
  static const int versionMadeBy = version;

  /// General-purpose bit 11: the entry names are UTF-8.
  static const int utf8NameFlag = 0x0800;

  /// General-purpose bit 3: sizes and CRC live in a data descriptor *after* the
  /// data. Nothing this app writes needs one, and a reader must not go looking
  /// for numbers that are not where the directory says they are.
  static const int dataDescriptorFlag = 0x0008;

  /// General-purpose bit 0: the entry is encrypted, so its bytes are not the
  /// payload. This app has no password to try and refuses the file instead.
  static const int encryptedFlag = 0x0001;

  /// The only external attribute this app sets: "this is a file", with no
  /// permissions to say.
  static const int archiveAttribute = 0x20;

  static const int methodStored = 0;
  static const int methodDeflated = 8;

  static const int localHeaderSignature = 0x04034b50;
  static const int centralEntrySignature = 0x02014b50;
  static const int endOfDirectorySignature = 0x06054b50;

  /// A local header is this long because nothing here writes an extra field.
  static const int localHeaderLength = 30;

  /// Fixed part of a central directory record, before its name, extra field and
  /// comment.
  static const int centralEntryLength = 46;

  /// Fixed part of the end record, before its comment.
  static const int endOfDirectoryLength = 22;

  /// A ZIP comment is a 16-bit length, so this is the longest one there is.
  static const int maxCommentLength = 0xffff;

  /// The values a 16-bit or 32-bit field takes when the real number is too big
  /// for it, which is ZIP64's signal that it lives in another record.
  static const int zip64Marker16 = 0xffff;
  static const int zip64Marker32 = 0xffffffff;

  /// Offset of each field this app reads inside a central directory record.
  static const int entryFlagsOffset = 8;
  static const int entryMethodOffset = 10;
  static const int entryCrcOffset = 16;
  static const int entryCompressedSizeOffset = 20;
  static const int entrySizeOffset = 24;
  static const int entryNameLengthOffset = 28;
  static const int entryExtraLengthOffset = 30;
  static const int entryCommentLengthOffset = 32;
  static const int entryLocalStartOffset = 42;

  /// Offset of each field inside the end record.
  static const int endDiskOffset = 4;
  static const int endDiskWithDirectoryOffset = 6;
  static const int endEntriesOnDiskOffset = 8;
  static const int endEntryCountOffset = 10;
  static const int endDirectorySizeOffset = 12;
  static const int endDirectoryStartOffset = 16;
  static const int endCommentLengthOffset = 20;

  /// Offset of each field inside a local file header.
  static const int localMethodOffset = 8;
  static const int localNameLengthOffset = 26;
  static const int localExtraLengthOffset = 28;
}

/// CRC-32 as ISO 3309 and the ZIP specification define it.
///
/// An arrived-intact check, not a signature: it says these are the bytes that
/// were written, and nothing about who wrote them. That is still worth having,
/// because a download that stopped half-way or a file that was edited in place
/// fails it, and importing half a document quietly is worse than refusing.
int zipCrc32(List<int> bytes) {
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
