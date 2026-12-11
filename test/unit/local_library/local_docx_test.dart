import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_docx_document.dart';
import 'package:belog/features/local_library/domain/local_docx_package.dart';
import 'package:flutter_test/flutter_test.dart';

/// Writing the Local library as a Word document (ADR 0015).
///
/// Two things are checked, and the second is the reason this file exists at all:
/// the document has to say what the author wrote, and the **container has to be a
/// real ZIP**. A `.docx` whose central directory disagrees with its local headers
/// is a file that opens in no word processor, and that failure is invisible from
/// the XML alone - so the bytes are unpacked here, entry by entry, with the CRC
/// recomputed and the deflated streams inflated.
///
/// The reader below understands only what the writer emits (stored and deflated
/// entries, no ZIP64, no data descriptors). That is deliberate: it is a test's
/// mirror of one known producer, not a second general-purpose archive reader in
/// the tree, which is what `notion_zip.dart` exists to avoid.
void main() {
  final t0 = DateTime.utc(2026, 6, 20, 9, 30);

  LocalArticle article({
    String id = 'local:0123456789abcdef',
    String title = '山城的季节',
    String body = '正文一段。',
    String summary = '',
    List<String> tags = const [],
    String? folder,
  }) {
    return LocalArticle(
      id: id,
      title: title,
      body: body,
      summary: summary,
      tags: tags,
      folder: folder,
      createdAt: t0,
      updatedAt: t0,
    );
  }

  /// The package, unpacked: part name to its text.
  Map<String, String> unpack(Uint8List bytes) {
    final parts = _readPackage(bytes);
    return parts.map((name, entry) => MapEntry(name, utf8.decode(entry.text)));
  }

  group('the container', () {
    test('it is a ZIP, by its own signature', () {
      final docx = buildLocalLibraryDocx([article()], now: t0);

      expect(docx.bytes[0], 0x50);
      expect(docx.bytes[1], 0x4b);
      expect(docx.bytes[2], 0x03);
      expect(docx.bytes[3], 0x04);
    });

    test('every part a Word document is expected to carry is present', () {
      final docx = buildLocalLibraryDocx([article()], now: t0);
      final parts = unpack(docx.bytes);

      expect(
        parts.keys,
        containsAll(<String>[
          kLocalDocxContentTypesPart,
          kLocalDocxRelsPart,
          kLocalDocxDocumentRelPart,
          kLocalDocxDocumentPart,
          kLocalDocxStylesPart,
          kLocalDocxNumberingPart,
          kLocalDocxCorePropertiesPart,
        ]),
      );
    });

    test('the content types come first, and name every part written', () {
      final docx = buildLocalLibraryDocx([article()], now: t0);
      final entries = _readPackage(docx.bytes);
      final parts = unpack(docx.bytes);

      expect(entries.keys.first, kLocalDocxContentTypesPart);
      expect(parts[kLocalDocxContentTypesPart], contains('word/document.xml'));
      expect(
        parts[kLocalDocxContentTypesPart],
        contains('wordprocessingml.document.main+xml'),
      );
    });

    test('the directory agrees with the data', () {
      final docx = buildLocalLibraryDocx([
        article(body: '# 标题\n\n很长的一段正文。' * 40),
      ], now: t0);

      // `_readPackage` recomputes each entry's CRC-32 and refuses a mismatch, so
      // a passing unpack is the assertion: sizes, offsets and checksums line up.
      expect(() => _readPackage(docx.bytes), returnsNormally);
      expect(unpack(docx.bytes)[kLocalDocxDocumentPart], contains('很长的一段正文'));
    });

    test('deflated parts are marked as deflated, and inflate back', () {
      final docx = buildLocalLibraryDocx([
        article(body: '重复重复重复重复重复重复重复重复\n' * 60),
      ], now: t0);
      final entries = _readPackage(docx.bytes);
      final document = entries[kLocalDocxDocumentPart]!;

      // A body that repeats is the case compression is for, and the entry header
      // has to say so or a reader will show the author raw deflate bytes.
      expect(document.method, 8);
      expect(document.packed.length, lessThan(document.text.length));
      expect(utf8.decode(document.text), contains('重复重复'));
    });
  });

  group('the document', () {
    test('an article is a Title paragraph holding its own text', () {
      final parts = unpack(buildLocalLibraryDocx([article()], now: t0).bytes);
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:pStyle w:val="Title"/>'));
      expect(document, contains('山城的季节'));
    });

    test('the summary is a paragraph, not a hidden property', () {
      final parts = unpack(
        buildLocalLibraryDocx([article(summary: '写在最前面')], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:pStyle w:val="Subtitle"/>'));
      expect(document, contains('写在最前面'));
    });

    test('headings become the matching Word outline levels', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: '# 一级\n\n## 二级\n\n###### 六级'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:pStyle w:val="Heading1"/>'));
      expect(document, contains('<w:pStyle w:val="Heading2"/>'));
      expect(document, contains('<w:pStyle w:val="Heading6"/>'));
      // The outline level lives on the style, not on the paragraph: that is what
      // makes Word's navigation pane show the article's structure.
      final styles = parts[kLocalDocxStylesPart]!;
      expect(styles, contains('<w:outlineLvl w:val="0"/>'));
      expect(styles, contains('<w:outlineLvl w:val="5"/>'));
    });

    test('emphasis survives as run properties', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: '普通 **粗** _斜_ ~~删~~ `码`'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:b/>'));
      expect(document, contains('<w:i/>'));
      expect(document, contains('<w:strike/>'));
      expect(document, contains('Consolas'));
      expect(document, contains('<w:t xml:space="preserve">普通'));
    });

    test('lists carry a numbering reference, both kinds', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: '- 甲\n- 乙\n\n1. 第一\n2. 第二'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:numId w:val="1"/>'));
      expect(document, contains('<w:numId w:val="2"/>'));
      expect(document, contains('<w:pStyle w:val="ListParagraph"/>'));
      expect(
        parts[kLocalDocxNumberingPart],
        contains('<w:abstractNum w:abstractNumId="0">'),
      );
    });

    test('a task list keeps its marks as text and says so', () {
      final docx = buildLocalLibraryDocx([
        article(body: '- [ ] 未做\n- [x] 已做'),
      ], now: t0);
      final document = unpack(docx.bytes)[kLocalDocxDocumentPart]!;

      expect(document, contains('[x]'));
      expect(
        docx.notes.map((note) => note.code),
        contains(ConversionNoteCode.formatFlattened),
        reason: 'Word 的勾选框不是这段结构，说了才算不丢',
      );
    });

    test('a link becomes a relationship, and the same target is reused', () {
      final docx = buildLocalLibraryDocx([
        article(
          body: '[一次](https://example.com/a) 与 [两次](https://example.com/a)',
        ),
      ], now: t0);
      final parts = unpack(docx.bytes);
      final document = parts[kLocalDocxDocumentPart]!;
      final rels = parts[kLocalDocxDocumentRelPart]!;

      expect(document, contains('<w:hyperlink r:id="rId3">'));
      expect(rels, contains('TargetMode="External"'));
      expect(rels, contains('https://example.com/a'));
      expect(
        RegExp('Id="rId3"').allMatches(rels).length,
        1,
        reason: '同一个网址不该因为出现两次就多一条关系',
      );
    });

    test('a table is written as a table', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: '| 甲 | 乙 |\n| --- | --- |\n| 1 | 2 |'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:tbl>'));
      expect(RegExp('<w:tr>').allMatches(document).length, 2);
      expect(RegExp('<w:tc>').allMatches(document).length, 4);
      expect(document, contains('<w:tblStyle w:val="TableGrid"/>'));
    });

    test('a code block keeps its line breaks and its monospace runs', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: '```dart\nvoid main() {}\nif (x) {}\n```'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:pStyle w:val="CodeBlock"/>'));
      expect(document, contains('<w:br/>'));
      expect(document, contains('void main() {}'));
    });

    test('a rule and a page break are real paragraphs', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: '上\n\n---\n\n下'),
          article(title: '第二篇'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('<w:pBdr>'));
      expect(document, contains('<w:br w:type="page"/>'));
      expect(
        RegExp('<w:pStyle w:val="Title"/>').allMatches(document).length,
        2,
      );
    });

    test('characters XML cannot carry are escaped', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(title: 'A & B <标签> "引号"', body: '用 x < y 且 a & b'),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('A &amp; B &lt;标签&gt; "引号"'));
      expect(document, contains('x &lt; y'));
      expect(document, isNot(contains('&lt标签')));
    });

    test('every part is well-formed XML', () {
      final docx = buildLocalLibraryDocx([
        article(
          title: 'A & B <标签>',
          body:
              '# 头\n\n- 一\n- 二\n\n> 引用\n\n| 甲 |\n| --- |\n| 1 |\n\n'
              '[链接](https://example.com/?a=1&b=2)',
        ),
        article(id: 'local:bbbb', title: '第二篇', body: '正文'),
      ], now: t0);

      // The parts are built by concatenating strings, so the cheapest real
      // mistake is an unbalanced tag - and a Word document that will not parse
      // is a file the author cannot open.
      for (final entry in unpack(docx.bytes).entries) {
        _checkWellFormed(entry.key, entry.value);
      }
    });

    test('no stray ampersand survives into any part', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(body: 'AT&T & Co. <br> [链接](https://example.com/?a=1&b=2)'),
        ], now: t0).bytes,
      );

      for (final entry in parts.entries) {
        final stray = RegExp('&(?!(amp|lt|gt|quot|apos);|#)');
        expect(
          stray.allMatches(entry.value).length,
          0,
          reason: '${entry.key} would not parse as XML',
        );
      }
    });

    test('control characters are not written into the XML', () {
      final docx = buildLocalLibraryDocx([
        article(body: '甲\u0000乙\u0007丙'),
      ], now: t0);
      final parts = unpack(docx.bytes);
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, isNot(contains('\u0000')));
      expect(document, isNot(contains('\u0007')));
      expect(document, contains('甲 乙 丙'));
    });

    test('the tags line is written, since Word has no place for them', () {
      final parts = unpack(
        buildLocalLibraryDocx([
          article(tags: const ['随笔', '2026']),
        ], now: t0).bytes,
      );
      final document = parts[kLocalDocxDocumentPart]!;

      expect(document, contains('随笔'));
      expect(document, contains('2026'));
    });
  });

  group('what the file cannot hold is reported', () {
    test('a plain library reports nothing', () {
      final docx = buildLocalLibraryDocx([article(body: '只有一段正文。')], now: t0);

      expect(docx.notes, isEmpty);
    });

    test('an image reference is counted, not fetched', () {
      final docx = buildLocalLibraryDocx([
        article(body: '前\n\n![封面](https://example.com/a.png)\n\n后'),
      ], now: t0);
      final document = unpack(docx.bytes)[kLocalDocxDocumentPart]!;
      final note = docx.notes
          .where((n) => n.code == ConversionNoteCode.mediaDropped)
          .single;

      expect(note.detail, contains('1 image'));
      expect(document, isNot(contains('https://example.com/a.png')));
      expect(document, contains('[封面]'), reason: '替代文字比空白有用');
    });

    test('the folder is reported as lost and the tags are not', () {
      final docx = buildLocalLibraryDocx([
        article(folder: 'essays', tags: const ['随笔']),
      ], now: t0);
      final note = docx.notes
          .where((n) => n.code == ConversionNoteCode.metadataDropped)
          .single;

      expect(note.detail, contains('1 article(s) lost their folder'));
      expect(note.detail, contains('1 kept tags as a text line only'));
    });

    test('two articles report one loss each, not one per article', () {
      final docx = buildLocalLibraryDocx([
        article(id: 'local:aaaa', folder: 'essays', tags: const ['甲']),
        article(id: 'local:bbbb', folder: 'essays', tags: const ['乙']),
      ], now: t0);

      expect(
        docx.notes.where((n) => n.code == ConversionNoteCode.metadataDropped),
        hasLength(1),
      );
      expect(docx.notes.single.detail, contains('2 article'));
    });
  });

  group('the export contract', () {
    test('DOCX is named, sized and typed as a Word file', () {
      expect(localExportExtension(LocalLibraryExportFormat.docx), 'docx');
      expect(
        localExportMimeType('belog-local-docx-20260620-093000.docx'),
        kLocalDocxContentType,
      );
    });

    test('the built file is the package, and its name says docx', () {
      final file = buildLocalLibraryExport(
        articles: [article()],
        format: LocalLibraryExportFormat.docx,
        now: t0,
      );

      expect(file.fileName, endsWith('.docx'));
      expect(file.fileName, startsWith('belog-local-docx-'));
      expect(file.text, isNot(isEmpty));
      expect(unpack(file.contents)[kLocalDocxDocumentPart], contains('山城的季节'));
    });

    test('a package is recognized as a Word file by its contents', () {
      final docx = buildLocalLibraryDocx([article()], now: t0);

      expect(looksLikeLocalDocx(docx.bytes), isTrue);
      expect(
        looksLikeLocalDocx(
          Uint8List.fromList(utf8.encode('{"format":"belog-local-library"}')),
        ),
        isFalse,
      );
      expect(looksLikeLocalDocx(Uint8List.fromList([0x50, 0x4b])), isFalse);
      expect(
        looksLikeLocalDocx(
          Uint8List.fromList(utf8.encode('PK\u0003\u0004 not an archive')),
        ),
        isFalse,
      );
    });
  });
}

