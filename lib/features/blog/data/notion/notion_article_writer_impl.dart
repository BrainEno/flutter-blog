/// Sending a confirmed agreement, and reporting it as it goes.
///
/// The eleventh slice's job is *not* the send loop - the tenth slice already has
/// one, and two loops that each promise "exactly the requests the reader approved"
/// are two things to keep in step. So this file drives the ledger
/// [NotionWriteRepositoryImpl] holds and turns its one-shot answer into the stream a
/// watching screen needs, adding only what a page knows and a ledger does not:
///
/// **The target has to be a row Notion has, in a table Notion named.**
/// [NotionWriteAsk.pageId] and [NotionWriteAsk.tableId] are Notion's own ids, resolved
/// by the presentation half of this feature; an ask that arrived without either, whose
/// page parent was never read, or whose parent is another table, is refused here rather
/// than sent. "The pre-flight read returned nothing" is a refusal and not a pass:
/// silence is not evidence that the page lives in the configured table.
/// Notion would refuse it too - but by then the author has pressed confirm, and a
/// table whose names do not match the page's parent can refuse *after* the first
/// chunk of the body landed, which is the state nobody wanted.
///
/// **The copy has to still be the copy.** Nothing in the ask can prove that on its
/// own - it needs the device store - so that check runs in the caller that holds it,
/// and [NotionWriteBackRefusal.copyMoved] never comes from here. Saying which half
/// checks what is the point of the split: the ask is the domain's record of the
/// agreement, and the device is the presentation layer's business.
///
/// **Progress is the sender's, not the screen's timer.** Each event carries the
/// receipt the ledger produced after a request the workspace confirmed, so the
/// number on the screen is never a number the app invented.
///
/// **A closed stream, not a cancelled write.** Notion has no rollback and no
/// idempotency key, so a sheet that is dismissed mid-write cannot un-send a batch
/// (ADR 0015). What the screen *can* do is stop listening: the ledger runs to its
/// terminal answer, the events after that are dropped, and the next sentence the
/// author reads is the receipt. A `cancel()` that pretended to stop the requests
/// would be a lie with a nicer animation.
library;

import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';

/// The write-back over the tenth slice's sender.
class NotionArticleWriterImpl implements NotionArticleWriter {
  const NotionArticleWriterImpl({required NotionWriteRepository ledger})
    : _ledger = ledger;

  final NotionWriteRepository _ledger;

  @override
  Stream<NotionWriteBackResult> write(NotionWriteAsk ask) {
    final refusal = _refusalOf(ask);
    if (refusal != null) {
      return Stream<NotionWriteBackResult>.value(
        NotionWriteBackRefused(refusal),
      );
    }
    final results = StreamController<NotionWriteBackResult>();
    // One unawaited task: the ledger is awaited once, and every event it produces
    // goes through the controller. `unawaited` is the point - a caller that stops
    // listening has no way to reach in here, and the controller's `isClosed` checks
    // are what keep a late event from throwing at a screen that already left.
    unawaited(_run(ask, results));
    return results.stream;
  }

  /// Sends [ask]'s requests as a **new row** of the table it names.
  ///
  /// The refusals are [write]'s list with the two the row itself answers dropped - a create
  /// has no page to check its parent against, because producing that page is the first
  /// request's job - and one added: the agreement has to have been drawn up as a create.
  /// What it must have is a table, because `POST /v1/pages` is addressed to a data source:
  /// the one case where [NotionWriteAsk.tableId] is not merely the reader's configuration
  /// but the address of the write.
  @override
  Stream<NotionWriteBackResult> create(NotionWriteAsk ask) {
    // Asked before anything else, because it is the answer the reader can act on least: an
    // ask built as an update and sent through this verb is the app's own routing mistake,
    // and reporting it as a missing title column would send them off to change a schema
    // that was never the problem.
    if (!ask.isCreate) {
      return Stream<NotionWriteBackResult>.value(
        const NotionWriteBackRefused(NotionWriteBackRefusal.notACreate),
      );
    }
    final refusal = _refusalOf(ask, createsRow: true);
    if (refusal != null) {
      return Stream<NotionWriteBackResult>.value(
        NotionWriteBackRefused(refusal),
      );
    }
    final results = StreamController<NotionWriteBackResult>();
    unawaited(_run(ask, results, createsRow: true));
    return results.stream;
  }

