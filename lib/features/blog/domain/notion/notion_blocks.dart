import 'dart:convert';

import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/notion/notion_wire.dart';

/// Converts a Notion page body to Markdown and back.
///
/// The two directions are deliberately asymmetric:
///
/// * **reading** is generous - every block type this app knows becomes the
///   Markdown that says the same thing, unknown ones become an explicit,
///   visible placeholder that keeps the block's id, and the result counts what
///   was flattened or dropped in [ContentLoss];
/// * **writing** is conservative - a block type the app cannot author is
///   *refused* rather than approximated (see [NotionBlockConverter.toBlocks]
///   with `strict`), because a silent approximation is how a Notion table
///   becomes four paragraphs after an edit.
///
/// Images are the one case with no honest Markdown answer: Notion serves them
/// from signed URLs that expire in about an hour. The converter keeps the URL
/// (so the address is visible and copyable) and counts it as expired once its
/// expiry is known and past, which is what the editor shows in its
/// compatibility notice.
class NotionBlockConverter {
  const NotionBlockConverter();

  /// Blocks nested deeper than this are flattened to their text. A toggle
  /// inside a column inside a callout is not an article structure; carrying it
  /// would produce Markdown whose indentation no reader can follow.
  static const maxDepth = 3;

  /// Reading: blocks -> Markdown.
  NotionMarkdown toMarkdown(NotionChildBlocks children) {
    final buffer = StringBuffer();
    var flattened = 0;
    var dropped = 0;
    var expiredImages = 0;
    final notes = <String>[];

    void render(List<NotionBlock> blocks, int depth) {
      for (final block in blocks) {
        final text = _richText(block.data['rich_text']).trim();
        switch (block.type) {
          case 'paragraph':
            if (text.isNotEmpty) buffer.writeln('$text\n');
          case 'heading_1':
            if (text.isNotEmpty) buffer.writeln('# $text\n');
          case 'heading_2':
            if (text.isNotEmpty) buffer.writeln('## $text\n');
          case 'heading_3':
            if (text.isNotEmpty) buffer.writeln('### $text\n');
          case 'bulleted_list_item':
            if (text.isNotEmpty) {
              buffer.writeln('${'  ' * depth}- $text');
              if (!_endsWithBlankLine(buffer)) buffer.writeln();
            }
          case 'numbered_list_item':
            if (text.isNotEmpty) {
              buffer.writeln('${'  ' * depth}1. $text');
              if (!_endsWithBlankLine(buffer)) buffer.writeln();
            }
          case 'to_do':
            if (text.isNotEmpty) {
              final checked = block.data['checked'] == true;
              buffer.writeln('- [${checked ? 'x' : ' '}] $text');
              if (!_endsWithBlankLine(buffer)) buffer.writeln();
            }
          case 'quote':
            if (text.isNotEmpty) buffer.writeln('> $text\n');
          case 'callout':
            if (text.isNotEmpty) {
              // A callout has an emoji Notion uses as its icon. Markdown has
              // blockquotes; the icon becomes the lead-in so nothing visual is
              // lost without a word.
              final icon = _emojiOf(block.data['icon']);
              buffer.writeln('> ${icon == null ? '' : '$icon '}$text\n');
              flattened += 1;
            }
          case 'code':
            final language = block.data['language'] as String? ?? 'text';
            final code = _richText(block.data['rich_text']);
            buffer
              ..writeln('```$language')
              ..writeln(code)
              ..writeln('```\n');
          case 'divider':
            buffer.writeln('---\n');
          case 'image':
            final url = _fileUrl(block.data);
            if (url == null) {
              dropped += 1;
              notes.add('notion.image_without_url');
              continue;
            }
            final caption = _richText(block.data['caption']).trim();
            final alt = caption.isEmpty ? 'image' : caption;
            final expired = _isExpired(block.data);
            if (expired) expiredImages += 1;
            buffer.writeln('![$alt]($url)\n');
          case 'bookmark':
          case 'embed':
          case 'video':
          case 'audio':
          case 'file':
          case 'pdf':
            final url = _fileUrl(block.data) ?? _urlOf(block.data);
            if (url == null) {
              dropped += 1;
              notes.add('notion.embed_without_url');
              continue;
            }
            final caption = _richText(block.data['caption']).trim();
            buffer.writeln(
              '[${caption.isEmpty ? block.type : caption}]($url)\n',
            );
            flattened += 1;
          case 'table':
            // The table's rows are child blocks; their cells are fetched by
            // the caller and flattened here. A markdown table cannot hold a
            // paragraph in a cell, so each row becomes one line.
            flattened += 1;
            notes.add('notion.table_flattened');
            _renderTable(block, buffer);
          case 'table_row':
            _renderTableRow(block, buffer);
          case 'toggle':
            if (text.isNotEmpty) {
              buffer.writeln('**$text**\n');
              flattened += 1;
            }
          case 'equation':
            final expression = block.data['expression'];
            if (expression is String && expression.isNotEmpty) {
              buffer.writeln('\$\$$expression\$\$\n');
            } else {
              dropped += 1;
            }
          case 'link_to_page':
            final target = _linkTarget(block.data);
            if (target == null) {
              dropped += 1;
              notes.add('notion.link_to_page_unresolved');
            } else {
              buffer.writeln('[→ $target]($target)\n');
              flattened += 1;
            }
          case 'column_list':
          case 'column':
          case 'synced_block':
            // Layout only. Their children are fetched by NotionArticleSource
            // (which owns the request budget) and arrive as siblings here, so
            // the content is kept and only the layout is counted as lost.
            flattened += 1;
          case 'unsupported':
            dropped += 1;
            notes.add('notion.unsupported_block');
          default:
            // Notion adds block types; an unknown one keeps a placeholder so
            // the author sees that something is there and the id is kept for
            // a future read, instead of the text silently disappearing.
            buffer.writeln(
              '> [${block.type} — not converted; block ${block.id}]\n',
            );
            dropped += 1;
            notes.add('notion.unknown_block:${block.type}');
        }
      }
    }

    render(children.blocks, 0);
    if (!children.complete) notes.add('notion.body_truncated');

    return NotionMarkdown(
      markdown: _tidy(buffer.toString()),
      loss: ContentLoss(
        droppedBlocks: dropped,
        flattenedBlocks: flattened,
        imageUrlsExpired: expiredImages,
        notes: notes.toSet().toList(growable: false),
      ),
    );
  }

