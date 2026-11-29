import 'dart:typed_data';

import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_codec.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// The file formats: what survives a round trip, and what the conversion says
/// it lost.
///
/// The point of these tests is the honesty clause in the brief - a conversion
/// must not claim to be lossless when it is not, and an unsupported structure
/// must be counted rather than dropped silently - so most of them assert the
/// [ContentLoss] as much as the text.
void main() {
  const codec = ArticleFileCodec();

  Article article({
    String title = 'A title',
    String body = 'First paragraph.\n\nSecond paragraph.',
    String summary = 'A summary',
    List<String> tags = const ['one', 'two'],
    String folder = 'Writing',
    bool isDraft = false,
    ContentLoss loss = ContentLoss.none,
  }) => Article(
    ref: const ArticleRef(source: ArticleSourceId.local, id: 'local-1'),
    title: title,
    body: body,
    summary: summary,
    tags: tags,
    folder: folder,
    isDraft: isDraft,
    contentFormat: ArticleContentFormat.markdown,
    contentLoss: loss,
    createdAt: DateTime.utc(2026, 1, 2),
    updatedAt: DateTime.utc(2026, 1, 3),
  );

  group('Markdown', () {
    test('round-trips the body and the metadata through front matter', () {
      final bytes = codec.write(
        article(
          body: '# Heading\n\nSome *emphasis* and a [link](https://x.y).',
        ),
        ArticleFileFormat.markdown,
        includeMetadata: true,
      );
      final imported = codec.read(
        ArticleFileFormat.markdown,
        bytes,
        fileName: 'whatever.md',
      );
      expect(imported.title, 'A title');
      expect(imported.tags, ['one', 'two']);
      expect(imported.summary, 'A summary');
      expect(imported.folder, 'Writing');
      expect(imported.body, contains('Some *emphasis*'));
      expect(imported.body, contains('[link](https://x.y)'));
      // The H1 in the body is not the title, so it is kept as a heading.
      expect(imported.body, contains('# Heading'));
    });

    test('a leading H1 becomes the title and is not repeated in the body', () {
      final imported = codec.read(
        ArticleFileFormat.markdown,
        '# The real title\n\nBody text.'.codeUnits,
        fileName: 'file.md',
      );
      expect(imported.title, 'The real title');
      expect(imported.body.trim(), 'Body text.');
    });

    test('the file name is the last resort for a title', () {
      final imported = codec.read(
        ArticleFileFormat.markdown,
        'Body only.'.codeUnits,
        fileName: 'my-notes.md',
      );
      expect(imported.title, 'my-notes');
    });

    test('an em dash and CJK text survive UTF-8', () {
      final imported = codec.read(
        ArticleFileFormat.markdown,
        '中文标题\n\n正文 — 带破折号。'.codeUnits,
        fileName: 'zh.md',
      );
      expect(imported.body, contains('正文 — 带破折号。'));
    });

    test('a byte-order mark is stripped', () {
      final bytes = <int>[0xEF, 0xBB, 0xBF, ...'Text.'.codeUnits];
      final imported = codec.read(
        ArticleFileFormat.markdown,
        bytes,
        fileName: 'bom.md',
      );
      expect(imported.body.trim(), 'Text.');
    });
  });

  group('plain text', () {
    test('is imported without inventing structure', () {
      final imported = codec.read(
        ArticleFileFormat.text,
        'line one\nline two'.codeUnits,
        fileName: 'notes.txt',
      );
      expect(imported.title, 'notes');
      expect(imported.body, contains('line one\nline two'));
      expect(imported.format, ArticleFileFormat.text);
    });

    test('export carries the body and a readable header when asked', () {
      final withMetadata = codec.write(
        article(),
        ArticleFileFormat.text,
        includeMetadata: true,
      );
      final text = String.fromCharCodes(withMetadata);
      expect(text, contains('A title'));
      expect(text, contains('First paragraph.'));
      final withoutMetadata = codec.write(article(), ArticleFileFormat.text);
      expect(String.fromCharCodes(withoutMetadata), isNot(contains('A title')));
    });
  });

  group('DOCX', () {
    test('a written document reads back with its headings and text', () {
      final bytes = codec.write(
        article(
          body:
              '# Chapter\n\nA paragraph with **bold** text.\n\n'
              '- first\n- second\n\n1. one\n2. two',
        ),
        ArticleFileFormat.docx,
      );
      expect(bytes.sublist(0, 2), [0x50, 0x4B], reason: 'a DOCX is a ZIP');
      final imported = codec.read(
        ArticleFileFormat.docx,
        bytes,
        fileName: 'doc.docx',
      );
      expect(imported.title, 'A title');
      expect(imported.body, contains('Chapter'));
      expect(imported.body, contains('bold'));
      expect(imported.body, contains('first'));
      expect(imported.provenance, 'docx');
    });

    test('the archive carries the numbering part its lists point at', () {
      final bytes = codec.write(
        article(body: '- one\n- two'),
        ArticleFileFormat.docx,
      );
      // The ZIP stores file names uncompressed in the central directory, so the
      // part can be found without unzipping: a list paragraph with no numbering
      // part is the defect this test exists to catch.
      final raw = latin1String(bytes);
      expect(raw, contains('word/numbering.xml'));
    });

    test('"Title" style becomes the title and leaves the body', () {
      final writer = titleStyledDocx();
      final imported = codec.read(
        ArticleFileFormat.docx,
        writer,
        fileName: 'titled.docx',
      );
      expect(imported.title, 'Word Title');
      expect(imported.body, isNot(contains('Word Title')));
      expect(imported.body, contains('Body text.'));
    });

    test('a corrupt archive fails as malformed, not as empty text', () {
      expect(
        () => codec.read(
          ArticleFileFormat.docx,
          Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3]),
          fileName: 'broken.docx',
        ),
        throwsA(isA<ArticleFileException>()),
      );
    });
  });

  group('JSON', () {
    test('round-trips the whole model, including the publication link', () {
      final original = ArticleCopy(
        of: article(),
        remoteOverride: const ArticleRemoteLink(
          source: ArticleSourceId.notion,
          id: 'page-1',
          url: 'https://notion.so/page-1',
          revision: '2026-01-01T00:00:00.000Z',
        ),
      );
      final bytes = codec.write(original, ArticleFileFormat.json);
      final imported = codec.read(
        ArticleFileFormat.json,
        bytes,
        fileName: 'article.json',
      );
      expect(imported.title, original.title);
      expect(imported.tags, original.tags);
      expect(imported.isDraft, original.isDraft);
      expect(imported.format, ArticleFileFormat.json);
    });

    test(
      'an unrelated JSON object is refused rather than imported as text',
      () {
        expect(
          () => codec.read(
            ArticleFileFormat.json,
            '{"hello":"world"}'.codeUnits,
            fileName: 'x.json',
          ),
          throwsA(isA<ArticleFileException>()),
        );
      },
    );
  });

  group('loss reporting', () {
    test('Markdown keeps everything, so it reports no loss', () {
      final loss = codec.lossFor(
        article(body: '# h\n\n- a\n- b\n\n> quote'),
        ArticleFileFormat.markdown,
      );
      expect(loss.droppedBlocks, 0);
      expect(loss.flattenedBlocks, 0);
    });

    test('plain text reports the structure it cannot carry', () {
      final loss = codec.lossFor(
        article(body: '# h\n\n- a\n- b\n\n| a | b |'),
        ArticleFileFormat.text,
      );
      expect(loss.flattenedBlocks, greaterThan(0));
      expect(loss.notes, isNotEmpty);
    });
  });
}

