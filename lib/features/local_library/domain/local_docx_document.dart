import 'dart:typed_data';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_docx_package.dart';
import 'package:markdown/markdown.dart' as md;

/// The Local library written out as a Word document.
///
/// One whole library is one `.docx`: the same convention [LocalArticleCodec]
/// uses for every other export format (ADR 0008), so the author chooses a
/// *shape*, not a scope, and picks one file up from the share sheet. Articles
/// are separated by a page break and each starts with a Title paragraph, because
/// Word has no notion of "a library of articles" and pretending otherwise would
/// mean inventing structure a reader cannot see.
///
/// What the format cannot hold is listed in [LocalDocxExport.notes] rather than
/// quietly omitted: images referenced from a body (their bytes live on someone
/// else's server, and this export fetches nothing), the folder an article was
/// filed in, and the timestamps. Tags *are* written - as a trailing line inside
/// the article, which is the only place a Word document has for them - and the
/// ADR records what that costs on the way back in.
///
/// The body is parsed with the same Markdown grammar the app renders with
/// (`ExtensionSet.gitHubFlavored`, as in `notion_markdown.dart`), so a document
/// this writes from an article the app can display is a document whose structure
/// the author already saw. Anything the parser hands back that has no Word
/// counterpart is flattened **and reported**, never dropped in silence.
class LocalDocxExport {
  const LocalDocxExport({required this.bytes, required this.notes});

  final Uint8List bytes;

  /// What the file does not hold, one entry per distinct loss.
  final List<ConversionNote> notes;
}

/// The part names a `.docx` is expected to carry, exported so the reader this
/// format eventually needs can look for the same paths instead of guessing.
const String kLocalDocxContentTypesPart = '[Content_Types].xml';
const String kLocalDocxRelsPart = '_rels/.rels';
const String kLocalDocxDocumentRelPart = 'word/_rels/document.xml.rels';
const String kLocalDocxDocumentPart = 'word/document.xml';
const String kLocalDocxStylesPart = 'word/styles.xml';
const String kLocalDocxNumberingPart = 'word/numbering.xml';
const String kLocalDocxCorePropertiesPart = 'docProps/core.xml';

/// The content type Word resolves a `.docx` by, and the MIME a share target is
/// told about.
/// The content type `[Content_Types].xml` records for the main document part.
/// It is *not* the package's MIME type below: `main+xml` is what tells Word this
/// is the document body of a word-processing package.
const String kLocalDocxDocumentContentType =
    'application/vnd.openxmlformats-officedocument'
    '.wordprocessingml.document.main+xml';

const String kLocalDocxContentType =
    'application/vnd.openxmlformats-officedocument'
    '.wordprocessingml.document';

const String _wNamespace =
    'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const String _rNamespace =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const String _relationshipNamespace =
    'http://schemas.openxmlformats.org/package/2006/relationships';