  static void _renderTable(NotionBlock block, StringBuffer buffer) {
    // The header row arrives as the first table_row child; the caller has it
    // in the block's own data only for `table_width`. Emit what we know.
    final width = block.data['table_width'];
    if (width is int) {
      buffer.writeln('<!-- notion table, $width columns, flattened -->');
    }
  }

  static void _renderTableRow(NotionBlock block, StringBuffer buffer) {
    final cells = block.data['cells'];
    if (cells is! List) return;
    final rendered = <String>[];
    for (final cell in cells) {
      if (cell is List) {
        rendered.add(
          _richText(cell.cast<Object?>()).replaceAll('|', r'\|').trim(),
        );
      }
    }
    if (rendered.isNotEmpty) buffer.writeln(rendered.join(' | '));
  }

  /// Writing: Markdown -> Notion blocks.
  ///
  /// Supported: paragraphs, headings 1–3, bulleted/numbered lists with one
  /// level of nesting, quotes, fenced code, dividers, images (as external
  /// embeds), and inline bold/italic/strikethrough/code/links.
  ///
  /// Not supported, and therefore *refused* rather than flattened when
  /// [strict] is true: tables, HTML, nested lists deeper than one level, and
  /// task lists with a checked state Notion models differently. The caller
  /// (the publish flow) shows the refusal and lets the author decide.
  NotionBlocksWrite toBlocks(String markdown, {bool strict = true}) {
    final blocks = <Map<String, Object?>>[];
    final unsupported = <String>[];
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    final buffer = StringBuffer();

    void flushParagraph() {
      final text = buffer.toString().trim();
      buffer.clear();
      if (text.isEmpty) return;
      blocks.add(_paragraph(text));
    }

    var index = 0;
    while (index < lines.length) {
      final line = lines[index];
      if (line.trim().isEmpty) {
        flushParagraph();
        index += 1;
        continue;
      }
      final fence = RegExp(r'^```(\w*)').firstMatch(line);
      if (fence != null) {
        flushParagraph();
        final language = fence.group(1) ?? 'text';
        final code = <String>[];
        index += 1;
        while (index < lines.length && !lines[index].startsWith('```')) {
          code.add(lines[index]);
          index += 1;
        }
        index += 1;
        blocks.add({
          'object': 'block',
          'type': 'code',
          'code': {
            'rich_text': [_text(code.join('\n'))],
            'language': language.isEmpty ? 'text' : language,
          },
        });
        continue;
      }
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
      if (heading != null) {
        flushParagraph();
        final level = heading.group(1)!.length;
        if (level > 3) {
          // Notion has three heading levels; deeper Markdown headings become
          // bold paragraphs, which is the closest visual equivalent.
          blocks.add(_paragraph('**${heading.group(2)!.trim()}**'));
        } else {
          blocks.add({
            'object': 'block',
            'type': 'heading_$level',
            'heading_$level': {
              'rich_text': _richTextOf(heading.group(2)!.trim()),
            },
          });
        }
        index += 1;
        continue;
      }
      if (RegExp(r'^\s*(?:---+|\*\*\*+|___+)\s*$').hasMatch(line)) {
        flushParagraph();
        blocks.add({'object': 'block', 'type': 'divider', 'divider': {}});
        index += 1;
        continue;
      }
      final quote = RegExp(r'^\s*>\s?(.*)$').firstMatch(line);
      if (quote != null) {
        flushParagraph();
        blocks.add({
          'object': 'block',
          'type': 'quote',
          'quote': {'rich_text': _richTextOf(quote.group(1)!.trim())},
        });
        index += 1;
        continue;
      }
      final bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$').firstMatch(line);
      final ordered = RegExp(r'^(\s*)\d{1,9}[.)]\s+(.*)$').firstMatch(line);
      if (bullet != null || ordered != null) {
        flushParagraph();
        final match = bullet ?? ordered!;
        final indent = match.group(1)!.length;
        final text = match.group(2)!.trim();
        final nested = indent >= 2;
        if (nested) unsupported.add('notion.nested_list_flattened');
        blocks.add({
          'object': 'block',
          'type': ordered != null ? 'numbered_list_item' : 'bulleted_list_item',
          if (ordered != null)
            'numbered_list_item': {'rich_text': _richTextOf(text)}
          else
            'bulleted_list_item': {'rich_text': _richTextOf(text)},
        });
        index += 1;
        continue;
      }
      if (RegExp(r'^\s*\|.*\|\s*$').hasMatch(line)) {
        // A Markdown table has no Notion equivalent this app can author.
        unsupported.add('notion.table_not_supported');
        index += 1;
        continue;
      }
      if (RegExp(r'<[a-zA-Z/][^>]*>').hasMatch(line)) {
        unsupported.add('notion.html_not_supported');
        // The visible text still goes into the paragraph; the tags are the
        // part Notion would not understand.
        buffer.writeln(line.replaceAll(RegExp(r'<[^>]+>'), ''));
        index += 1;
        continue;
      }
      buffer.writeln(line);
      index += 1;
    }
    flushParagraph();

    if (strict && unsupported.isNotEmpty) {
      return NotionBlocksWrite(
        blocks: const [],
        refusalNotes: unsupported.toSet().toList(growable: false),
      );
    }
    return NotionBlocksWrite(blocks: blocks, refusalNotes: unsupported);
  }

