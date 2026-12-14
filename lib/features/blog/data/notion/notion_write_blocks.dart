// The article body, in the shape Notion takes it: a list of child blocks.
//
// The read side is `domain/notion/notion_block_markdown.dart`: Notion's blocks
// come in and the app keeps a page's body as one Markdown string. This file is
// that string going back out. It sends no request and holds no opinion about
// whether the write should happen.
//
// Three decisions are the file:
//
//   * **It parses with the app's own parser.** `parseArticleMarkdown` is the
//     editor's reader for this dialect - the escape rules, the list
//     continuation, the heading clamp belong to it and nowhere else. Writing a
//     second parser here would be the duplication ADR 0016 exists to prevent,
//     and it is the same reason the property serializer reads the type table
//     instead of restating it.
//   * **Numbers Notion's array caps are unreachable here, so they are not
//     coded.** One rich text item holds `AppLimits.notionRichTextMaxUnits`
//     (2000) units and one `rich_text` array 100 of them, and the longest
//     text block this app keeps at all is `AppLimits.articleBlockMaxTextLength`
//     (20000) units - ten items. A block that needs a second array cannot come
//     from this model, so there is no splitting-across-blocks rule to write and
//     no case to test.
//   * **A shape Notion has no field for is named, not quietly dropped.**
//     Notion has no quote attribution, no image alt text, and no fourth
//     heading level. Those become [NotionBlockLoss] entries beside the
//     payload: `editableBodyOf` already refuses to *open* an article whose
//     quote carries an attribution, so the report is the app's own rule one
//     level down.
import 'package:belog/core/utils/article_resource_url.dart';
import 'package:belog/features/blog/data/notion/notion_write_payload.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';

/// Something in one body block that the payload could not carry.
enum NotionBlockLossKind {
  /// A quote's attribution: Notion's quote block has no field for it.
  attributionNotWritten,

  /// An image's alt text: Notion's image block has a caption and no alt.
  imageAltNotWritten,

  /// A heading deeper than Notion's third level, written as its third.
  headingLevelClamped,

  /// A picture whose address could not be made absolute, so the block was
  /// left out rather than written broken.
  imageUrlNotAbsolute,
}

/// One loss, naming the body block it came from (counting from zero).
class NotionBlockLoss {
  const NotionBlockLoss({
    required this.blockIndex,
    required this.kind,
    required this.detail,
  });

  final int blockIndex;
  final NotionBlockLossKind kind;

  /// What the payload does not say: the words, or the address. Short, because
  /// a screen shows these beside the block they belong to.
  final String detail;

  @override
  String toString() => '${kind.name}@$blockIndex:$detail';
}

/// The children of one body write, and what they leave out.
class NotionBlocksWrite {
  const NotionBlocksWrite({required this.children, required this.losses});

  /// The `children` array, in reading order.
  final List<Map<String, dynamic>> children;

  /// What the body carried that the payload could not, in body order.
  final List<NotionBlockLoss> losses;

  /// Whether the body crossed into Notion whole.
  bool get isClean => losses.isEmpty;
}

/// The body [markdown] as Notion child blocks: the entry a caller holding
/// `Blog.content` wants.
///
/// The one shape it cannot carry is a quote's attribution, because the
/// dialect has no marker for it - such an article reaches [notionBlockChildren]
/// as the blocks the server's versioned document holds.
NotionBlocksWrite notionBlockChildrenFromMarkdown({
  required String markdown,
  String? webBaseUrl,
}) => notionBlockChildren(
  blocks: parseArticleMarkdown(markdown),
  webBaseUrl: webBaseUrl,
);

/// [blocks] as Notion child blocks.
///
/// [webBaseUrl] is the site's address, handed to [resolveArticleResourceUrl]:
/// this app may store a picture as `/uploads/x.png`, which the web resolves
/// against its own origin and Notion cannot. Null lets that helper use the
/// configured site address. A picture with no address Notion can fetch is
/// left out and reported - the alternative is a page in the author's own
/// workspace holding a broken image.
NotionBlocksWrite notionBlockChildren({
  required List<ArticleBlock> blocks,
  String? webBaseUrl,
}) {
  final children = <Map<String, dynamic>>[];
  final losses = <NotionBlockLoss>[];
  for (var index = 0; index < blocks.length; index++) {
    _addBlock(
      block: blocks[index],
      index: index,
      webBaseUrl: webBaseUrl,
      children: children,
      losses: losses,
    );
  }
  return NotionBlocksWrite(children: children, losses: losses);
}