/// Builds the package.
///
/// Pure: no file system, no clock beyond [now], so the bytes and the loss list
/// stay unit-testable - the split `buildLocalLibraryExport` already uses.
LocalDocxExport buildLocalLibraryDocx(
  List<LocalArticle> articles, {
  required DateTime now,
}) {
  final links = _ExternalLinks();
  final body = StringBuffer();
  final notes = <ConversionNote>[];
  var droppedImages = 0;
  var flattened = 0;

  for (var index = 0; index < articles.length; index++) {
    final article = articles[index];
    if (index > 0) body.write(_pageBreak());
    body.write(_paragraph('Title', [_inlineText(article.title)]));
    final summary = article.summary.trim();
    if (summary.isNotEmpty) {
      body.write(_paragraph('Subtitle', [_inlineText(summary)]));
    }
    final counters = _Counters();
    body.write(
      _blocks(_parse(article.body), links, counters, indent: 0, numberId: null),
    );
    final tags = [
      for (final tag in article.tags)
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
    if (tags.isNotEmpty) {
      body.write(_paragraph(null, [_inlineText('标签：${tags.join(' · ')}')]));
    }
    droppedImages += counters.images;
    flattened += counters.flattened;
  }

  if (droppedImages > 0) {
    notes.add(
      ConversionNote(
        ConversionNoteCode.mediaDropped,
        '$droppedImages image reference(s) were left behind: the exporter '
        'fetches nothing',
      ),
    );
  }
  if (flattened > 0) {
    notes.add(
      ConversionNote(
        ConversionNoteCode.formatFlattened,
        '$flattened block(s) Word has no shape for, written as plain text',
      ),
    );
  }
  final filed = articles.where((article) => article.folder != null).length;
  final tagged = articles.where((article) => article.tags.isNotEmpty).length;
  if (filed > 0 || tagged > 0) {
    notes.add(
      ConversionNote(
        ConversionNoteCode.metadataDropped,
        '$filed article(s) lost their folder; $tagged kept tags as a text '
        'line only',
      ),
    );
  }

  final parts = <LocalDocxPart>[
    LocalDocxPart(name: kLocalDocxContentTypesPart, text: _contentTypes()),
    LocalDocxPart(name: kLocalDocxRelsPart, text: _packageRelationships()),
    LocalDocxPart(
      name: kLocalDocxDocumentRelPart,
      text: links.relationshipsXml(),
    ),
    LocalDocxPart(
      name: kLocalDocxDocumentPart,
      text: _document(body.toString()),
    ),
    LocalDocxPart(name: kLocalDocxStylesPart, text: _styles()),
    LocalDocxPart(name: kLocalDocxNumberingPart, text: _numbering()),
    LocalDocxPart(
      name: kLocalDocxCorePropertiesPart,
      text: _coreProperties(articles, now),
    ),
  ];
  return LocalDocxExport(
    bytes: buildLocalDocxPackage(parts, modified: now),
    notes: notes,
  );
}

// ---------------------------------------------------------------- the mapping

/// The grammar the app renders with, so no second Markdown interpretation is
/// introduced for one export format.
List<md.Node> _parse(String source) {
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  try {
    return document.parseLines(source.replaceAll('\r\n', '\n').split('\n'));
  } on Object {
    // The app's own renderer treats a parse failure the same way
    // (`markdown_body.dart`), and one bad body may not cost the author the
    // export of every other article: fall back to the raw text, which the block
    // writer flattens and counts as a loss instead of losing.
    return [md.Text(source)];
  }
}

class _Counters {
  int images = 0;
  int flattened = 0;
}

/// Block-level nodes, in order.
///
/// [numberId] is the Word list this paragraph belongs to (`1` bullets, `2`
/// decimal); null means the node is not a list item. Word numbering is carried by
/// the paragraph, not by an enclosing element, which is why recursion passes the
/// number down instead of wrapping the items.
String _blocks(
  List<md.Node> nodes,
  _ExternalLinks links,
  _Counters counters, {
  required int indent,
  required String? numberId,
}) {
  final out = StringBuffer();
  for (final node in nodes) {
    if (node is! md.Element) {
      final text = node.textContent.trim();
      if (text.isNotEmpty) {
        counters.flattened++;
        out.write(_paragraph(null, [_inlineText(text)]));
      }
      continue;
    }
    switch (node.tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final level = node.tag.substring(1);
        out.write(
          _paragraph(
            'Heading$level',
            _inline(node.children ?? const [], links, counters),
          ),
        );
      case 'p':
        out.write(
          _paragraph(null, _inline(node.children ?? [], links, counters)),
        );
      case 'ul':
      case 'ol':
        out.write(
          _blocks(
            node.children ?? const [],
            links,
            counters,
            indent: indent,
            numberId: node.tag == 'ol' ? '2' : '1',
          ),
        );
      case 'li':
        out.write(_listItem(node, links, counters, indent, numberId));
      case 'blockquote':
        out.write(
          _paragraph('Quote', _inline(node.children ?? [], links, counters)),
        );
      case 'pre':
        out.write(_codeBlock(node, counters));
      case 'table':
        out.write(_table(node, links, counters));
      case 'hr':
        out.write(_rule());
      default:
        // A construct with no Word counterpart: keep its words, count the loss,
        // and let the report say how many were flattened.
        counters.flattened++;
        out.write(
          _blocks(
            node.children ?? const [],
            links,
            counters,
            indent: indent,
            numberId: numberId,
          ),
        );
    }
  }
  return out.toString();
}

String _listItem(
  md.Element item,
  _ExternalLinks links,
  _Counters counters,
  int indent,
  String? numberId,
) {
  final children = item.children ?? const <md.Node>[];
  final level = indent.clamp(0, 8);
  final runs = <String>[];
  var checkbox = '';
  for (final child in children) {
    if (child is md.Element && (child.tag == 'ul' || child.tag == 'ol')) {
      // A nested list is its own run of paragraphs after this one; Word takes
      // the deeper `ilvl` on the child items themselves, so this item keeps its
      // own level and the children are emitted by `nested` below.
      continue;
    }
    if (child is md.Element && child.tag == 'input') {
      // GitHub task lists: Word has no checkbox without a content control, so
      // the mark becomes the text the author wrote and the loss is counted.
      final checked = child.attributes.containsKey('checked');
      checkbox = checked ? '[x] ' : '[ ] ';
      counters.flattened++;
      continue;
    }
    runs.addAll(_inline([child], links, counters));
  }
  final number = numberId ?? '1';
  final properties =
      '<w:pPr><w:pStyle w:val="ListParagraph"/>'
      '<w:numPr><w:ilvl w:val="$level"/><w:numId w:val="$number"/></w:numPr>'
      '</w:pPr>';
  final nested = [
    for (final child in children)
      if (child is md.Element && (child.tag == 'ul' || child.tag == 'ol'))
        _blocks(
          child.children ?? const [],
          links,
          counters,
          indent: (indent + 1).clamp(0, 8),
          numberId: child.tag == 'ol' ? '2' : '1',
        ),
  ].join();
  return '<w:p>$properties$checkbox${runs.join()}</w:p>$nested';
}

String _codeBlock(md.Element block, _Counters counters) {
  final children = block.children;
  final code = children == null || children.isEmpty
      ? block.textContent
      : children.first.textContent;
  final lines = code.replaceAll('\r\n', '\n').split('\n');
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  final runs = <String>[
    for (var i = 0; i < lines.length; i++)
      '${i == 0 ? '' : '<w:br/>'}<w:r><w:rPr>${_monoRunProperties()}</w:rPr>'
          '<w:t xml:space="preserve">${_escape(lines[i])}</w:t></w:r>',
  ];
  final only = children == null || children.isEmpty ? null : children.first;
  final hint = only is md.Element ? only.attributes['class'] ?? '' : '';
  if (hint.startsWith('language-')) {
    // The language hint has nowhere to go: Word styles are named, not typed.
    counters.flattened++;
  }
  return _paragraph('CodeBlock', runs);
}

String _table(md.Element table, _ExternalLinks links, _Counters counters) {
  // The parser groups rows under `thead`/`tbody`, and a header row is the one
  // piece of meaning a Markdown table carries that its cells do not: it is lost
  // silently unless it is written down as formatting.
  final rows = <_TableRow>[
    for (final node in table.children ?? const <md.Node>[])
      if (node is md.Element)
        for (final row in _rowsOf(node))
          _TableRow(row: row, header: _isHeaderRow(node, row)),
  ];
  if (rows.isEmpty) {
    counters.flattened++;
    return _paragraph(null, _inline(table.children ?? [], links, counters));
  }
  var columns = 0;
  for (final entry in rows) {
    final wide = _cells(entry.row).length;
    if (wide > columns) columns = wide;
  }
  final width = columns == 0 ? 0 : (9350 / columns).floor();
  final grid = List<String>.filled(columns, '<w:gridCol w:w="$width"/>').join();
  final body = StringBuffer();
  for (final entry in rows) {
    final cells = <String>[];
    for (final cell in _cells(entry.row)) {
      // A header cell is bold because the author said "this column is labelled",
      // not because the style sheet happens to render `th` that way; body cells
      // keep whatever marks their own text carries, and nothing else.
      final runs = _inline(
        cell.children ?? const [],
        links,
        counters,
        bold: entry.header,
      );
      cells.add(_cell(width, runs.join(), _alignOf(cell)));
    }
    // The parser already normalises every row to the declared column count, so
    // this only ever fires for a hand-built tree; either way a short row must not
    // be narrower than the grid it belongs to.
    while (cells.length < columns) {
      cells.add(_cell(width, '', null));
    }
    final properties = entry.header ? '<w:trPr><w:tblHeader/></w:trPr>' : '';
    body.write('<w:tr>$properties${cells.join()}</w:tr>');
  }
  return '<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/>'
      '<w:tblW w:type="dxa" w:w="9350"/></w:tblPr><w:tblGrid>$grid</w:tblGrid>'
      '$body</w:tbl>';
}

/// One table cell, at the table's uniform width. A column alignment survives as
/// the cell paragraph's justification, because `|:---:|` is author intent too and
/// Word can hold it; nothing else about the cell's shape is invented here.
String _cell(int width, String runs, String? align) {
  final properties = align == null
      ? ''
      : '<w:pPr><w:jc w:val="$align"/></w:pPr>';
  return '<w:tc><w:tcPr><w:tcW w:type="dxa" w:w="$width"/></w:tcPr>'
      '<w:p>$properties$runs</w:p></w:tc>';
}

/// The cell's declared alignment, in Word's spelling. `left` and `right` are the
/// `w:jc` values Word documents already use, so no translation is needed; an
/// unaligned column returns null rather than a default, because saying "this
/// column is centred" is not the same as saying nothing.
String? _alignOf(md.Element cell) {
  return switch (cell.attributes['align']) {
    'center' => 'center',
    'right' => 'right',
    'left' => 'left',
    _ => null,
  };
}

/// A row the author meant as a label row: either the parser grouped it under
/// `thead`, or every one of its cells is a `th`.
bool _isHeaderRow(md.Element section, md.Element row) {
  if (section.tag == 'thead') return true;
  final cells = _cells(row);
  return cells.isNotEmpty && cells.every((cell) => cell.tag == 'th');
}

/// A row, and whether it is a header.
class _TableRow {
  const _TableRow({required this.row, required this.header});

  final md.Element row;
  final bool header;
}

/// The table rows under a `tr`, or under the `thead`/`tbody` that holds them.
List<md.Element> _rowsOf(md.Element node) {
  if (node.tag == 'tr') return [node];
  if (node.tag != 'thead' && node.tag != 'tbody') return const [];
  return [
    for (final row in node.children ?? const <md.Node>[])
      if (row is md.Element && row.tag == 'tr') row,
  ];
}

/// The `td`/`th` children of a row, in order.
List<md.Element> _cells(md.Element row) => [
  for (final node in row.children ?? const <md.Node>[])
    if (node is md.Element && (node.tag == 'td' || node.tag == 'th')) node,
];

String _rule() =>
    '<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" '
    'w:color="auto"/></w:pBdr></w:pPr></w:p>';

String _pageBreak() => '<w:p><w:r><w:br w:type="page"/></w:r></w:p>';

/// Inline nodes into Word runs, carrying the marks the format can express.
List<String> _inline(
  List<md.Node> nodes,
  _ExternalLinks links,
  _Counters counters, {
  bool bold = false,
  bool italic = false,
  bool strike = false,
  bool mono = false,
  String style = '',
}) {
  final out = <String>[];
  for (final node in nodes) {
    if (node is md.Text) {
      if (node.text.isEmpty) continue;
      out.add(_markedRun(node.text, bold, italic, strike, mono, style));
      continue;
    }
    if (node is! md.Element) {
      out.add(_markedRun(node.textContent, bold, italic, strike, mono, style));
      continue;
    }
    switch (node.tag) {
      case 'strong':
      case 'b':
        out.addAll(
          _marked(node, links, counters, true, italic, strike, mono, style),
        );
      case 'em':
      case 'i':
        out.addAll(
          _marked(node, links, counters, bold, true, strike, mono, style),
        );
      case 'del':
      case 'strike':
        out.addAll(
          _marked(node, links, counters, bold, italic, true, mono, style),
        );
      case 'code':
        out.add(
          _markedRun(node.textContent, bold, italic, strike, true, style),
        );
      case 'br':
        out.add('<w:r><w:br/></w:r>');
      case 'a':
        out.addAll(_hyperlink(node, links, counters, bold, italic, style));
      case 'img':
        // Nothing is fetched by an export, so the reference is reported instead
        // of becoming a broken drawing.
        counters.images++;
        final alt = node.attributes['alt']?.trim() ?? '';
        if (alt.isNotEmpty) out.add(_run('[$alt]', italic: true));
      default:
        out.addAll(
          _inline(
            node.children ?? const [],
            links,
            counters,
            bold: bold,
            italic: italic,
            strike: strike,
            mono: mono,
            style: style,
          ),
        );
    }
  }
  return out;
}

List<String> _hyperlink(
  md.Element link,
  _ExternalLinks links,
  _Counters counters,
  bool bold,
  bool italic,
  String style,
) {
  final target = link.attributes['href'] ?? '';
  if (target.isEmpty || target.startsWith('#')) {
    // An in-document anchor this writer cannot aim at: the words stay, the jump
    // is lost, and the flattening count is what the author hears about.
    counters.flattened++;
    return _inline(
      link.children ?? const [],
      links,
      counters,
      bold: bold,
      italic: italic,
      style: style,
    );
  }
  final id = links.add(target);
  // A `w:hyperlink` holds run-level content, so the runs are nested as they
  // are: the character style rides on each run rather than on a wrapper.
  final styled = _inline(
    link.children ?? const [],
    links,
    counters,
    bold: bold,
    italic: italic,
    style: _hyperlinkStyleName,
  );
  return ['<w:hyperlink r:id="$id">${styled.join()}</w:hyperlink>'];
}

/// A run with the marks the enclosing node carries, used by the inline walker so
/// each case states only the mark it adds.
List<String> _marked(
  md.Element node,
  _ExternalLinks links,
  _Counters counters,
  bool bold,
  bool italic,
  bool strike,
  bool mono,
  String style,
) {
  return _inline(
    node.children ?? const [],
    links,
    counters,
    bold: bold,
    italic: italic,
    strike: strike,
    mono: mono,
    style: style,
  );
}

String _markedRun(
  String text,
  bool bold,
  bool italic,
  bool strike,
  bool mono,
  String style,
) {
  return _run(
    text,
    bold: bold,
    italic: italic,
    strike: strike,
    mono: mono,
    style: style,
  );
}

String _run(
  String text, {
  bool bold = false,
  bool italic = false,
  bool strike = false,
  bool mono = false,
  String style = '',
}) {
  if (text.isEmpty) return '';
  final properties = StringBuffer();
  // Written in the order the schema fixes: rStyle, rFonts, then b, i, strike.
  // Word reads a run properties element leniently, but a validator does not, and
  // an out-of-order child is the kind of defect that shows up only in someone
  // else's reader.
  if (style.isNotEmpty) properties.write('<w:rStyle w:val="$style"/>');
  if (mono) properties.write(_monoRunProperties());
  if (bold) properties.write('<w:b/>');
  if (italic) properties.write('<w:i/>');
  if (strike) properties.write('<w:strike/>');
  final head = properties.isEmpty ? '' : '<w:rPr>$properties</w:rPr>';
  return '<w:r>$head<w:t xml:space="preserve">${_escape(text)}</w:t></w:r>';
}

String _inlineText(String text) => _run(text);

String _monoRunProperties() {
  return '<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas" w:cs="Consolas"/>';
}

String _paragraph(String? style, List<String> runs) {
  final properties = _paragraphProperties(style);
  return '<w:p>$properties${runs.join()}</w:p>';
}

String _paragraphProperties(String? style) {
  if (style == null) return '';
  return '<w:pPr><w:pStyle w:val="$style"/></w:pPr>';
}

String _escape(String value) {
  final out = StringBuffer();
  for (final unit in value.runes) {
    out.write(switch (unit) {
      0x26 => '&amp;',
      0x3c => '&lt;',
      0x3e => '&gt;',
      // Control characters are not representable in XML 1.0 at all; a body that
      // contains one is the author's stray keystroke, and the safest reading of
      // it is a space rather than a document Word refuses to open.
      < 0x20 => _keepControl(unit) ? String.fromCharCode(unit) : ' ',
      _ => String.fromCharCode(unit),
    });
  }
  return out.toString();
}

// ---------------------------------------------------------------- the package

class _ExternalLinks {
  final List<String> targets = [];

  /// rId1 and rId2 belong to `styles.xml` and `numbering.xml`, so the first
  /// hyperlink is rId3 - a collision here is a document whose styles silently
  /// point at a web page.
  String add(String target) {
    final existing = targets.indexOf(target);
    if (existing >= 0) return 'rId${existing + 3}';
    targets.add(target);
    return 'rId${targets.length + 2}';
  }

  String relationshipsXml() {
    final entries = [
      '<Relationship Id="rId1" Type="$_styleRelationshipType" Target="styles.xml"/>',
      '<Relationship Id="rId2" Type="$_numberingRelationshipType" Target="numbering.xml"/>',
      for (var i = 0; i < targets.length; i++)
        '<Relationship Id="rId${i + 3}" Type="$_hyperlinkRelationshipType" '
            'Target="${_escapeAttribute(targets[i])}" TargetMode="External"/>',
    ];
    return _xmlFile(
      '<Relationships xmlns="$_relationshipNamespace">${entries.join()}</Relationships>',
    );
  }
}

/// The character style name, kept as a constant because a misspelled style
/// renders as ordinary text rather than failing.
const String _hyperlinkStyleName = 'Hyperlink';

const String _styleRelationshipType =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles';
const String _numberingRelationshipType =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering';
const String _hyperlinkRelationshipType =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink';
const String _officeDocumentRelationshipType =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument';
const String _corePropertiesRelationshipType =
    'http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties';

String _escapeAttribute(String value) {
  return _escape(value).replaceAll('"', '&quot;');
}

/// Tab, line feed and carriage return are the only control characters XML 1.0
/// lets content carry.
bool _keepControl(int unit) {
  return unit == 0x09 || unit == 0x0a || unit == 0x0d;
}

String _xmlFile(String root) =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>$root';

String _contentTypes() => _xmlFile(
  '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
  '<Default Extension="rels" ContentType="application/vnd.openxmlformats-'
  'package.relationships+xml"/>'
  '<Default Extension="xml" ContentType="application/xml"/>'
  '<Override PartName="/$kLocalDocxDocumentPart" '
  'ContentType="$kLocalDocxDocumentContentType"/>'
  '<Override PartName="/$kLocalDocxStylesPart" ContentType="application/vnd.'
  'openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
  '<Override PartName="/$kLocalDocxNumberingPart" ContentType="application/vnd.'
  'openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
  '<Override PartName="/$kLocalDocxCorePropertiesPart" ContentType="application/'
  'vnd.openxmlformats-package.core-properties+xml"/>'
  '</Types>',
);

String _packageRelationships() => _xmlFile(
  '<Relationships xmlns="$_relationshipNamespace">'
  '<Relationship Id="rId1" Type="$_officeDocumentRelationshipType" '
  'Target="$kLocalDocxDocumentPart"/>'
  '<Relationship Id="rId2" Type="$_corePropertiesRelationshipType" '
  'Target="$kLocalDocxCorePropertiesPart"/>'
  '</Relationships>',
);

String _document(String body) => _xmlFile(
  '<w:document xmlns:w="$_wNamespace" xmlns:r="$_rNamespace">'
  '<w:body>$body'
  '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
  '<w:pgMar w:top="1417" w:right="1417" w:bottom="1417" w:left="1417" '
  'w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>'
  '</w:body></w:document>',
);

/// The styles named above, defined rather than assumed: a `w:pStyle` with no
/// matching definition renders as body text in every reader that is not Word.
String _styles() {
  String style(
    String id,
    String name,
    String properties, {
    String kind = 'paragraph',
  }) {
    return '<w:style w:type="$kind" w:styleId="$id"><w:name w:val="$name"/>'
        '$properties</w:style>';
  }

  return _xmlFile(
    '<w:styles xmlns:w="$_wNamespace">'
    '${style('Normal', 'Normal', '<w:qFormat/>')}'
    '${style('Title', 'Title', '<w:pPr><w:spacing w:after="240"/></w:pPr><w:rPr><w:b/><w:sz w:val="48"/></w:rPr>')}'
    '${style('Subtitle', 'Subtitle', '<w:pPr><w:spacing w:after="240"/></w:pPr><w:rPr><w:i/><w:color w:val="595959"/></w:rPr>')}'
    '${style('Heading1', 'heading 1', '<w:pPr><w:spacing w:before="320" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="32"/></w:rPr>')}'
    '${style('Heading2', 'heading 2', '<w:pPr><w:spacing w:before="280" w:after="120"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="28"/></w:rPr>')}'
    '${style('Heading3', 'heading 3', '<w:pPr><w:spacing w:before="240" w:after="120"/><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:sz w:val="24"/></w:rPr>')}'
    '${style('Heading4', 'heading 4', '<w:pPr><w:outlineLvl w:val="3"/></w:pPr><w:rPr><w:b/><w:sz w:val="22"/></w:rPr>')}'
    '${style('Heading5', 'heading 5', '<w:pPr><w:outlineLvl w:val="4"/></w:pPr><w:rPr><w:b/><w:i/></w:rPr>')}'
    '${style('Heading6', 'heading 6', '<w:pPr><w:outlineLvl w:val="5"/></w:pPr><w:rPr><w:i/></w:rPr>')}'
    '${style('Quote', 'Quote', '<w:pPr><w:pBdr><w:left w:val="single" w:sz="6" w:space="9" w:color="BFBFBF"/></w:pBdr><w:ind w:left="425"/></w:pPr><w:rPr><w:i/><w:color w:val="404040"/></w:rPr>')}'
    '${style('CodeBlock', 'Code Block', '<w:pPr><w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/></w:pPr><w:rPr>${_monoRunProperties()}<w:sz w:val="20"/></w:rPr>')}'
    '${style('ListParagraph', 'List Paragraph', '<w:pPr><w:ind w:left="720"/><w:contextualSpacing/></w:pPr>')}'
    '${style('Hyperlink', 'Hyperlink', '<w:rPr><w:color w:val="0563C1"/>'
        '<w:u w:val="single"/></w:rPr>', kind: 'character')}'
    '${style('TableGrid', 'Table Grid', '<w:tblPr><w:tblBorders>'
        '<w:top w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
        '<w:left w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
        '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
        '<w:right w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
        '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
        '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
        '</w:tblBorders></w:tblPr>', kind: 'table')}'
    '</w:styles>',
  );
}

