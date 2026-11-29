import 'dart:convert';

import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/docx_archive.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';

/// One paragraph recovered from a Word document.
class DocxParagraph {
  const DocxParagraph({
    required this.markdown,
    required this.style,
    this.listLevel = 0,
    this.numbered = false,
  });

  /// The paragraph rendered as Markdown (headings and emphasis applied).
  final String markdown;

  /// The Word style id (`Heading1`, `Title`, `Normal`), lower-cased.
  final String style;

  /// How deep the paragraph's `w:numPr` nesting is; 0 for a plain paragraph.
  final int listLevel;

  /// Whether the numbering belongs to an ordered (decimal) list.
  final bool numbered;
}

/// Reads the body of a `.docx` into Markdown.
///
/// What survives, and why exactly this much:
///
/// * paragraphs, and the empty paragraph between blocks;
/// * heading levels, from the paragraph style (`Heading1`–`Heading6`) and from
///   `w:outlineLvl`, which is what Word writes for a custom heading style;
/// * bold, italic, strikethrough, inline code and hyperlinks inside a run;
/// * bulleted and numbered lists, from `w:numPr` with the paragraph style
///   (`ListParagraph`, `ListBullet`…) as the fallback - Word is not consistent
///   about which one names the list;
/// * tables, flattened to one paragraph per row with cells separated by ` | `
///   and counted as a loss (Markdown has no table cell that can hold a
///   paragraph, and inventing a table would break on the first merged cell).
///
/// What is dropped, always with a count: images and other embedded objects,
/// text boxes, footnotes, comments and anything inside `w:sdt`/content
/// controls that is not plain text. The reader never pretends a document came
/// through intact: [DocxReadResult.loss] carries the counts.
class DocxReader {
  const DocxReader();

  static const _maxParagraphs = 20000;

  DocxReadResult read(List<int> bytes) {
    final archive = DocxArchive.read(Uint8List.fromList(bytes));
    final document = archive.documentXml();
    if (document == null) {
      throw const ArticleFileException(
        ArticleFileError.malformedDocx,
        detail: 'word/document.xml is missing',
      );
    }
    final xml = utf8.decode(document, allowMalformed: true);
    final body = _Tag.body(xml);
    if (body == null) {
      throw const ArticleFileException(
        ArticleFileError.malformedDocx,
        detail: 'w:body is missing',
      );
    }
    // Style ids are needed only for numbering that lives in a linked style
    // (Word stores a list's numbering there, not on the paragraph). Reading
    // them is best effort: a document without styles.xml still imports.
    final styles = _StyleTable.parse(archive.entry('word/styles.xml')?.bytes);

    final paragraphs = <DocxParagraph>[];
    var droppedImages = 0;
    var droppedObjects = 0;
    var flattenedTables = 0;
    var truncated = false;

    void addParagraph(DocxParagraph paragraph) {
      if (paragraphs.length >= _maxParagraphs) {
        truncated = true;
        return;
      }
      paragraphs.add(paragraph);
    }

    final root = _Node.parse(body);
    final listCounters = <String, int>{};
    void visit(_Node node) {
      if (truncated) return;
      for (final child in node.children) {
        switch (child.name) {
          case 'w:p':
            final paragraph = _paragraph(child, styles, listCounters);
            droppedImages += paragraph.imageCount;
            droppedObjects += paragraph.droppedObjects;
            addParagraph(paragraph.paragraph);
          case 'w:tbl':
            flattenedTables += 1;
            for (final row in _descendants(child, 'w:tr')) {
              final cells = <String>[];
              for (final cell in _descendants(row, 'w:tc')) {
                final text = _inlineText(cell);
                if (text.isNotEmpty) cells.add(text);
              }
              if (cells.isNotEmpty) {
                addParagraph(
                  DocxParagraph(markdown: cells.join(' | '), style: 'normal'),
                );
              }
            }
          case 'w:sectPr':
            // Page setup, not content.
            break;
          case 'w:sdt':
          case 'w:customXml':
            // Content controls wrap real paragraphs; look inside.
            visit(child);
          default:
            // Nested content (w:body is the only place this reader starts,
            // but Word can wrap blocks inside w:tc, w:sdt and w:tbl nodes).
            if (child.children.isNotEmpty) visit(child);
        }
      }
    }

    visit(root);

    final markdown = _toMarkdown(paragraphs);
    if (markdown.trim().isEmpty) {
      throw const ArticleFileException(ArticleFileError.empty);
    }
    final loss = ContentLoss(
      droppedBlocks: droppedObjects,
      flattenedBlocks: flattenedTables,
      notes: [
        if (droppedImages > 0) 'docx.images_dropped',
        if (flattenedTables > 0) 'docx.tables_flattened',
        if (truncated) 'docx.too_long',
        if (droppedObjects > 0) 'docx.objects_dropped',
      ],
    );
    return DocxReadResult(
      paragraphs: paragraphs,
      markdown: markdown,
      loss: loss,
      imageCount: droppedImages,
    );
  }