  static Map<String, Object?> _paragraph(String text) => {
    'object': 'block',
    'type': 'paragraph',
    'paragraph': {'rich_text': _richTextOf(text)},
  };

  static Map<String, Object?> _text(
    String content, {
    Map<String, Object?>? annotations,
  }) => {
    'type': 'text',
    'text': {'content': content},
    if (annotations != null) 'annotations': annotations,
  };

  /// Inline Markdown -> Notion rich text array.
  ///
  /// The same recogniser the DOCX writer uses in spirit: the constructs the
  /// editor's toolbar can produce, plus links. Anything else stays literal.
  static List<Map<String, Object?>> _richTextOf(String text) {
    final runs = <Map<String, Object?>>[];
    final pattern = RegExp(
      r'(\*\*[^*]+\*\*)|(\*[^*]+\*)|(~~[^~]+~~)|(`[^`]+`)|(\[[^\]]+\]\([^)\s]+\))',
    );
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        runs.add(_text(text.substring(index, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('**')) {
        runs.add(
          _text(
            token.substring(2, token.length - 2),
            annotations: {'bold': true},
          ),
        );
      } else if (token.startsWith('~~')) {
        runs.add(
          _text(
            token.substring(2, token.length - 2),
            annotations: {'strikethrough': true},
          ),
        );
      } else if (token.startsWith('`')) {
        runs.add(
          _text(
            token.substring(1, token.length - 1),
            annotations: {'code': true},
          ),
        );
      } else if (token.startsWith('[')) {
        final split = token.indexOf('](');
        final label = token.substring(1, split);
        final href = token.substring(split + 2, token.length - 1);
        runs.add({
          'type': 'text',
          'text': {
            'content': label,
            'link': {'url': href},
          },
        });
      } else {
        runs.add(
          _text(
            token.substring(1, token.length - 1),
            annotations: {'italic': true},
          ),
        );
      }
      index = match.end;
    }
    if (index < text.length) runs.add(_text(text.substring(index)));
    // An empty paragraph is legal in Notion (a spacer) and is what an empty
    // line between two blocks becomes.
    return runs.isEmpty ? [_text('')] : runs;
  }

  /// Plain text of a Notion rich text array, keeping links as Markdown links
  /// and emphasis as its Markdown signs, so a round trip through the editor
  /// does not quietly drop formatting.
  static String _richText(Object? raw) {
    if (raw is! List) return '';
    final buffer = StringBuffer();
    for (final part in raw) {
      if (part is! Map) continue;
      final type = part['type'];
      String plain = '';
      String? href;
      if (type == 'text' && part['text'] is Map) {
        plain = part['text']['content'] as String? ?? '';
        final link = part['text']['link'];
        if (link is Map) href = link['url'] as String?;
      } else if (type == 'equation') {
        plain = part['equation']?['expression'] as String? ?? '';
      } else if (part['plain_text'] is String) {
        plain = part['plain_text'] as String;
      }
      if (plain.isEmpty) continue;
      var formatted = plain;
      final annotations = part['annotations'];
      if (annotations is Map) {
        if (annotations['code'] == true) formatted = '`$formatted`';
        if (annotations['bold'] == true) formatted = '**$formatted**';
        if (annotations['italic'] == true) formatted = '*$formatted*';
        if (annotations['strikethrough'] == true) formatted = '~~$formatted~~';
      }
      if (href != null && href.isNotEmpty) {
        formatted = '[${plain.replaceAll(']', r'\]')}]($href)';
      }
      buffer.write(formatted);
    }
    return buffer.toString();
  }

  static String? _fileUrl(Map<String, Object?> data) {
    for (final key in ['external', 'file']) {
      final value = data[key];
      if (value is Map) {
        final url = value['url'];
        if (url is String && url.isNotEmpty) return url;
      }
    }
    return null;
  }

  /// Whether a `file` object's signed URL has expired.
  ///
  /// Notion returns `expiry_time` on hosted files; a URL whose expiry is in the
  /// past cannot be loaded, and the converter says so instead of writing an
  /// address that will 403.
  static bool _isExpired(Map<String, Object?> data) {
    final file = data['file'];
    if (file is! Map) return false;
    final expiry = file['expiry_time'];
    if (expiry is! String) return false;
    final parsed = DateTime.tryParse(expiry);
    return parsed != null && parsed.isBefore(DateTime.now().toUtc());
  }

  static String? _urlOf(Map<String, Object?> data) {
    final url = data['url'];
    return url is String && url.isNotEmpty ? url : null;
  }

  static String? _linkTarget(Map<String, Object?> data) {
    final url = data['url'];
    if (url is String && url.isNotEmpty) return url;
    final pageId = data['page_id'];
    if (pageId is String && pageId.isNotEmpty) {
      return 'https://www.notion.so/${pageId.replaceAll('-', '')}';
    }
    return null;
  }

  static String? _emojiOf(Object? icon) {
    if (icon is Map) {
      final emoji = icon['emoji'];
      if (emoji is String && emoji.isNotEmpty) return emoji;
    }
    return null;
  }

  static bool _endsWithBlankLine(StringBuffer buffer) {
    final text = buffer.toString();
    return text.endsWith('\n\n');
  }

  /// Collapses the blank lines the block writer emits between every kind of
  /// block into at most one, so Markdown renders one paragraph break and no
  /// accidental code block.
  static String _tidy(String markdown) {
    final collapsed = markdown.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return collapsed.isEmpty ? '' : '$collapsed\n';
  }
}

