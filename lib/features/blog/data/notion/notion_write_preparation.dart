import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_outcome.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';

/// Everything one update of a Notion page is decided from, built in one pass.
///
/// This is a value and not a cache. Every call to [prepareNotionArticleWrite]
/// takes the article and the live column schema as they are at that moment, so a
/// confirmation that is shown after a schema change says what the next press will
/// actually do. A plan that was built earlier and kept around is the stale plan
/// this type is here to prevent.
final class NotionWritePreparation {
  const NotionWritePreparation({
    required this.content,
    required this.plan,
    required this.blocks,
    required this.body,
    required this.account,
  });

  final NotionWriteContent content;
  final NotionWritePlan plan;
  final List<ArticleBlock> blocks;
  final NotionBlocksWrite? body;
  final NotionWriteAccount account;
}

/// Builds the update of one existing Notion page from an article and the table's
/// live column types.
///
/// Three decisions are made here and are not left to the caller:
///
/// * The intent is always [NotionWriteIntent.update]. This app creates no pages,
///   so a create is not a value a caller can ask for.
/// * The date column is written only from [authoredDate], and only when the
///   caller has one. `Blog.updatedAt` is not that value: when the page has no
///   date property the mapper falls back to Notion's `last_edited_time`, and a
///   write that used it would put the system's edit time into the author's date
///   column. Until the reader supplies an authored date, the column is left
///   alone.
/// * The body is parsed from the article's markdown and mapped to blocks here,
///   so the blocks the account counts are the blocks that will be sent.
NotionWritePreparation prepareNotionArticleWrite({
  required Blog blog,
  required Map<String, String> columnTypes,
  Map<String, Set<String>> columnOptions = const {},
  NotionPropertyMap map = const NotionPropertyMap(),
  DateTime? authoredDate,
  String? webBaseUrl,
}) {
  final content = NotionWriteContent(
    title: blog.title,
    tags: blog.tags,
    authorName: blog.posterName,
    date: authoredDate,
  );
  final plan = planNotionArticleWrite(
    content: content,
    columnTypes: columnTypes,
    columnOptions: columnOptions,
    map: map,
  );
  final blocks = parseArticleMarkdown(blog.content);
  final body = blocks.isEmpty
      ? null
      : notionBlockChildren(blocks: blocks, webBaseUrl: webBaseUrl);
  final account = NotionWriteAccount.from(
    content: content,
    plan: plan,
    blocks: blocks,
    body: body,
    intent: NotionWriteIntent.update,
  );
  return NotionWritePreparation(
    content: content,
    plan: plan,
    blocks: blocks,
    body: body,
    account: account,
  );
}
