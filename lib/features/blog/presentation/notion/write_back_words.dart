/// The sentences a write-back screen says about a write that has already started.
///
/// The account's copy (`write_account_words.dart`) is about a promise: what a write
/// *would* do, read before anything is sent. This file is about a report: how far it
/// got, which request it stopped on, and what the reader can do next. The two are
/// kept apart because they answer different questions and because a screen that
/// rendered the promise after the fact would be quoting numbers the workspace has
/// since contradicted.
///
/// Every cause sentence names the reader's next step, not the HTTP status. A stop
/// that only says "failed" sends them to press the same button again, which for the
/// ambiguous causes (`unavailable`, `unreachable`, `unexpectedAnswer`) is how one
/// paragraph ends up twice in the author's page.
library;

import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/l10n/app_localizations.dart';

/// Where a running write has got to, in requests and blocks.
///
/// Both numbers are the sender's own units rather than the article's, because they
/// are the two the reader approved on the account line above it.
String notionWriteSendingSentence(
  AppLocalizations l10n,
  NotionWriteAccount account,
  NotionWriteReceipt receipt,
) => l10n.notionWriteSendingLine(
  receipt.requestsSent,
  account.requestsTotal,
  receipt.blocksAppended,
);

/// Which request the write stopped on.
///
/// Counted from one - a reader counting buttons counts the one that failed as the
/// first thing, not the zeroth.
String notionWriteStoppedSentence(
  AppLocalizations l10n,
  NotionWriteAccount account,
  NotionWriteReceipt receipt,
) {
  final total = account.requestsTotal;
  final at = receipt.requestsSent < total
      ? receipt.requestsSent + 1
      : receipt.requestsSent;
  return l10n.notionWriteStoppedLine(at, total);
}

/// What a completed write sent.
String notionWriteDoneSentence(
  AppLocalizations l10n,
  NotionWriteReceipt receipt,
) => l10n.notionWriteDoneLine(receipt.columnsWritten, receipt.blocksAppended);

/// The label of the button that sends what is left.
///
/// Plural on the count of requests rather than on blocks, because the queue the
/// reader is resuming is the account's request list: it is the number that was
/// quoted, and the only one that has to match the approval.
String notionWriteResumeLabel(
  AppLocalizations l10n,
  NotionWriteAccount account,
  NotionWriteReceipt receipt,
) => l10n.notionWriteResumeAction(
  account.remainingAfter(receipt.requestsSent).length,
);

/// What stopped it, and what to do about it.
///
/// Total over [NotionWriteCause] on purpose: a new cause has to arrive with a
/// sentence here, and the switch makes that a compile error rather than a blank line
/// on a screen - which is the same reason `notionWriteItemSentence` switches instead
/// of mapping.
String notionWriteCauseSentence(
  AppLocalizations l10n,
  NotionWriteCause cause,
) => switch (cause) {
  NotionWriteCause.unauthorized => l10n.notionWriteCauseUnauthorized,
  NotionWriteCause.forbidden => l10n.notionWriteCauseForbidden,
  NotionWriteCause.missingRow => l10n.notionWriteCauseMissingRow,
  NotionWriteCause.shapeRefused => l10n.notionWriteCauseShapeRefused,
  NotionWriteCause.quotaSpent => l10n.notionWriteCauseQuotaSpent,
  NotionWriteCause.unavailable => l10n.notionWriteCauseUnavailable,
  NotionWriteCause.unreachable => l10n.notionWriteCauseUnreachable,
  NotionWriteCause.unexpectedAnswer => l10n.notionWriteCauseUnexpectedAnswer,
  NotionWriteCause.refusedLocally => l10n.notionWriteCauseRefusedLocally,
};