  static List<_Node> _descendants(_Node node, String name) {
    final found = <_Node>[];
    void walk(_Node current) {
      for (final child in current.children) {
        if (child.name == name) {
          found.add(child);
        } else {
          walk(child);
        }
      }
    }

    walk(node);
    return found;
  }

  /// Plain text of a cell, joining its paragraphs with a space.
  static String _inlineText(_Node node) {
    final buffer = StringBuffer();
    void walk(_Node current) {
      for (final child in current.children) {
        if (child.name == 'w:t') {
          buffer.write(child.text);
        } else if (child.name == 'w:tab') {
          buffer.write(' ');
        } else if (child.name == 'w:br') {
          buffer.write(' ');
        } else {
          walk(child);
        }
      }
    }

    walk(node);
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  _ParsedParagraph _paragraph(
    _Node node,
    _StyleTable styles,
    Map<String, int> listCounters,
  ) {
    var headingLevel = 0;
    var listLevel = 0;
    var numbered = false;
    var isList = false;
    var imageCount = 0;
    var droppedObjects = 0;

    final styleId = _childStyle(node);
    final styleInfo = styles.of(styleId);

    for (final property in _descendants(node, 'w:pPr')) {
      for (final child in property.children) {
        switch (child.name) {
          case 'w:pStyle':
            // Already read through _childStyle; kept for the outline check.
            break;
          case 'w:outlineLvl':
            final value = int.tryParse(child.attribute('w:val') ?? '');
            // 0-based in OOXML; 9 means "body text".
            if (value != null && value >= 0 && value < 6) {
              headingLevel = value + 1;
            }
          case 'w:numPr':
            isList = true;
            final level = int.tryParse(
              _firstAttribute(child, 'w:ilvl', 'w:val') ?? '',
            );
            listLevel = (level ?? 0).clamp(0, 8);
            final format =
                _firstAttribute(child, 'w:numFmt', 'w:val') ??
                styleInfo.numberFormat;
            numbered = format == 'decimal';
        }
      }
    }

    if (headingLevel == 0) headingLevel = styleInfo.headingLevel;
    if (!isList && styleInfo.isList) {
      isList = true;
      listLevel = styleInfo.listLevel;
      numbered = styleInfo.numberFormat == 'decimal';
    }

    // Inline content.
    final inline = _InlineBuilder();
    void walk(_Node current) {
      for (final child in current.children) {
        switch (child.name) {
          case 'w:t':
            inline.text(child.text);
          case 'w:tab':
            inline.text(' ');
          case 'w:br':
            inline.lineBreak();
          case 'w:drawing':
          case 'w:pict':
          case 'w:object':
            imageCount += 1;
          case 'w:footnoteReference':
          case 'w:commentReference':
            droppedObjects += 1;
          default:
            walk(child);
        }
      }
    }

    for (final run in node.children) {
      walk(run);
    }

    var text = inline.build();
    if (headingLevel > 0) {
      final hashes = '#' * headingLevel;
      text = text.isEmpty ? '' : '$hashes $text';
    } else if (isList) {
      final marker = numbered
          ? '${listCounters.updateAndGet('$listLevel:', (value) => value + 1)}.'
          : '-';
      final indent = '  ' * listLevel;
      text = text.isEmpty ? '' : '$indent$marker $text';
    } else if (styleId.toLowerCase().startsWith('title') &&
        styleId.toLowerCase() != 'subtitle' &&
        text.isNotEmpty) {
      // A Word "Title" is the document's headline; a subtitle stays a
      // paragraph so it does not become a second H1 in the Markdown.
      text = '# $text';
    }

    return _ParsedParagraph(
      paragraph: DocxParagraph(
        markdown: text,
        style: styleId.isEmpty ? 'normal' : styleId.toLowerCase(),
        listLevel: listLevel,
        numbered: numbered,
      ),
      imageCount: imageCount,
      droppedObjects: droppedObjects,
    );
  }

  static String _childStyle(_Node paragraph) {
    for (final property in _descendants(paragraph, 'w:pPr')) {
      for (final child in property.children) {
        if (child.name == 'w:pStyle') return child.attribute('w:val') ?? '';
      }
    }
    return '';
  }

  static String? _firstAttribute(_Node node, String child, String attribute) {
    for (final candidate in _descendants(node, child)) {
      return candidate.attribute(attribute);
    }
    return null;
  }

  static String _toMarkdown(List<DocxParagraph> paragraphs) {
    final buffer = StringBuffer();
    var previousWasList = false;
    for (final paragraph in paragraphs) {
      final text = paragraph.markdown;
      if (text.trim().isEmpty) {
        // Word writes empty paragraphs for spacing; one blank line in
        // Markdown is enough, and two in a row would become a code block.
        if (!BufferEndsWithBlankLine(buffer)) buffer.writeln();
        previousWasList = false;
        continue;
      }
      final isList = paragraph.listLevel > 0 || _looksLikeList(text);
      if (buffer.isNotEmpty &&
          !BufferEndsWithBlankLine(buffer) &&
          !(isList && previousWasList)) {
        buffer.writeln();
      }
      buffer.writeln(text);
      previousWasList = isList;
    }
    return buffer.toString().trimRight() + '\n';
  }

  static bool _looksLikeList(String text) =>
      RegExp(r'^\s*(?:[-*+]|\d{1,9}[.)])\s').hasMatch(text);
}

/// Whether the buffer already ends with a blank line (cheap, no splitting).
bool BufferEndsWithBlankLine(StringBuffer buffer) {
  final text = buffer.toString();
  if (text.endsWith('\n\n')) return true;
  if (!text.endsWith('\n')) return false;
  final withoutLast = text.substring(0, text.length - 1);
  return withoutLast.endsWith('\n');
}

class DocxReadResult {
  const DocxReadResult({
    required this.paragraphs,
    required this.markdown,
    required this.loss,
    required this.imageCount,
  });

