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
      return NotionWriteRefused(
        none,
        Failure(
          account.intent == NotionWriteIntent.create
              ? '表里还没有这一行，而新建行这一片还不能做。'
              : '还不知道这页是新建还是更新，所以先不写。',
          kind: FailureKind.validation,
          code: 'notion.write.not_update',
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

    final properties = notionWriteProperties(plan: plan, content: content);
    final NotionBlocksWrite? body = blocks.isEmpty
        ? null
        : notionBlockChildren(blocks: blocks, webBaseUrl: webBaseUrl);

    var sent = 0;
    var columnsWritten = 0;
    var blocksAppended = 0;
    NotionWriteReceipt receipt(
      NotionRequestPlan? stoppedOn,
      NotionWriteCause? cause,
    ) => NotionWriteReceipt(
      requestsSent: sent,
      columnsWritten: columnsWritten,
      blocksAppended: blocksAppended,
      stoppedOn: stoppedOn,
      cause: cause,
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
        final failure = await _ask(
          () => _client.updatePageProperties(
            pageId: pageId.trim(),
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
      final failure = await _ask(
        () => _client.appendBlockChildren(
          blockId: pageId.trim(),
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