/// Walks [xml] the way a parser would, and reports the first thing it cannot do.
///
/// A deliberate stand-in for a real XML reader: this file is the test, not the
/// app, and it needs only enough checking to say that the parts the writer
/// concatenated by hand are balanced and escaped.
void _checkWellFormed(String name, String xml) {
  expect(xml, startsWith('<?xml version="1.0" encoding="UTF-8"'));
  final open = <String>[];
  final tag = RegExp(r'<(/?)([A-Za-z0-9:_]+)((?:\s+[^<>]*?)?)(/?)>');
  // The declaration is not an element, and it is the one place a bare `?` and a
  // quoted pseudo-attribute are legal.
  var walked = xml.indexOf('?>') + 2;
  for (final match in tag.allMatches(xml)) {
    final between = xml.substring(walked, match.start);
    _checkText(name, between);
    walked = match.end;

    final closing = match.group(1) == '/';
    final label = match.group(2)!;
    if (closing) {
      expect(open, isNotEmpty, reason: '$name: </$label> with nothing open');
      expect(
        open.removeLast(),
        label,
        reason:
            '$name: </$label> closes <${open.isEmpty ? 'nothing' : open.last}>',
      );
    } else if (match.group(4) != '/') {
      open.add(label);
    }
    expect(
      RegExp(r'="[^"]*$').hasMatch(match.group(3)!),
      isFalse,
      reason: '$name: unterminated attribute in ${match.group(0)}',
    );
    final attributes = match.group(3)!;
    final quoted = RegExp(r'([A-Za-z0-9:_]+)="([^"]*)"');
    for (final attribute in quoted.allMatches(attributes)) {
      _checkText(name, attribute.group(2)!);
    }
  }
  _checkText(name, xml.substring(walked));
  final unclosed = open.isEmpty ? '' : '<${open.join('"><')}>';
  expect(open, isEmpty, reason: '$name: never closed $unclosed');
}