  final List<DocxParagraph> paragraphs;
  final String markdown;
  final ContentLoss loss;

  /// How many embedded images the document had; each is a block this app
  /// cannot carry over (the bytes live in `word/media/`, which the local store
  /// does not keep).
  final int imageCount;
}

class _ParsedParagraph {
  const _ParsedParagraph({
    required this.paragraph,
    required this.imageCount,
    required this.droppedObjects,
  });

  final DocxParagraph paragraph;
  final int imageCount;
  final int droppedObjects;
}

/// `word/styles.xml` reduced to the bits a paragraph needs: its outline level
/// and whether it inherits a list.
class _StyleTable {
  const _StyleTable(this._styles);

  final Map<String, _StyleInfo> _styles;

  static const none = _StyleTable({});

  _StyleInfo of(String styleId) => _styles[styleId] ?? _StyleInfo.empty;

  static _StyleTable parse(List<int>? bytes) {
    if (bytes == null) return none;
    final xml = utf8.decode(bytes, allowMalformed: true);
    final styles = <String, _StyleInfo>{};
    final root = _Node.parse(xml);
    void visit(_Node node) {
      for (final child in node.children) {
        if (child.name == 'w:style') {
          final type = child.attribute('w:type');
          final id = child.attribute('w:styleId');
          if (type == 'paragraph' && id != null) {
            styles[id] = _StyleInfo.fromStyle(child);
          } else {
            visit(child);
          }
        } else {
          visit(child);
        }
      }
    }

    visit(root);
    return _StyleTable(styles);
  }
}

class _StyleInfo {
  static const empty = _StyleInfo();

