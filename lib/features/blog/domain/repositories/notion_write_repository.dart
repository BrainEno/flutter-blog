/// The write-back: one article, into the row it came from.
///
/// This is the sixth Notion-facing abstraction in the domain and the first one
/// that asks the workspace to *change*: the plan (`notion_write_plan.dart`) says
/// which columns would take which value, the payload and the blocks turn that into
/// Notion's JSON, the account (`notion_write_account.dart`) says what the whole
/// write costs and what it leaves out, and this interface is the verb that sends
/// it.
///
/// Deliberately not here: any Notion vocabulary. The implementation builds the
/// payloads under `data/notion/` and turns an HTTP answer into a
/// [NotionWriteCause]; a caller of this interface sees columns, blocks and
/// requests, which is the vocabulary the reader was shown before agreeing.
///
/// The reason the interface is in the domain at all - rather than a class a screen
/// imports from `data/` - is the architecture gate: `presentation/` may not read
/// anything under `features/*/data/`. That rule is what forces the sending to be
/// declared before it is built, which is the right order for a feature whose
/// failures leave the author's page changed.
library;

import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';

/// Sends one article into a row: the row it was read from, or a new one it creates.
abstract interface class NotionWriteRepository {
  /// Writes [content] and [blocks] into the row [pageId], as the account
  /// promises.
  ///
  /// [account] is the quote a reader approved and [plan] is the plan it was built
  /// from: the two are arguments rather than something recomputed here, because a
  /// write that re-plans mid-flight can send a different set of requests than the
  /// one that was approved, and the whole point of the account is that the
  /// displayed cost and the sent cost are one list.
  ///
  /// [readerConfirmed] is the screen's answer. When [NotionWriteAccount.asksToConfirm]
  /// is true and this is false, the write is refused without a request being made:
  /// the rule lives here and not in the widget, so a second screen cannot loosen
  /// it by forgetting to ask.
  ///
  /// [alreadySent] resumes a write that stopped partway. It is a count of
  /// requests in the account's own send order - the number a previous
  /// [NotionWriteReceipt.requestsSent] carried - and never a block index: Notion
  /// gives an append no idempotency key, so half a batch sent twice is a batch of
  /// duplicated blocks in the author's page.
  ///
  /// [onProgress] is called after each accepted request, with the receipt as of
  /// that moment. It exists so a screen can show how far a long write got rather
  /// than a spinner that cannot answer "did my tags land?" when the reader closes
  /// the app halfway through.
  Future<NotionWriteOutcome> writeArticle({
    required String pageId,
    required NotionWriteContent content,
    required NotionWritePlan plan,
    required NotionWriteAccount account,
    required bool readerConfirmed,
    List<ArticleBlock> blocks = const [],
    String? webBaseUrl,
    int alreadySent = 0,
    void Function(NotionWriteReceipt progress)? onProgress,
  });

  /// Creates a **new** row of the data source [dataSourceId] and sends this article into
  /// it, as the account promises.
  ///
  /// A second verb rather than a flag on [writeArticle], because the two differ in the
  /// things that matter most: the first request *is* the row's birth (a POST addressed to
  /// a table, not to a row), the title column stops being one value among others and
  /// becomes the reason the row can be found at all, and a create has no resume point -
  /// after it, either a row exists or none does. Folding those into one method with a bool
  /// would let a caller update a row it believes is missing, or create a second copy of an
  /// article it believes exists; both are found later by whoever reads the table.
  ///
  /// **There is no `alreadySent` here on purpose.** A create is not resumable as a create:
  /// a second call with the same content would make a second row. The id the workspace
  /// answers with arrives as [NotionWriteReceipt.createdPageId] on every report this
  /// method can give - including a write that stopped on the first body chunk - and the
  /// caller's job is to remember it: an article whose device row now points at that page is
  /// an article whose next write goes through [writeArticle] like any other. A create whose
  /// id was never recorded is the one failure mode this verb cannot take back.
  Future<NotionWriteOutcome> createArticle({
    required String dataSourceId,
    required NotionWriteContent content,
    required NotionWritePlan plan,
    required NotionWriteAccount account,
    required bool readerConfirmed,
    List<ArticleBlock> blocks = const [],
    String? webBaseUrl,
    void Function(NotionWriteReceipt progress)? onProgress,
  });
}
