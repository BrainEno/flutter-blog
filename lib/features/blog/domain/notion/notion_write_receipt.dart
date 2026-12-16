/// What a write-back did, as the app has to be able to say it.
///
/// The account (see `notion_write_account.dart`) answers "what *would* this
/// write do" before anything is sent. This file answers the question that only
/// exists afterwards: how far it got, and on which request it stopped. The two
/// are deliberately separate types - the account is a promise a reader approves
/// and must never change while the write runs, while a receipt is a report of
/// what happened to that promise. Rendering an account as if it were a receipt
/// is how a screen ends up saying "12 blocks written" about a write that stopped
/// at the second request.
///
/// It lives in the domain because the sender has to hand it to a screen, and the
/// architecture gate (`scripts/tests/test_platform_configs.py`) forbids
/// `presentation/` from reading anything under `features/*/data/` - the same
/// reason the write report does (`notion_write_outcome.dart`) and the same reason
/// the read side models Notion's JSON in `notion_block.dart`: modelling an
/// answer is not the same job as asking for one.
library;

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';

/// Why a write stopped, in the app's own words.
///
/// Notion's HTTP status and its own machine code (`validation_error`,
/// `object_not_found`, `restricted_resource`, …) are the transport's business;
/// this is the short list of answers a reader can *act* on, and it is a list
/// rather than the raw code because the cures differ and the codes overlap. A
/// screen that switched on `NotionApiException.code` would be a screen with
/// Notion's vocabulary in its widget tree, and a screen that switched on the
/// HTTP status would be one that cannot tell "the row is gone" from "the shape
/// was refused" - both of which arrive as a 404/400 family answer with a status
/// a reader cannot read.
enum NotionWriteCause {
  /// The credential is gone or was revoked mid-write. The cure is the source
  /// page, and the blocks already appended stay in the workspace.
  unauthorized,

  /// The integration can read this table and cannot write it. Different from
  /// [unauthorized]: the token works, the sharing does not include writing.
  forbidden,

  /// The row this write was addressed to is not there any more - deleted in the
  /// workspace, or unshared with the integration while the write was queued.
  missingRow,

  /// Notion refused the shape of one request: a column the data source does not
  /// have, an option a `select` does not offer, a `code` language it rejects.
  /// Which request it was is on the receipt, and the account already names what
  /// that request carried.
  shapeRefused,

  /// The workspace's quota is spent. Retryable, and the resume point is the
  /// whole batch that was refused.
  quotaSpent,

  /// Notion was unavailable (5xx). **Not retried by the client**, because a 500
  /// says nothing about whether the write landed and an append has no idempotency
  /// key: the reader is told it stopped and decides.
  unavailable,

  /// The request never reached Notion, or never came back in time. Nothing about
  /// the workspace changed, so a retry of the same batch is the right next step.
  unreachable,

  /// Notion answered something this app does not understand. Reported rather
  /// than assumed to have worked.
  unexpectedAnswer,

  /// The app refused its own request before asking - an over-cap batch, an
  /// empty payload, a row with no id. A bug above the transport, and the reason
  /// it never left the device is worth saying out loud.
  refusedLocally,
}

/// How far one write-back got.
///
/// Every field is a count of what the *workspace accepted*, not of what the app
/// intended: [requestsSent] only ever advances after a request answered 2xx, so
/// a receipt taken at `stoppedOn` is safe to resume from with
/// [NotionWriteAccount.remainingAfter] - which is the only reason a partially
/// written article can be finished rather than left half-changed.
final class NotionWriteReceipt {
  const NotionWriteReceipt({
    required this.requestsSent,
    required this.columnsWritten,
    required this.blocksAppended,
    this.stoppedOn,
    this.cause,
    this.createdPageId,
  });

  /// A write that had not started: nothing asked, nothing sent.
  const NotionWriteReceipt.none()
    : requestsSent = 0,
      columnsWritten = 0,
      blocksAppended = 0,
      stoppedOn = null,
      cause = null,
      createdPageId = null;

  /// How many of the account's requests were accepted, in send order.
  final int requestsSent;

  /// The columns the row now holds from this write.
  final int columnsWritten;

  /// The body blocks the workspace now holds from this write.
  ///
  /// Blocks, not batches: this is the number that has to be comparable with the
  /// account's `blocksSent` for a screen to say "the body is complete", and the
  /// reader counts paragraphs rather than requests.
  final int blocksAppended;

  /// The request this write stopped on, or null when every promised request went
  /// out.
  final NotionRequestPlan? stoppedOn;

  /// Why it stopped, when it did.
  final NotionWriteCause? cause;