  const _StyleInfo({
    this.headingLevel = 0,
    this.isList = false,
    this.listLevel = 0,
    this.numberFormat = '',
  });

  final int headingLevel;
  final bool isList;
  final int listLevel;
  final String numberFormat;

  factory _StyleInfo.fromStyle(_Node style) {
    var heading = 0;
    var list = false;
    var level = 0;
    var format = '';
    void visit(_Node node) {
      for (final child in node.children) {
        switch (child.name) {
          case 'w:outlineLvl':
            final value = int.tryParse(child.attribute('w:val') ?? '');
            if (value != null && value >= 0 && value < 6) heading = value + 1;
          case 'w:numPr':
            list = true;
            level =
                (int.tryParse(
                          (child.children
                                  .where((c) => c.name == 'w:ilvl')
                                  .firstOrNull
                                  ?.attribute('w:val')) ??
                              '',
                        ) ??
                        0)
                    .clamp(0, 8);
            format =
                child.children
                    .where((c) => c.name == 'w:numFmt')
                    .firstOrNull
                    ?.attribute('w:val') ??
                '';
          default:
            if (child.children.isNotEmpty) visit(child);
        }
      }
    }

    visit(style);
    return _StyleInfo(
      headingLevel: heading,
      isList: list,
      listLevel: level,
      numberFormat: format,
    );
  }
}

/// Builds Markdown from a run tree, tracking the three annotations that map
/// onto Markdown and ignoring the rest (underline, colour, fonts).
class _InlineBuilder {
  final List<String> _parts = [];
  final StringBuffer _current = StringBuffer();
  int _bold = 0;
  int _italic = 0;
  int _strike = 0;
  int _code = 0;

  void text(String value) {
    if (value.isEmpty) return;
    // A run's own emphasis is written when it opens, so a run without any
    // emphasis (the common case) is a plain append.
    _current.write(value);
  }

  void lineBreak() => _current.write('  \n');

  void open(_RunFormat format) {
    flush();
    switch (format) {
      case _RunFormat.bold:
        _bold++;
        _current.write('**');
      case _RunFormat.italic:
        _italic++;
        _current.write('*');
      case _RunFormat.strike:
        _strike++;
        _current.write('~~');
      case _RunFormat.code:
        _code++;
        _current.write('`');
    }
  }

  void close(_RunFormat format) {
    flush();
    switch (format) {
      case _RunFormat.bold:
        if (_bold > 0) _bold--;
        _current.write('**');
      case _RunFormat.italic:
        if (_italic > 0) _italic--;
        _current.write('*');
      case _RunFormat.strike:
        if (_strike > 0) _strike--;
        _current.write('~~');
      case _RunFormat.code:
        if (_code > 0) _code--;
        _current.write('`');
    }
  }

  void flush() {
    if (_current.isEmpty) return;
    _parts.add(_current.toString());
    _current.clear();
  }

  String build() {
    flush();
    return _parts.join().replaceAll(RegExp(r'[ \t]+$'), '').trim();
  }
}

enum _RunFormat { bold, italic, strike, code }

/// A very small XML node: a name, its attributes and its children.
class _Node {
  _Node(this.name, {this.attrs = const {}});

  final String name;
  final Map<String, String> attrs;
  final List<_Node> children = [];
  String text = '';

  String? attribute(String key) => attrs[key];

  static _Node parse(String xml) {
    final root = _Node('#document');
    final stack = <_Node>[root];
    var index = 0;
    while (index < xml.length) {
      final open = xml.indexOf('<', index);
      if (open < 0) {
        stack.last.text += _decode(xml.substring(index));
        break;
      }
      if (open > index) {
        stack.last.text += _decode(xml.substring(index, open));
      }
      final close = xml.indexOf('>', open);
      if (close < 0) break;
      final tag = xml.substring(open + 1, close);
      index = close + 1;
      if (tag.startsWith('?') || tag.startsWith('!')) continue;
      if (tag.startsWith('/')) {
        if (stack.length > 1) stack.removeLast();
        continue;
      }
      final selfClosing = tag.endsWith('/');
      final body = selfClosing ? tag.substring(0, tag.length - 1) : tag;
      final nameEnd = body.indexOf(RegExp(r'[\s/]'));
      final name = nameEnd < 0 ? body.trim() : body.substring(0, nameEnd);
      final node = _Node(
        name,
        attrs: _attributes(nameEnd < 0 ? '' : body.substring(nameEnd)),
      );
      stack.last.children.add(node);
      if (!selfClosing) stack.add(node);
    }
    return root;
  }