  Future<void> _run(
    NotionWriteAsk ask,
    StreamController<NotionWriteBackResult> results, {
    bool createsRow = false,
  }) async {
    // The last receipt the workspace actually confirmed. Held outside the `try`
    // because its whole job is to survive the failure below: a throw after three
    // accepted requests that reports zero is the screen telling a reader nothing
    // happened, and they then send those three requests a second time.
    NotionWriteReceipt? landed;
    // The one progress rule, written once for both verbs: only a receipt reporting *more*
    // work is worth keeping (a resume starts from an `alreadySent` count that was never
    // re-sent, and a screen that stored a lower number than it had already shown would
    // walk its own progress backwards), and a closed stream drops the event rather than
    // throwing at a sheet that already left.
    void onProgress(NotionWriteReceipt receipt) {
      if (landed == null || receipt.requestsSent >= landed!.requestsSent) {
        landed = receipt;
      }
      if (!results.isClosed) {
        results.add(NotionWriteBackProgress(receipt));
      }
    }

    try {
      final outcome = createsRow
          ? await _ledger.createArticle(
              // The table is the address of a create: `POST /v1/pages` is sent to a data
              // source, so `_refusalOf` has already refused an ask without one.
              dataSourceId: ask.tableId,
              content: ask.content,
              plan: ask.plan,
              account: ask.account,
              readerConfirmed: ask.readerConfirmed,
              blocks: ask.blocks,
              webBaseUrl: ask.webBaseUrl,
              onProgress: onProgress,
            )
          : await _ledger.writeArticle(
              pageId: ask.pageId,
              content: ask.content,
              plan: ask.plan,
              account: ask.account,
              readerConfirmed: ask.readerConfirmed,
              alreadySent: ask.alreadySent,
              blocks: ask.blocks,
              webBaseUrl: ask.webBaseUrl,
              onProgress: onProgress,
            );
      if (!results.isClosed) results.add(_terminal(outcome));
    } on Object catch (error) {
      // The ledger is written to answer, not to throw. If it ever does throw, the
      // write is reported as stopped **from the last receipt it confirmed** - the
      // worst answer would be a screen that never hears anything and sits there, and
      // the second worst one that reports a clean row after columns landed.
      if (!results.isClosed) {
        final sent = landed?.requestsSent ?? 0;
        results.add(
          NotionWriteBackStopped(
            receipt: NotionWriteReceipt(
              requestsSent: sent,
              columnsWritten: landed?.columnsWritten ?? 0,
              blocksAppended: landed?.blocksAppended ?? 0,
              // Carried even here: if the row was created and the ledger then threw, the
              // table has a row this app cannot name unless the id survives the failure.
              createdPageId: landed?.createdPageId,
              stoppedOn: _requestAfter(ask, sent),
              cause: NotionWriteCause.unexpectedAnswer,
            ),
            cause: NotionWriteCause.unexpectedAnswer,
            failure: Failure(
              '写回在中途断了。',
              kind: FailureKind.unknown,
              code: 'notion.write_back.threw',
              cause: error,
            ),
          ),
        );
      }
    } finally {
      await results.close();
    }
  }

  /// The request that was in flight when the write broke, if the list names one.
  ///
  /// Indexing the account's own list rather than inventing a plan: `stoppedOn` is
  /// what the screen points at when it says "it stopped at request N", and a
  /// number derived from anything else is a number the author never approved.
  static NotionRequestPlan? _requestAfter(NotionWriteAsk ask, int sent) =>
      sent >= 0 && sent < ask.requests.length ? ask.requests[sent] : null;

