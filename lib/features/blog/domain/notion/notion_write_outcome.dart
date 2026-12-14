// The report a body write makes about itself: what went in, and what did not.
//
// These are the shapes `data/notion/notion_write_blocks.dart` produces, and they
// live here because a report is a rule and not a wire format. The read side made
// the same split first: `domain/notion/notion_block.dart` models Notion's block
// JSON - which is a payload shape - because the app's *decision* about a block
// (is this a heading, does it still have children, was it cut) has to be readable
// without depending on the transport. The write side needs the same thing for the
// opposite direction, and for a harder reason: the file that consumes this report
// is `domain/notion/notion_write_account.dart`, and the architecture test
// `scripts/tests/test_platform_configs.py` forbids a domain file from importing
// feature data. A report that stayed in the data layer could only be read by a
// domain file through a copy of its own enum, and two enums naming the same four
// losses are two lists to keep in step - the exact drift ADR 0016 is about.
//
// Nothing in this file builds a payload. The builders are in the data file.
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

  /// The blocks the write holds back, counted per kind.
  ///
  /// Ordered by first appearance, because a reader of a body follows the body:
  /// the clamp that happens in the first paragraph should be the first line no
  /// matter what the grouping did to the rest. Counting here rather than letting
  /// every consumer write its own loop is the point - five quotes with no place
  /// for their attribution are one thing to know about, not five lines, which is
  /// the argument ADR 0016 made about per-row complaints in a list of thirty
  /// articles and the reason the write account shows the same rollup.
  Map<NotionBlockLossKind, int> get lossCounts {
    final counts = <NotionBlockLossKind, int>{};
    for (final loss in losses) {
      counts[loss.kind] = (counts[loss.kind] ?? 0) + 1;
    }
    return counts;
  }

  /// The UTF-16 units of text the children carry.
  ///
  /// Counted from the payload's own arrays rather than from the article's blocks,
  /// because what a write costs is a fact about what it sends: a run the payload
  /// cut at the item ceiling is not units the workspace will receive. The walk is
  /// the mirror image of [ArticleBlock]: it reads only `type` and `rich_text`, so
  /// a block shape that stops being understood reports zero instead of throwing.
  int get richTextUnits {
    var units = 0;
    for (final child in children) {
      final type = child['type'];
      final inner = child[type];
      if (inner is! Map) continue;
      final items = inner['rich_text'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map) continue;
        final text = item['text'];
        if (text is! Map) continue;
        final content = text['content'];
        if (content is String) units += content.length;
      }
    }
    return units;
  }
}