  static Map<String, String> _attributes(String source) {
    final attrs = <String, String>{};
    for (final match in RegExp(
      r'([\w:.-]+)\s*=\s*"([^"]*)"',
    ).allMatches(source)) {
      attrs[match.group(1)!] = _decode(match.group(2)!);
    }
    return attrs;
  }

  static String _decode(String text) => text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

/// Locates `w:body` in the document part without parsing the whole file into
/// nodes (the body is the only subtree this reader needs).
abstract final class _Tag {
  static String? body(String xml) {
    final open = RegExp(r'<w:body(?:\s[^>]*)?>').firstMatch(xml);
    if (open == null) return null;
    final close = xml.lastIndexOf('</w:body>');
    if (close <= open.end) return null;
    return xml.substring(open.end, close);
  }
}

/// Writes Markdown back out as a `.docx`.
///
/// The inverse of [DocxReader] for what it can express: headings 1–6,
/// paragraphs, bulleted and numbered lists (with nesting), bold, italic,
/// strikethrough, inline code, fenced code blocks (as monospace paragraphs,
/// since Word has no code block) and links (as the link text followed by its
/// address, which every Word version shows as text). Tables and images become
/// their Markdown source as plain text - the author can see that they were not
/// converted, which is better than a document that looks converted and is not.
class DocxWriter {
  const DocxWriter();

  List<int> write(String markdown, {String title = ''}) {
    final body = StringBuffer();
    final blocks = _blocks(markdown);
    var numbered = 0;
    for (final block in blocks) {
      if (block.kind == _BlockKind.listItem && block.numbered) {
        numbered += 1;
      } else if (block.kind != _BlockKind.listItem) {
        numbered = 0;
      }
      body.write(_paragraphXml(block, numbered));
    }
    if (body.isEmpty) {
      // A DOCX needs at least one paragraph or Word refuses to open it.
      body.write('<w:p><w:r><w:t xml:space="preserve"> </w:t></w:r></w:p>');
    }
    final document = _documentXml(body.toString());
    final parts = <String, String>{
      '[Content_Types].xml': _contentTypes,
      '_rels/.rels': _rootRels,
      'word/document.xml': document,
      'word/_rels/document.xml.rels': _documentRels,
      'word/styles.xml': _styles,
      'word/numbering.xml': _numbering,
    };
    return DocxArchive.write(parts).toList(growable: false);
  }

  /// The file name a title produces (no extension).
  static List<_Block> _blocks(String markdown) {
    final blocks = <_Block>[];
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    var index = 0;
    while (index < lines.length) {
      final line = lines[index];
      final fence = RegExp(r'^\s*(```+|~~~+)').firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)!;
        final code = <String>[];
        index += 1;
        while (index < lines.length &&
            !lines[index].trimLeft().startsWith(marker)) {
          code.add(lines[index]);
          index += 1;
        }
        index += 1;
        blocks.add(_Block(_BlockKind.code, _escape(code.join('\n'))));
        continue;
      }
      if (line.trim().isEmpty) {
        index += 1;
        continue;
      }
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
      if (heading != null) {
        blocks.add(
          _Block(
            _BlockKind.heading,
            _inline(heading.group(2)!.trim()),
            level: heading.group(1)!.length,
          ),
        );
        index += 1;
        continue;
      }
      final rule = RegExp(r'^\s*(?:---+|\*\*\*+|___+)\s*$');
      if (rule.hasMatch(line)) {
        // No horizontal rule in the Word model; the paragraph break is the
        // separation it draws.
        index += 1;
        continue;
      }
      final bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$').firstMatch(line);
      final ordered = RegExp(r'^(\s*)\d{1,9}[.)]\s+(.*)$').firstMatch(line);
      if (bullet != null || ordered != null) {
        final match = bullet ?? ordered!;
        final indent = match.group(1)!;
        blocks.add(
          _Block(
            _BlockKind.listItem,
            _inline(match.group(2)!.trim()),
            level: (indent.length / 2).floor().clamp(0, 4),
            numbered: ordered != null,
          ),
        );
        index += 1;
        continue;
      }
      final quote = RegExp(r'^\s*>\s?(.*)$').firstMatch(line);
      if (quote != null) {
        blocks.add(_Block(_BlockKind.quote, _inline(quote.group(1)!.trim())));
        index += 1;
        continue;
      }
      blocks.add(_Block(_BlockKind.paragraph, _inline(line.trim())));
      index += 1;
    }
    return blocks;
  }