  /// One ledger answer, as this slice's words.
  static NotionWriteBackResult _terminal(NotionWriteOutcome outcome) =>
      switch (outcome) {
        NotionWriteCompleted() => NotionWriteBackDone(outcome.receipt),
        NotionWriteStopped() => NotionWriteBackStopped(
          receipt: outcome.receipt,
          cause: outcome.receipt.cause ?? NotionWriteCause.unexpectedAnswer,
          failure: outcome.failure,
        ),
        NotionWriteRefused() => NotionWriteBackRefused(
          _refusalOfCode(outcome.failure.code),
          failure: outcome.failure,
        ),
      };

  /// Which refusal this ask deserves before anything is sent, if any.
  ///
  /// Ordered by what the author can act on: a page the app cannot name is a
  /// different sentence from a table that cannot receive this article, and neither
  /// is a token problem.
  static NotionWriteBackRefusal? _refusalOf(
    NotionWriteAsk ask, {
    bool createsRow = false,
  }) {
    if (ask.tableId.trim().isEmpty) return NotionWriteBackRefusal.tableUnknown;
    if (createsRow) {
      // A create has no row to check a parent against - producing one is the first
      // request's job - so the two page checks below do not apply. What applies instead is
      // whether the new row can be *named*: without a title, or without a column to put it
      // in, Notion still creates the row, as an entry nobody finds in the table afterwards,
      // and this app can search for an article by nothing but the columns it wrote.
      if (!ask.canNameNewRow) {
        return NotionWriteBackRefusal.createNeedsTitle;
      }
    } else if (ask.pageId.trim().isEmpty) {
      return NotionWriteBackRefusal.pageUnknown;
    }
    // Before any read-back of the row: an ask whose own two halves disagree cannot be
    // repaired by asking the workspace anything, and the first request would be the body
    // the screen said stays.
    if (ask.bodyContradiction) {
      return NotionWriteBackRefusal.bodyContradiction;
    }
    // An unconfirmed parent is checked *before* a contradicted one, because the two
    // answers are different: "the workspace would not say which table this page lives
    // in" and "it says another table" send the reader to different places. Both refuse
    // here rather than at Notion, since a property map built for table B against a page
    // in table A can be refused after the first request landed.
    if (!createsRow) {
      if (ask.parentUnknown) {
        return NotionWriteBackRefusal.parentUnknown;
      }
      if (ask.parentDisagrees) {
        return NotionWriteBackRefusal.pageInAnotherTable;
      }
    }
    if (ask.requests.isEmpty) return NotionWriteBackRefusal.nothingToWrite;
    return null;
  }

  /// The tenth slice's machine codes, read back as this slice's refusals.
  ///
  /// An unmapped code is [NotionWriteBackRefusal.ledgerRefused] rather than a guess
  /// at one of the specific answers: a code this file does not know is a ledger that
  /// disagreed with the agreement for a reason nobody has worded yet, and inventing a
  /// confident sentence about it is how a screen ends up blaming the wrong thing.
  static NotionWriteBackRefusal _refusalOfCode(String? code) => switch (code) {
    'notion.write.no_page' => NotionWriteBackRefusal.pageUnknown,
    'notion.write.not_update' => NotionWriteBackRefusal.pageUnknown,
    // The misrouted create, and deliberately not folded into the line above: an ask that
    // was built as a create has no page id to be missing, and a refusal that told its
    // reader so would be describing a problem they cannot go and look at.
    'notion.write.wants_create' => NotionWriteBackRefusal.notACreate,
    'notion.create.no_title' => NotionWriteBackRefusal.createNeedsTitle,
    'notion.create.no_data_source' => NotionWriteBackRefusal.tableUnknown,
    'notion.create.wrong_intent' => NotionWriteBackRefusal.notACreate,
    'notion.create.no_id_in_answer' => NotionWriteBackRefusal.createdRowUnnamed,
    'notion.write.nothing_asked' => NotionWriteBackRefusal.nothingToWrite,
    _ => NotionWriteBackRefusal.ledgerRefused,
  };
}