/// Text between tags, and attribute values: both must arrive escaped.
void _checkText(String name, String text) {
  final stray = RegExp('&(?!(amp|lt|gt|quot|apos);|#)').hasMatch(text);
  expect(stray, isFalse, reason: '$name: bare "&" in "$text"');
  expect(text, isNot(contains('<')), reason: '$name: bare "<" in "$text"');
  for (final unit in text.runes) {
    final allowed = _xmlControl(unit) || unit >= 0x20;
    expect(allowed, isTrue, reason: '$name: control character $unit written');
  }
}

/// Tab, line feed and carriage return: the control characters XML allows.
bool _xmlControl(int unit) => unit == 0x09 || unit == 0x0a || unit == 0x0d;

class _PackageEntry {
  _PackageEntry({
    required this.method,
    required this.crc,
    required this.packed,
  });

  final int method;
  final int crc;
  final Uint8List packed;

  /// The entry's bytes, inflated when the header says it was deflated.
  late final Uint8List text = method == 8
      ? Uint8List.fromList(ZLibCodec(raw: true).decode(packed))
      : packed;
}

/// Reads the archive the writer produced, by its central directory.
///
/// Throws on a mismatch between the recorded CRC-32 and the bytes, which is the
/// whole reason this exists next to the tests: a package that unpacks to
/// something else is a document that will not open.
Map<String, _PackageEntry> _readPackage(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);

  var end = -1;
  for (var p = bytes.length - 22; p >= 0; p--) {
    if (u32(p) == 0x06054b50 && p + 22 + u16(p + 20) == bytes.length) {
      end = p;
      break;
    }
  }
  if (end < 0) throw StateError('no end-of-directory record');
  final count = u16(end + 10);
  final directorySize = u32(end + 12);
  final directoryStart = u32(end + 16);
  expect(
    directoryStart + directorySize,
    end,
    reason: 'the directory must end where the record starts',
  );

  final entries = <String, _PackageEntry>{};
  var at = directoryStart;
  for (var i = 0; i < count; i++) {
    expect(u32(at), 0x02014b50, reason: 'central entry $i');
    final flags = u16(at + 8);
    final method = u16(at + 10);
    final crc = u32(at + 16);
    final compressed = u32(at + 20);
    final size = u32(at + 24);
    final nameLength = u16(at + 28);
    final extraLength = u16(at + 30);
    final commentLength = u16(at + 32);
    final localStart = u32(at + 42);
    final name = utf8.decode(bytes.sublist(at + 46, at + 46 + nameLength));
    expect(flags & 0x800, 0x800, reason: 'entry names are UTF-8 and say so');

    // A local header carries signature, version, flags, method, time, date, crc,
    // packed size, raw size, name length, extra length - so the crc sits at 14
    // here while the directory, which has six more fields ahead of it, keeps that
    // value at 16. Reading it from the wrong record is reading a size as a
    // checksum, and every entry then fails to arrive as written.
    expect(u32(localStart), 0x04034b50, reason: 'local header of $name');
    final dataStart =
        localStart + 30 + u16(localStart + 26) + u16(localStart + 28);
    expect(u16(localStart + 8), method, reason: '$name: methods agree');
    expect(u32(localStart + 14), crc, reason: '$name: checksums agree');
    expect(
      u32(localStart + 18),
      compressed,
      reason: '$name: packed sizes agree',
    );
    expect(u32(localStart + 22), size, reason: '$name: sizes agree');
    final packed = Uint8List.sublistView(
      bytes,
      dataStart,
      dataStart + compressed,
    );
    final entry = _PackageEntry(method: method, crc: crc, packed: packed);
    expect(_crc32(entry.text), crc, reason: '$name arrived as written');
    entries[name] = entry;
    at = at + 46 + nameLength + extraLength + commentLength;
  }
  expect(at, end, reason: 'the directory was walked exactly');
  return entries;
}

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