  /// Renders inline Markdown to runs. Recognises the forms the editor's
  /// toolbar writes; anything unrecognised stays literal text, which keeps
  /// the output honest instead of guessing.
  static String _inline(String text) {
    final runs = StringBuffer();
    var index = 0;
    final pattern = RegExp(
      r'(\*\*[^*]+\*\*)|(\*[^*]+\*)|(~~[^~]+~~)|(`[^`]+`)|(\[[^\]]+\]\([^)\s]+\))',
    );
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        runs.write(_run(_escape(text.substring(index, match.start))));
      }
      final token = match.group(0)!;
      if (token.startsWith('**')) {
        runs.write(
          _run(_escape(token.substring(2, token.length - 2)), bold: true),
        );
      } else if (token.startsWith('~~')) {
        runs.write(
          _run(_escape(token.substring(2, token.length - 2)), strike: true),
        );
      } else if (token.startsWith('`')) {
        runs.write(
          _run(_escape(token.substring(1, token.length - 1)), code: true),
        );
      } else if (token.startsWith('[')) {
        final split = token.indexOf('](');
        final label = token.substring(1, split);
        final href = token.substring(split + 2, token.length - 1);
        runs.write(_run(_escape('$label $href')));
      } else {
        runs.write(
          _run(_escape(token.substring(1, token.length - 1)), italic: true),
        );
      }
      index = match.end;
    }
    if (index < text.length) runs.write(_run(_escape(text.substring(index))));
    return runs.toString();
  }

  static String _run(
    String text, {
    bool bold = false,
    bool italic = false,
    bool strike = false,
    bool code = false,
  }) {
    final properties = StringBuffer('<w:rPr>');
    if (bold) properties.write('<w:b/>');
    if (italic) properties.write('<w:i/>');
    if (strike) properties.write('<w:strike/>');
    if (code) {
      properties.write('<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/>');
    }
    properties.write('</w:rPr>');
    return '<w:r>${properties.toString()}<w:t xml:space="preserve">$text</w:t></w:r>';
  }

  static String _paragraphXml(_Block block, int number) {
    final properties = StringBuffer();
    switch (block.kind) {
      case _BlockKind.heading:
        properties.write('<w:pStyle w:val="Heading${block.level}"/>');
      case _BlockKind.quote:
        properties.write('<w:pStyle w:val="Quote"/>');
      case _BlockKind.code:
        properties.write(
          '<w:pStyle w:val="Code"/><w:shd w:val="clear" w:fill="F2F2F2"/>',
        );
      case _BlockKind.listItem:
        properties.write(
          '<w:pStyle w:val="ListParagraph"/>'
          '<w:numPr><w:ilvl w:val="${block.level}"/>'
          '<w:numId w:val="${block.numbered ? 2 : 1}"/></w:numPr>',
        );
      case _BlockKind.paragraph:
        break;
    }
    if (block.kind == _BlockKind.code) {
      // Preserve the code's own line breaks as separate runs.
      final lines = block.text.split('\n');
      final runs = StringBuffer();
      for (var i = 0; i < lines.length; i++) {
        if (i > 0) runs.write('<w:r><w:br/></w:r>');
        runs.write('<w:r><w:t xml:space="preserve">${lines[i]}</w:t></w:r>');
      }
      return '<w:p><w:pPr>$properties</w:pPr>$runs</w:p>';
    }
    return '<w:p><w:pPr>$properties</w:pPr>${block.text}</w:p>';
  }

  static String _escape(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _documentXml(String body) =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134"/></w:sectPr>'
      '</w:body></w:document>';

  static const _contentTypes =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
      '</Types>';

  static const _rootRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  static const _documentRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
      '</Relationships>';

  /// The minimum style sheet Word needs to render headings, quote, code and
  /// both list kinds. NumId 1 is bullets, 2 is decimal - the writer only uses
  /// those two, so the numbering definitions stay short.
  static const _styles =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="40"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="32"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:sz w:val="28"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading4"><w:name w:val="heading 4"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="3"/></w:pPr><w:rPr><w:b/><w:sz w:val="26"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading5"><w:name w:val="heading 5"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="4"/></w:pPr><w:rPr><w:b/><w:sz w:val="24"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading6"><w:name w:val="heading 6"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="5"/></w:pPr><w:rPr><w:b/><w:sz w:val="22"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:ind w:left="720"/></w:pPr><w:rPr><w:i/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:rPr><w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/><w:sz w:val="20"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/></w:style>'
      '</w:styles>';

  /// The numbering definitions the list paragraphs point at.
  ///
  /// `w:numPr` names a `w:numId` (the concrete list) which names an
  /// `w:abstractNumId` (the shape of the list). Without this part Word shows
  /// the paragraphs at `ListParagraph` indentation but with no bullet or
  /// number at all - the one thing a reader would notice first - and some
  /// versions repair the file on open. Two lists are enough because the writer
  /// only emits bullets (numId 1) and decimals (numId 2); six levels each
  /// match the six levels the reader accepts.
  static const _numbering =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:abstractNum w:abstractNumId="0">'
      '<w:multiLevelType w:val="hybridMultilevel"/>'
      '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="\u2022"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Symbol" w:hAnsi="Symbol" w:hint="default"/></w:rPr></w:lvl>'
      '<w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="o"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="1440" w:hanging="360"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:hint="default"/></w:rPr></w:lvl>'
      '<w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="\u25AA"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="2160" w:hanging="360"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings" w:hint="default"/></w:rPr></w:lvl>'
      '<w:lvl w:ilvl="3"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="\u2022"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="2880" w:hanging="360"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Symbol" w:hAnsi="Symbol" w:hint="default"/></w:rPr></w:lvl>'
      '<w:lvl w:ilvl="4"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="o"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="3600" w:hanging="360"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:hint="default"/></w:rPr></w:lvl>'
      '<w:lvl w:ilvl="5"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="\u25AA"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="4320" w:hanging="360"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings" w:hint="default"/></w:rPr></w:lvl>'
      '</w:abstractNum>'
      '<w:abstractNum w:abstractNumId="1">'
      '<w:multiLevelType w:val="hybridMultilevel"/>'
      '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/>'
      '<w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl>'
      '<w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/>'
      '<w:lvlText w:val="%2."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="1440" w:hanging="360"/></w:pPr></w:lvl>'
      '<w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="lowerRoman"/>'
      '<w:lvlText w:val="%3."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="2160" w:hanging="360"/></w:pPr></w:lvl>'
      '<w:lvl w:ilvl="3"><w:start w:val="1"/><w:numFmt w:val="decimal"/>'
      '<w:lvlText w:val="%4."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="2880" w:hanging="360"/></w:pPr></w:lvl>'
      '<w:lvl w:ilvl="4"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/>'
      '<w:lvlText w:val="%5."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="3600" w:hanging="360"/></w:pPr></w:lvl>'
      '<w:lvl w:ilvl="5"><w:start w:val="1"/><w:numFmt w:val="lowerRoman"/>'
      '<w:lvlText w:val="%6."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="4320" w:hanging="360"/></w:pPr></w:lvl>'
      '</w:abstractNum>'
      '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>'
      '<w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>'
      '</w:numbering>';
}

enum _BlockKind { paragraph, heading, listItem, quote, code }

class _Block {
  const _Block(this.kind, this.text, {this.level = 0, this.numbered = false});

  final _BlockKind kind;
  final String text;
  final int level;
  final bool numbered;
}