void _addBlock({
  required ArticleBlock block,
  required int index,
  required String? webBaseUrl,
  required List<Map<String, dynamic>> children,
  required List<NotionBlockLoss> losses,
}) {
  switch (block) {
    case ArticleTextBlock():
      _addText(block: block, index: index, children: children, losses: losses);
    case ArticleListBlock():
      // Notion has no list container: the items themselves are the blocks, and
      // it numbers them by adjacency. This app already does the same - the
      // parser drops the marker's number and the renderer writes `1.`, `2.` in
      // order - so flattening loses nothing on either side.
      final type = block.ordered ? 'numbered_list_item' : 'bulleted_list_item';
      for (final item in block.items) {
        _addTyped(type, item.runs, children);
      }
    case ArticleImageBlock():
      _addImage(
        block: block,
        index: index,
        webBaseUrl: webBaseUrl,
        children: children,
        losses: losses,
      );
    case ArticleCodeBlock():
      // The language goes out as the author wrote it. Notion takes one of a
      // list of about ninety names, and this repository has no copy of that
      // list: inventing a table here is how the next one goes stale. A name
      // Notion rejects is the sender's error to show (未验证, and named in
      // docs/multi-source-program.md).
      _addTyped(
        'code',
        [ArticleInlineRun(text: block.code)],
        children,
        extra: {'language': block.language},
      );
  }
}

void _addText({
  required ArticleTextBlock block,
  required int index,
  required List<Map<String, dynamic>> children,
  required List<NotionBlockLoss> losses,
}) {
  switch (block.kind) {
    case ArticleTextKind.paragraph:
      _addTyped('paragraph', block.runs, children);
    case ArticleTextKind.heading:
      // Notion's heading types and this app's body levels are not the same
      // list, and the reader is what settles it: `notionBlocksToMarkdown`
      // writes `#`, `##`, `###`, and `parseArticleMarkdown` clamps those to
      // levels 2, 2, 3 (its own range is 2 to 4, because the article title
      // spends level 1). So `heading_2` and `heading_3` are the only two types
      // that come back with the number they went out with, and level 4 - the
      // deepest this app's dialect has - has no Notion type at all.
      final level = block.level ?? 2;
      final written = level <= 2 ? 2 : 3;
      if (written != level) {
        losses.add(
          NotionBlockLoss(
            blockIndex: index,
            kind: NotionBlockLossKind.headingLevelClamped,
            detail: '第 $level 级标题写成第 $written 级',
          ),
        );
      }
      _addTyped('heading_$written', block.runs, children);
    case ArticleTextKind.quote:
      final attribution = (block.attribution ?? '').trim();
      if (attribution.isNotEmpty) {
        // Folding it into the quote would be putting words inside someone
        // else's quotation marks; writing the quote without it loses a credit
        // line. Both are visible only if the report says so.
        losses.add(
          NotionBlockLoss(
            blockIndex: index,
            kind: NotionBlockLossKind.attributionNotWritten,
            detail: attribution,
          ),
        );
      }
      _addTyped('quote', block.runs, children);
  }
}

void _addTyped(
  String type,
  List<ArticleInlineRun> runs,
  List<Map<String, dynamic>> children, {
  Map<String, dynamic> extra = const {},
}) {
  final items = notionRichTextItemsForRuns(runs);
  if (items.isEmpty) return;
  children.add(<String, dynamic>{
    'type': type,
    type: <String, dynamic>{...extra, 'rich_text': items},
  });
}

/// The picture, as Notion takes it: an address it can fetch itself.
void _addImage({
  required ArticleImageBlock block,
  required int index,
  required String? webBaseUrl,
  required List<Map<String, dynamic>> children,
  required List<NotionBlockLoss> losses,
}) {
  final alt = block.alt.trim();
  if (alt.isNotEmpty) {
    losses.add(
      NotionBlockLoss(
        blockIndex: index,
        kind: NotionBlockLossKind.imageAltNotWritten,
        detail: alt,
      ),
    );
  }
  final url = resolveArticleResourceUrl(
    block.src,
    webBaseUrl: webBaseUrl,
  )?.toString();
  if (url == null || url.isEmpty) {
    losses.add(
      NotionBlockLoss(
        blockIndex: index,
        kind: NotionBlockLossKind.imageUrlNotAbsolute,
        detail: block.src,
      ),
    );
    return;
  }
  final caption = (block.caption ?? '').trim();
  children.add(<String, dynamic>{
    'type': 'image',
    'image': <String, dynamic>{
      'type': 'external',
      'external': <String, dynamic>{'url': url},
      if (caption.isNotEmpty) 'caption': notionRichTextItems(caption),
    },
  });
}