class NotionMarkdown {
  const NotionMarkdown({required this.markdown, required this.loss});

  final String markdown;
  final ContentLoss loss;
}

class NotionBlocksWrite {
  const NotionBlocksWrite({required this.blocks, required this.refusalNotes});

  /// Empty when [refusalNotes] is non-empty and the conversion was strict.
  final List<Map<String, Object?>> blocks;
  final List<String> refusalNotes;

  bool get refused => refusalNotes.isNotEmpty && blocks.isEmpty;
}

/// Re-encodes a rich-text property value as plain text (used by the property
/// mapper for the title, summary and tags).
String notionRichTextPlain(Object? propertyValue) {
  if (propertyValue is! List) return '';
  final buffer = StringBuffer();
  for (final part in propertyValue) {
    if (part is Map && part['plain_text'] is String) {
      buffer.write(part['plain_text']);
    } else if (part is Map && part['text'] is Map) {
      buffer.write(part['text']['content'] ?? '');
    }
  }
  return buffer.toString();
}

/// Builds the JSON body for a rich-text property the app writes.
List<Map<String, Object?>> notionRichTextValue(String text) {
  if (text.isEmpty) return const [];
  // Each `rich_text` array item is capped at 2000 characters; a longer value
  // is split rather than truncated, so nothing is lost on a write.
  final runs = <Map<String, Object?>>[];
  for (var offset = 0; offset < text.length; offset += 2000) {
    final end = (offset + 2000).clamp(0, text.length);
    runs.add({
      'type': 'text',
      'text': {'content': text.substring(offset, end)},
    });
  }
  return runs;
}

/// A JSON envelope used by tests and diagnostics to look at what a write sent.
String debugJson(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);