/// The bullet marks Word's own list library walks through by depth: a filled
/// round in Symbol, a hollow `o` in Courier New, a closed box in Wingdings.
///
/// The first and third are **private-use code points**, not the visible Unicode
/// bullets: a symbol font is addressed through `U+F000 + <font code>`, so
/// `U+F0B7` is Symbol's `0xB7` bullet and `U+F0A7` is Wingdings' `0xA7` box.
/// Writing `•` (U+2022) instead asks the reader to substitute a Unicode bullet
/// into a font that is not a text font, which is a rendering gamble; the two
/// values Word writes are not. Pandoc's DOCX writer and Word's own default
/// numbering template both use these code points, and deeper levels repeat the
/// three - past the third level the indent carries the distinction anyway.
const List<String> _bulletGlyphs = ['\u{F0B7}', 'o', '\u{F0A7}'];

/// The font each mark in [_bulletGlyphs] needs, index by index: `o` is only a
/// bullet because Courier New draws it as one, and the two private-use marks
/// draw as nothing at all outside their own faces.
const List<String> _bulletFonts = ['Symbol', 'Courier New', 'Wingdings'];

/// The two list definitions this document offers, nine levels deep each.
///
/// Two lists are defined because Markdown has exactly two kinds: this is not an
/// arbitrary set of Word list formats, and a deeper nesting level reuses the same
/// definition with a bigger indent.
///
/// Word carries numbering on the paragraph (`w:numPr`: which definition, and how
/// deep), never on an enclosing element, which is why the mapping passes a
/// `numberId` down instead of wrapping items. Two things make a nested list
/// number correctly rather than plausibly:
///
/// * each level's `w:lvlText` names **its own** counter (`%1.`, `%2.`, `%3.`).
///   A level that reuses its parent's placeholder prints the parent's number at
///   every depth, so a third-level item looks like a first-level one;
/// * `w:start` is written out, and the format's own restart rule - a level
///   restarts when a shallower level advances - is left alone, which is what
///   makes the parent's sequence continue intact after a nested list ends.
///
/// Ordered and unordered levels live in separate definitions on purpose: a mixed
/// nest (`1.` containing `-`, or the reverse) then moves between definitions by
/// `numId` while `w:ilvl` keeps the depth, so neither kind can renumber the other.
String _numbering() {
  String level(int abstractId, int ilvl) {
    final bullet = abstractId == 0;
    final glyph = _bulletGlyphs[ilvl % _bulletGlyphs.length];
    final font = _bulletFonts[ilvl % _bulletFonts.length];
    final text = bullet ? glyph : '%${ilvl + 1}.';
    final indent = 720 * (ilvl + 1);
    // A bullet level names the face its mark lives in; a decimal level needs no
    // rPr at all, and inventing one would override the paragraph's own font.
    final runProps = bullet
        ? '<w:rPr><w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font" '
              'w:hint="default"/></w:rPr>'
        : '';
    return '<w:lvl w:ilvl="$ilvl"><w:start w:val="1"/>'
        '<w:numFmt w:val="${bullet ? 'bullet' : 'decimal'}"/>'
        '<w:lvlText w:val="$text"/><w:lvlJc w:val="left"/>'
        '<w:pPr><w:ind w:left="$indent" w:hanging="360"/></w:pPr>'
        '$runProps</w:lvl>';
  }

  String abstract(int id) =>
      '<w:abstractNum w:abstractNumId="$id">'
      '<w:multiLevelType w:val="multilevel"/>'
      '${[for (var i = 0; i < 9; i++) level(id, i)].join()}'
      '</w:abstractNum>';
  return _xmlFile(
    '<w:numbering xmlns:w="$_wNamespace">'
    '${abstract(0)}${abstract(1)}'
    '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>'
    '<w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>'
    '</w:numbering>',
  );
}

String _coreProperties(List<LocalArticle> articles, DateTime now) {
  final stamp = now.toUtc().toIso8601String().split('.').first;
  final title = articles.length == 1
      ? articles.single.title
      : 'Local library - ${articles.length} articles';
  return _xmlFile(
    '<cp:coreProperties '
    'xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/'
    'core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:dcterms="http://purl.org/dc/terms/" '
    'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
    '<dc:title>${_escape(title)}</dc:title>'
    '<dc:creator>Belog</dc:creator>'
    '<cp:lastModifiedBy>Belog</cp:lastModifiedBy>'
    '<dcterms:created xsi:type="dcterms:W3CDTF">${stamp}Z</dcterms:created>'
    '<dcterms:modified xsi:type="dcterms:W3CDTF">${stamp}Z</dcterms:modified>'
    '</cp:coreProperties>',
  );
}
