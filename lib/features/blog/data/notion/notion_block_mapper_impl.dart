/// The block mapping, offered to the layers above as a port.
///
/// One line of real work, and that is the point: the mapping itself is
/// `notionBlockChildren`, which the sender has always called. This file changes
/// nothing about what a body becomes - it lets the *agreement* be computed from the
/// same call, so the request count a reader approves and the request count the
/// workspace receives are produced by one piece of code rather than by two that
/// happen to agree.
///
/// Why not move `notionBlockChildren` into the domain instead: it reads Notion's
/// block vocabulary (`paragraph`, `bulleted_list_item`, the 2000-character rich-text
/// bound) and it reports losses in terms of what Notion accepts. Putting that in the
/// domain would split the rule "a heading level four arrives as level three" across
/// two layers, which is precisely what ADR 0016 was written against.
library;

import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_outcome.dart';
import 'package:belog/features/blog/domain/repositories/notion_block_mapper.dart';

/// The Notion body mapping behind [NotionBlockMapper].
class NotionBlockMapperImpl implements NotionBlockMapper {
  const NotionBlockMapperImpl();

  @override
  NotionBlocksWrite map({
    required List<ArticleBlock> blocks,
    String? webBaseUrl,
  }) => notionBlockChildren(blocks: blocks, webBaseUrl: webBaseUrl);
}
