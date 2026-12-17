/// Sending one article back into the row it came from.
///
/// The transport's job, stated narrowly: walk the account's request list in send
/// order, build the payloads the account was computed from, and stop honestly on
/// the first request that does not go through. It adds no request, drops none, and
/// retries nothing beyond what [NotionClient] already does for a quota refusal -
/// because the list it walks *is* the quote a reader approved
/// (`docs/multi-source-program.md`, P2 的第九片).
///
/// Four rules this file is written around:
///
/// **The payload is built here, not passed in.** `notionWriteProperties` and
/// `notionBlockChildren` are the same two functions the account's numbers came
/// from, called with the same content and blocks. Routing a payload through the
/// domain signature would put Notion's JSON in the domain - the thing ADR 0016 was
/// written against - and would let a caller send a payload that does not match the
/// account it claims to be quoting.
///
/// **A stop keeps the count.** When a request fails, the receipt says how many went
/// out before it while the outcome carries the failure, so the reader's next step
/// is [NotionWriteAccount.remainingAfter] with that number. That is a whole-batch
/// boundary, which is the only kind Notion's append can be resumed at: no
/// idempotency key means half a batch sent twice is a batch of duplicated blocks in
/// the author's page.
///
/// **Nothing is sent that the account did not promise.** A request list that the
/// payload in hand cannot honour - a body chunk with no body, a chunk running past
/// the blocks it names, a resume point outside the list - is answered with a
/// receipt that says where the write stopped, and the ones checked before the first
/// request leave the receipt empty. Notion's own 400 would not say whether the
/// first three paragraphs arrived; this refusal does.
///
/// **The screen's answer is required, and enforced here.** When
/// [NotionWriteAccount.asksToConfirm] is true, `readerConfirmed: false` is a
/// refusal. A rule that lives in a widget is a rule the next widget can forget.
library;

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/data/notion/notion_write_payload.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_outcome.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';

/// The write-back over [NotionClient].
class NotionWriteRepositoryImpl implements NotionWriteRepository {
  const NotionWriteRepositoryImpl({required NotionClient client})
    : _client = client;

  final NotionClient _client;

  @override
  Future<NotionWriteOutcome> createArticle({
    required String dataSourceId,
    required NotionWriteContent content,
    required NotionWritePlan plan,
    required NotionWriteAccount account,
    required bool readerConfirmed,
    List<ArticleBlock> blocks = const [],
    String? webBaseUrl,
    void Function(NotionWriteReceipt progress)? onProgress,
  }) async {
    final table = dataSourceId.trim();
    final none = const NotionWriteReceipt.none();
    if (table.isEmpty) {
      return NotionWriteRefused(
        none,
        const Failure(
          '新建一行需要数据源的编号。',
          kind: FailureKind.validation,
          code: 'notion.create.no_data_source',
        ),
      );
    }
    // The intent is checked rather than inferred: a create sent through the update path
    // would PATCH a row the caller believes does not exist, and an update sent through
    // this one would put a second copy of an article in the table. Both are discovered by
    // whoever reads the table afterwards, which is why the account has to say which it is.
    if (account.intent != NotionWriteIntent.create) {
      return NotionWriteRefused(
        none,
        Failure(
          account.intent == NotionWriteIntent.update
              ? '这一份约定是写给已有的行的。'
              : '还不知道这行是新建还是已有，所以先不发。',
          kind: FailureKind.validation,
          code: 'notion.create.wrong_intent',
        ),
      );
    }
    if (!account.canWrite) {
      return NotionWriteRefused(
        none,
        const Failure(
          '这次新建一个请求也发不出去：要写的栏全被挡住了。',
          kind: FailureKind.validation,
          code: 'notion.write.nothing_asked',
        ),
      );
    }
    if (account.asksToConfirm && !readerConfirmed) {
      return NotionWriteRefused(
        none,
        const Failure(
          '新建一行要先让作者过一遍。',
          kind: FailureKind.validation,
          code: 'notion.write.needs_confirmation',
        ),
      );
    }
    // Deliberately no resume point. A create has exactly one of these in flight: the row
    // either exists by the time this method returns or it does not, and the caller learns
    // which from [NotionWriteReceipt.createdPageId]. A second call with the same content
    // would be a second row, so a *continued* write goes back through `writeArticle` with
    // the id this one produced - which is the whole reason the id has to be remembered.
    return _run(
      pageId: '',
      createsRow: true,
      dataSourceId: table,
      content: content,
      plan: plan,
      account: account,
      blocks: blocks,
      webBaseUrl: webBaseUrl,
      alreadySent: 0,
      onProgress: onProgress,
    );
  }