  /// The row this write **created**, when it created one.
  ///
  /// Null for a write into an existing row, which is almost every write - and the
  /// distinction is the whole reason this is a field rather than a caller's guess: a
  /// create that stopped on the body has still left a new row in the author's table, and
  /// a report that cannot say its id is a report that lets the app create a second copy
  /// of the same article on the next press. Whatever reads this field has to remember the
  /// id even when [isComplete] is false; `NotionWriteBackFlow` does, and records the
  /// device row's provenance from it.
  final String? createdPageId;

  /// Whether the write did everything the account promised.
  bool get isComplete => stoppedOn == null;

  /// What is left to send, read off the account this write was made from.
  ///
  /// The account is an argument rather than a field because it is the promise
  /// and this is the report: keeping a reference here would let a receipt outlive
  /// the plan it describes and quietly answer "what is left" from an account that
  /// a reader has since edited.
  List<NotionRequestPlan> remainingIn(NotionWriteAccount account) =>
      account.remainingAfter(requestsSent);

  @override
  bool operator ==(Object other) =>
      other is NotionWriteReceipt &&
      other.requestsSent == requestsSent &&
      other.columnsWritten == columnsWritten &&
      other.blocksAppended == blocksAppended &&
      other.stoppedOn == stoppedOn &&
      other.cause == cause &&
      other.createdPageId == createdPageId;

  @override
  int get hashCode => Object.hash(
    requestsSent,
    columnsWritten,
    blocksAppended,
    stoppedOn,
    cause,
    createdPageId,
  );

  @override
  String toString() =>
      'NotionWriteReceipt(sent: $requestsSent, columns: $columnsWritten, '
      'blocks: $blocksAppended${createdPageId == null ? '' : ', created: $createdPageId'}'
      '${stoppedOn == null ? '' : ', stopped: ${cause?.name}'}'
      ')';
}

/// How one write-back ended.
///
/// Three answers and not two, because "it stopped partway" and "it never started"
/// are different things to show a reader: after a partial write the workspace has
/// been changed and the remaining batches still have to be offered, while a
/// refusal means nothing left the device and the reader has a column or a map to
/// go and fix. Collapsing them is how a screen says "write failed, try again"
/// beside an article whose tags are already written and whose body is not.
sealed class NotionWriteOutcome {
  const NotionWriteOutcome();

  /// What happened, as far as it went. A refusal has an empty receipt.
  NotionWriteReceipt get receipt;

  /// Whether every request the account promised was accepted.
  bool get isComplete => receipt.isComplete;

  /// The requests this write has not made yet, read off the account it was run
  /// from. Empty when [isComplete].
  List<NotionRequestPlan> remainingIn(NotionWriteAccount account) =>
      receipt.remainingIn(account);
}

/// Every request went out.
final class NotionWriteCompleted extends NotionWriteOutcome {
  const NotionWriteCompleted(this.receipt);

  @override
  final NotionWriteReceipt receipt;
}

/// Some requests went out and one did not.
final class NotionWriteStopped extends NotionWriteOutcome {
  const NotionWriteStopped({required this.receipt, required this.failure});

  @override
  final NotionWriteReceipt receipt;

  /// The failure to show, in the app's vocabulary. The cause
  /// ([NotionWriteReceipt.cause]) says which kind of stop it was; this says what
  /// to tell the reader about it.
  final Failure failure;
}

/// Nothing was sent: the account does not permit the write, or the request could
/// not be built at all.
final class NotionWriteRefused extends NotionWriteOutcome {
  const NotionWriteRefused(this.receipt, this.failure);

  /// Always the empty receipt; it exists so that [receipt] is never a question.
  @override
  final NotionWriteReceipt receipt;

  final Failure failure;
}

/// Whether the refused request is *known* not to have been applied.
///
/// The distinction decides what the reader's next button is, and it is the one
/// thing a write cannot learn from its own side: a 429, a 403, a 404 and a 400 are
/// all answered about a request Notion never took, so sending that batch again
/// costs one write. A 500, a timeout and a dropped connection say only that the
/// app did not hear - the batch may be in the author's page already, and Notion
/// gives an append no idempotency key with which to ask.
///
/// So this is not a nicety: resuming an ambiguous stop is how a paragraph ends up
/// twice. Where this is false, the next step is to read the row and see, and the
/// resume button has to be the *second* choice rather than the obvious one.
extension NotionWriteCauseSafety on NotionWriteCause {
  bool get requestWasDefinitelyRejected => switch (this) {
    NotionWriteCause.unauthorized => true,
    NotionWriteCause.forbidden => true,
    NotionWriteCause.missingRow => true,
    NotionWriteCause.shapeRefused => true,
    NotionWriteCause.quotaSpent => true,
    NotionWriteCause.refusedLocally => true,
    // The three where the answer never arrived in a form this app could read.
    NotionWriteCause.unavailable => false,
    NotionWriteCause.unreachable => false,
    NotionWriteCause.unexpectedAnswer => false,
  };
}