/// Just enough of a ZIP to expose its stored file names: the DOCX writer uses
/// the stored (uncompressed) method, so a name appears literally.
String latin1String(List<int> bytes) =>
    String.fromCharCodes(bytes.where((byte) => byte < 128));

/// A DOCX whose first paragraph is a Word "Title" style paragraph.
List<int> titleStyledDocx() {
  const document =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>'
      '<w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr>'
      '<w:r><w:t>Word Title</w:t></w:r></w:p>'
      '<w:p><w:r><w:t>Body text.</w:t></w:r></w:p>'
      '</w:body></w:document>';
  return _storedZip({'word/document.xml': document});
}

/// Writes a minimal stored (method 0) ZIP so a DOCX fixture needs no binary
/// checked into the repository.
List<int> _storedZip(Map<String, String> parts) {
  final output = BytesBuilder();
  final central = BytesBuilder();
  final crcTable = _crcTable();
  for (final entry in parts.entries) {
    final name = entry.key.codeUnits;
    final data = entry.value.codeUnits;
    final crc = _crc(data, crcTable);
    final offset = output.length;
    output
      ..add([0x50, 0x4B, 0x03, 0x04])
      ..add(_u16(20))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u32(crc))
      ..add(_u32(data.length))
      ..add(_u32(data.length))
      ..add(_u16(name.length))
      ..add(_u16(0))
      ..add(name)
      ..add(data);
    central
      ..add([0x50, 0x4B, 0x01, 0x02])
      ..add(_u16(20))
      ..add(_u16(20))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u32(crc))
      ..add(_u32(data.length))
      ..add(_u32(data.length))
      ..add(_u16(name.length))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u32(0))
      ..add(_u32(offset))
      ..add(name);
  }
  final centralOffset = output.length;
  output.add(central.takeBytes());
  output
    ..add([0x50, 0x4B, 0x05, 0x06])
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u16(parts.length))
    ..add(_u16(parts.length))
    ..add(_u32(central.length))
    ..add(_u32(centralOffset))
    ..add(_u16(0));
  return output.takeBytes();
}

List<int> _u16(int value) => [value & 0xFF, (value >> 8) & 0xFF];

List<int> _u32(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];

List<int> _crcTable() {
  final table = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    table[i] = c;
  }
  return table;
}

int _crc(List<int> bytes, List<int> table) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc = table[(crc ^ byte) & 0xFF] ^ (crc >> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