  @override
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
  }) async {
    // Everything answered before the first request reports an empty receipt: the
    // workspace has not been touched, and a screen that says "write failed" without
    // that fact is describing a change that did not happen.
    final none = const NotionWriteReceipt.none();
    if (pageId.trim().isEmpty) {
      return NotionWriteRefused(
        none,
        const Failure(
          '写回要知道写进哪一行。',
          kind: FailureKind.validation,
          code: 'notion.write.no_page',
        ),
      );
    }
    // Creating a row is a different job: the parent, the title column's shape, and
    // "which row does the body go into" all change, and none of them are in the
    // account. The intent is stated rather than assumed, so this stays a refusal
    // the reader can read instead of a write that guesses a row.
    if (account.intent != NotionWriteIntent.update) {
      final wantsCreate = account.intent == NotionWriteIntent.create;
      return NotionWriteRefused(
        none,
        Failure(
          wantsCreate
              // Worded as a routing mistake and not as a missing feature: the create is
              // implemented, and an ask built as one reaching *this* method means the
              // caller picked the wrong verb - which is what a reader cannot diagnose from
              // a sentence about what the app allegedly cannot do. Its own code, so the
              // screen can answer with its own sentence instead of "no page was named".
              ? '这份约定是按新建一行写的，却被送去按原行改。请重新打开这篇再写回。'
              : '还不知道这页是新建还是更新，所以先不写。',
          kind: FailureKind.validation,
          code: wantsCreate
              ? 'notion.write.wants_create'
              : 'notion.write.not_update',
        ),
      );
    }
    if (!account.canWrite) {
      return NotionWriteRefused(
        none,
        const Failure(
          '这次写回一个请求也发不出去：要写的栏全被挡住了。',
          kind: FailureKind.validation,
          code: 'notion.write.nothing_asked',
        ),
      );
    }
    if (account.asksToConfirm && !readerConfirmed) {
      return NotionWriteRefused(
        none,
        const Failure(
          '这次写回要先让作者过一遍。',
          kind: FailureKind.validation,
          code: 'notion.write.needs_confirmation',
        ),
      );
    }
    final requests = account.requests;
    if (alreadySent < 0 || alreadySent > requests.length) {
      return NotionWriteRefused(
        none,
        const Failure(
          '续写的起点不在这份清单里。',
          kind: FailureKind.validation,
          code: 'notion.write.bad_resume',
        ),
      );
    }

    return _run(
      pageId: pageId,
      createsRow: false,
      dataSourceId: '',
      content: content,
      plan: plan,
      account: account,
      blocks: blocks,
      webBaseUrl: webBaseUrl,
      alreadySent: alreadySent,
      onProgress: onProgress,
    );
  }

  /// The walk both entry points share: the account's request list, in send order.
  ///
  /// Kept as one method on purpose. Two loops - one for updating a row, one for creating
  /// it - would be two places to keep the resume counting, the progress callbacks and the
  /// stop-with-receipt rules in step, and those three rules are the reason a half-written
  /// article can be finished. The only difference between the two writes is what the first
  /// request *is*: a `PATCH /v1/pages/{id}` when [pageId] names a row, a
  /// `POST /v1/pages` under [dataSourceId] when `createsRow` is true, after which
  /// everything else addresses the row by the id that answer returned.
  Future<NotionWriteOutcome> _run({
    required String pageId,
    required bool createsRow,
    required String dataSourceId,
    required NotionWriteContent content,
    required NotionWritePlan plan,
    required NotionWriteAccount account,
    required List<ArticleBlock> blocks,
    String? webBaseUrl,
    required int alreadySent,
    void Function(NotionWriteReceipt progress)? onProgress,
  }) async {
    final requests = account.requests;
    final properties = notionWriteProperties(plan: plan, content: content);
    final NotionBlocksWrite? body = blocks.isEmpty
        ? null
        : notionBlockChildren(blocks: blocks, webBaseUrl: webBaseUrl);

    var sent = 0;
    var columnsWritten = 0;
    var blocksAppended = 0;
    var target = pageId.trim();
    String? createdPageId;
    // 是否已经把「新建一行」这件事问过 Notion。`requestsSent` 只在 2xx 之后前进，所以停在
    // 那一次 POST 上的收据，分不清「被拒了（表里没有新行）」与「没回答（可能已经有了）」——
    // 而这两种的后一种绝不能再按一次。这个标记只在真的开口问的那一刻盖上，别处不写。
    var createAsked = false;
    NotionWriteReceipt receipt(
      NotionRequestPlan? stoppedOn,
      NotionWriteCause? cause,
    ) => NotionWriteReceipt(
      requestsSent: sent,
      columnsWritten: columnsWritten,
      blocksAppended: blocksAppended,
      stoppedOn: stoppedOn,
      cause: cause,
      createdPageId: createdPageId,
      createAsked: createAsked,
    );
    NotionWriteOutcome stopped(
      NotionRequestPlan request,
      NotionWriteCause cause,
      Failure failure,
    ) => NotionWriteStopped(receipt: receipt(request, cause), failure: failure);

    for (var index = 0; index < requests.length; index++) {
      final request = requests[index];
      if (index < alreadySent) {
        // Counted, not sent. A resume claims these went out earlier, and the
        // receipt still has to be able to say how far the row got - otherwise the
        // screen cannot answer "did my tags land?" after a second call.
        sent = index + 1;
        if (request.purpose == NotionRequestPurpose.properties) {
          columnsWritten = request.items;
        } else {
          blocksAppended += request.blockCount;
        }
        continue;
      }
      if (request.purpose == NotionRequestPurpose.properties) {
        if (properties.isEmpty) {
          return stopped(
            request,
            NotionWriteCause.refusedLocally,
            const Failure(
              '清单里有一次写栏，可这次没有一个栏要写。',
              kind: FailureKind.validation,
              code: 'notion.write.empty_properties',
            ),
          );
        }
        if (createsRow) {
          // A create's first request is the row's *birth*: `POST /v1/pages` with the
          // columns in its body, because there is no id to address yet. Everything after
          // it - the body chunks - goes to the id this answer returns, which is why
          // [target] is a variable rather than the argument.
          if (plan.titleColumn == null ||
              !properties.containsKey(plan.titleColumn)) {
            // Notion names a new row from its title column, and this app can arrive without
            // a name to give in two ways: the table marks no column as its title, or the
            // article has no title (an empty one is not carried into the plan at all, so the
            // properties simply lack the column). Neither is a 400 - the POST succeeds and
            // the table gains an entry called "Untitled" that this app can neither find
            // again nor delete - so it is refused here, at the last point before the wire.
            return stopped(
              request,
              NotionWriteCause.refusedLocally,
              const Failure(
                '这张表没标出标题列，或是这篇稿子没有标题，新建的那一行会没有名字，所以一个请求都不发。',
                kind: FailureKind.validation,
                code: 'notion.create.no_title',
              ),
            );
          }
          String? newId;
          // Named for what it is: `_ask` answers with the *failure*, or null. The id the
          // create produced is caught in `newId` by the closure, because a method that
          // returns only a failure has no channel left for a success value.
          createAsked = true;
          final failure = await _ask<String?>(() async {
            // `_ask` hands back only the failure, so the answer's id is caught here:
            // a create that succeeded has to leave this method knowing which row it
            // made, even when the very next request is the one that fails.
            final id = await _client.createPage(
              dataSourceId: dataSourceId,
              properties: properties,
            );
            newId = id;
            return id;
          });
          if (failure != null) {
            return stopped(request, failure.$1, failure.$2);
          }
          // Copied out of the nullable cell before use: `newId` is assigned inside a
          // closure, so Dart will not promote it, and `newId.isEmpty` below would be read
          // as an unconditional access on a possibly-null value.
          final born = newId;
          if (born == null || born.isEmpty) {
            // The row exists in the table and this app cannot name it: nothing can undo
            // that from here, and a retry would make a second one. So the receipt says
            // nothing was created (it cannot say which row) while the failure tells the
            // author to go find it - the only honest answer available.
            return stopped(
              request,
              NotionWriteCause.unexpectedAnswer,
              const Failure(
                'Notion 说行建好了，但没有给出编号。这一行现在在表里，请去表里找它；'
                '再按一次会变成第二行。',
                kind: FailureKind.server,
                code: 'notion.create.no_id_in_answer',
              ),
            );
          }
          target = born;
          createdPageId = born;
          sent = index + 1;
          columnsWritten = request.items;
          onProgress?.call(receipt(null, null));
          continue;
        }
        final failure = await _ask(
          () => _client.updatePageProperties(
            pageId: target,
            properties: properties,
          ),
        );
        if (failure != null) {
          return stopped(request, failure.$1, failure.$2);
        }
        sent = index + 1;
        columnsWritten = request.items;
        onProgress?.call(receipt(null, null));
        continue;
      }
      // A body chunk, checked against the payload before it goes out.
      final children = body?.children;
      final end = request.firstBlock + request.items;
      if (children == null ||
          request.firstBlock < 0 ||
          request.items <= 0 ||
          end > children.length) {
        return stopped(
          request,
          NotionWriteCause.refusedLocally,
          const Failure(
            '清单要的正文块，和手上带的正文对不上。',
            kind: FailureKind.validation,
            code: 'notion.write.body_mismatch',
          ),
        );
      }
      if (target.isEmpty) {
        return stopped(
          request,
          NotionWriteCause.refusedLocally,
          const Failure(
            '正文要知道往哪一行追加，而这一片还没有建出新行。',
            kind: FailureKind.validation,
            code: 'notion.write.no_page',
          ),
        );
      }
      final failure = await _ask(
        () => _client.appendBlockChildren(
          blockId: target,
          children: children.sublist(request.firstBlock, end),
        ),
      );
      if (failure != null) {
        return stopped(request, failure.$1, failure.$2);
      }
      sent = index + 1;
      blocksAppended += request.items;
      onProgress?.call(receipt(null, null));
    }

    return NotionWriteCompleted(receipt(null, null));
  }

  /// Makes one request and turns any answer into the app's two-part stop reason:
  /// which [NotionWriteCause] it is, and what to tell the reader.
  ///
  /// Returning a record instead of throwing is what keeps the loop honest: every
  /// caller has to say what it did, and a request that failed cannot be forgotten
  /// in a `finally`. The exception's own display-safe Chinese sentence is kept as
  /// the message, and its machine code is suffixed with Notion's code when there is
  /// one (`notion.bad_request:validation_error`) so a log can tell a refused
  /// property from a refused block list without carrying either request's content.
  Future<(NotionWriteCause, Failure)?> _ask<T>(
    Future<T> Function() request,
  ) async {
    try {
      await request();
      return null;
    } on NotionApiException catch (error) {
      return (_causeOf(error), _failureOf(error));
    } on Object catch (error) {
      // Not a Notion answer at all: no route, no DNS, a socket closed mid-request.
      // The workspace may or may not have taken the batch - which is exactly why
      // this is reported as a stop rather than retried here.
      return (
        NotionWriteCause.unreachable,
        Failure(
          '没问到 Notion，这次写回停在半路。',
          kind: FailureKind.network,
          code: 'notion.write.unreachable',
          cause: error,
        ),
      );
    }
  }

  /// Which kind of stop this is, in the reader's vocabulary.
  ///
  /// The app's own code decides, because the client already mapped Notion's status
  /// onto it and that mapping is what the rest of the app switches on. Notion's own
  /// code is not consulted: `object_not_found` and `restricted_resource` arrive on
  /// statuses the app has already distinguished, and a second switch on the raw
  /// string is a second vocabulary to keep in step with a vendor.
  static NotionWriteCause _causeOf(NotionApiException error) =>
      switch (error.code) {
        NotionApiException.codeUnauthorized => NotionWriteCause.unauthorized,
        NotionApiException.codeForbidden => NotionWriteCause.forbidden,
        NotionApiException.codeNotFound => NotionWriteCause.missingRow,
        NotionApiException.codeBadRequest => NotionWriteCause.shapeRefused,
        NotionApiException.codeRateLimited => NotionWriteCause.quotaSpent,
        NotionApiException.codeServerError => NotionWriteCause.unavailable,
        NotionApiException.codeNetwork => NotionWriteCause.unreachable,
        NotionApiException.codeTimeout => NotionWriteCause.unreachable,
        NotionApiException.codeParse => NotionWriteCause.unexpectedAnswer,
        NotionApiException.codeIncomplete => NotionWriteCause.unexpectedAnswer,
        NotionApiException.codeRefusedLocally =>
          NotionWriteCause.refusedLocally,
        _ => NotionWriteCause.unexpectedAnswer,
      };

  /// The failure to show, carrying Notion's code where it had one.
  static Failure _failureOf(NotionApiException error) {
    final code = error.notionCode;
    return Failure(
      error.message,
      kind: error.kind,
      code: code == null ? error.code : '${error.code}:$code',
    );
  }
}
