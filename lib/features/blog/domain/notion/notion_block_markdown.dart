import 'package:belog/features/blog/domain/notion/notion_block.dart';

/// Turns a Notion page's blocks into the Markdown the app renders.
///
/// The rules this follows, and why:
///
/// * **A block the app does not know becomes a visible placeholder.** A Notion
///   page can hold a block type this app has never heard of, and a converter
///   that quietly drops it turns a page with a table in it into a page with
///   a hole in it. The reader sees that something was there and that the app
///   cannot show it - which is true, and better than a page that looks
///   complete and is not.
/// * **A picture hosted by Notion becomes a placeholder too**, because the
///   URL Notion hands out is signed and expires after about an hour. A
///   Markdown image pointing at it would be broken by the time the reader
///   opened the article, so the app says there is a picture instead. An
///   *external* picture - one the workspace links to - keeps its URL,
///   because that one does not expire.
/// * **A link keeps its target.** Notion's rich text carries the URL
///   separately from the words, and dropping it would lose the destination.
///
/// The output is Markdown, the dialect the app's own renderer reads.
String notionBlocksToMarkdown(List<NotionBlock> blocks) {
  final buffer = StringBuffer();
  for (final block in blocks) {
    buffer.write(_blockToMarkdown(block));
  }
  return buffer.toString().trimRight();
}

/// The markers this converter writes when a block had no Markdown shape.
///
/// Exported because another feature has to answer "what did not come over"
/// without re-deriving the strings: taking a workspace article into the device
/// library counts these and says so in its report (ADR 0014). A placeholder
/// added here without being named below loses that count, which is why the
/// list lives beside the code that writes the markers and not in the file that
/// reads them.
///
/// `[链接](url)` is deliberately **not** in the list: a link whose target
/// survived is not a hole in the article, only a lost anchor word.
const List<String> kNotionMarkdownPlaceholders = <String>[
  '[图片]',
  '[公式]',
  '[子数据库]',
  '[不支持的块类型：',
  '[子页面：',
];

/// How many spots in [markdown] the converter could not express.
///
/// A count, not a list: the report says "N 处占位" and the reader who wants the
/// detail scrolls to them - they are visible in the body by design.
int notionPlaceholderCount(String markdown) {
  if (markdown.isEmpty) return 0;
  var total = 0;
  for (final marker in kNotionMarkdownPlaceholders) {
    // Counted by hand rather than with a RegExp: every marker here opens with
    // `[`, which a pattern would read as a character class.
    var at = markdown.indexOf(marker);
    while (at >= 0) {
      total++;
      at = markdown.indexOf(marker, at + marker.length);
    }
  }
  return total;
}

/// The Markdown of one block, with the blank line that ends a paragraph.
String _blockToMarkdown(NotionBlock block) {
  final type = block.type;
  final text = notionRichTextToMarkdown(block.richText);
  switch (type) {
    case 'paragraph':
      if (text.isEmpty) return '';
      return '$text\n\n';
    case 'heading_1':
      return '# ${_orEmpty(text)}\n\n';
    case 'heading_2':
      return '## ${_orEmpty(text)}\n\n';
    case 'heading_3':
      return '### ${_orEmpty(text)}\n\n';
    case 'bulleted_list_item':
      return '- ${_orEmpty(text)}\n';
    case 'numbered_list_item':
      return '1. ${_orEmpty(text)}\n';
    case 'to_do':
      final checked = block.payload['checked'] == true;
      return '- [${checked ? 'x' : ' '}] ${_orEmpty(text)}\n';
    case 'quote':
      return '> ${_orEmpty(text)}\n\n';
    case 'callout':
      return '> ${_orEmpty(text)}\n\n';
    case 'code':
      return _codeToMarkdown(block);
    case 'divider':
      return '---\n\n';
    case 'image':
      return _imageToMarkdown(block);
    case 'bookmark':
      return _bookmarkToMarkdown(block);
    case 'equation':
      return _equationToMarkdown(block);
    case 'toggle':
      // A toggle is a heading-like line with its content folded under it.
      // The children were read by the caller, so they are rendered here.
      return '${_orEmpty(text)}\n\n${notionBlocksToMarkdown(block.children)}';
    case 'child_page':
      return '[子页面：${_orEmpty(text)}]\n\n';
    case 'child_database':
      return '[子数据库]\n\n';
    default:
      // The block type is not one this app renders. Saying so is the point:
      // the reader is told the page holds something the app cannot show.
      return '[不支持的块类型：$type]\n\n';
  }
}

/// The Markdown of a code block.
String _codeToMarkdown(NotionBlock block) {
  final language = block.payload['language'];
  final code = notionRichTextToPlain(block.richText);
  final tag = language is String && language.isNotEmpty ? language : '';
  return '```$tag\n$code\n```\n\n';
}

/// The Markdown of a picture.
String _imageToMarkdown(NotionBlock block) {
  final image = block.payload;
  final external = image['external'];
  if (external is Map<String, dynamic>) {
    final url = external['url'];
    if (url is String && url.isNotEmpty) {
      return '![]($url)\n\n';
    }
  }
  final file = image['file'];
  if (file is Map<String, dynamic>) {
    // Notion's own file link is signed and expires in about an hour, so a
    // Markdown image pointing at it would be broken by the time the article
    // was opened. The picture is announced instead of linked.
    return '[图片]\n\n';
  }
  return '[图片]\n\n';
}

/// The Markdown of a bookmark.
String _bookmarkToMarkdown(NotionBlock block) {
  final url = block.payload['url'];
  if (url is String && url.isNotEmpty) {
    return '[链接]($url)\n\n';
  }
  return '[链接]\n\n';
}

/// The Markdown of an equation.
///
/// The app does not render mathematics, so the expression is shown as the
/// code it is - which is readable, and honest about not being typeset.
String _equationToMarkdown(NotionBlock block) {
  final expression = block.payload['expression'];
  if (expression is String && expression.isNotEmpty) {
    return '`$expression`\n\n';
  }
  return '[公式]\n\n';
}

/// The Markdown of Notion's rich text.
///
/// Every part carries the words twice - once plain, once with the
/// annotations - and the plain one is what the app shows. A part that also
/// carries a link keeps it: the words are the link's text and the URL is
/// where it goes.
String notionRichTextToMarkdown(Object? richText) {
  if (richText is! List) return '';
  final buffer = StringBuffer();
  for (final part in richText) {
    if (part is! Map<String, dynamic>) continue;
    final text = part['plain_text'];
    if (text is! String || text.isEmpty) continue;
    final href = part['href'];
    if (href is String && href.isNotEmpty) {
      buffer.write('[$text]($href)');
    } else {
      buffer.write(text);
    }
  }
  return buffer.toString();
}

/// The plain text of Notion's rich text, with no Markdown in it.
///
/// A code block is read this way: the code is the text, and a link inside it
/// is not a link.
String notionRichTextToPlain(Object? richText) {
  if (richText is! List) return '';
  final buffer = StringBuffer();
  for (final part in richText) {
    if (part is! Map<String, dynamic>) continue;
    final text = part['plain_text'];
    if (text is! String) continue;
    buffer.write(text);
  }
  return buffer.toString();
}

/// The text, or a word that says there was none.
String _orEmpty(String text) => text.isEmpty ? '（空）' : text;
