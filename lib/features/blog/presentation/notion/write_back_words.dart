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
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/core/error/failures.dart';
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

/// The line naming the row a create has already made.
///
/// Carries the page id on purpose: it is the only thing the author can find the new row by
/// once this screen closes, and the app cannot show it again later if the write stopped
/// before the flow got the record. A raw Notion id is what Notion's own URL contains, so
/// the reader can paste it there.
String notionWriteCreatedRowLine(AppLocalizations l10n, String pageId) =>
    l10n.notionWriteCreatedRowLine(pageId);

/// What a write-back that never started has to say.
///
/// Total over [NotionWriteBackRefusal] on purpose, and shared by the two places that
/// need it: the entry point, which answers in a snack bar before any sheet opens, and
/// the sheet, which answers after the author pressed send and nothing went out. One
/// switch means one list of sentences; two switches on one enum is how a reason ends
/// up with words on one screen and a blank line on another.
String notionWriteBackRefusalSentence(
  AppLocalizations l10n,
  NotionWriteBackRefusal refusal, {
  Failure? failure,
}) => switch (refusal) {
  NotionWriteBackRefusal.pageUnknown => l10n.notionWriteBlockNoPage,
  NotionWriteBackRefusal.tableUnknown => l10n.notionWriteBlockNoTable,
  NotionWriteBackRefusal.notConfigured => l10n.notionWriteBlockNotConfigured,
  NotionWriteBackRefusal.sourceNotActive =>
    l10n.notionWriteBlockSourceNotActive,
  NotionWriteBackRefusal.localNotCopy => l10n.notionWriteBlockLocalNotCopy,
  NotionWriteBackRefusal.originNotNotion =>
    l10n.notionWriteBlockOriginNotNotion,
  NotionWriteBackRefusal.otherWorkspace => l10n.notionWriteBlockOtherWorkspace,
  NotionWriteBackRefusal.pageInAnotherTable => l10n.notionWriteBlockMovedTable,
  // Read apart from the line above on purpose: one means "this page lives in another
  // table now", the other means the workspace would not say where the page lives, and
  // the second is fixed by reading again rather than by re-pointing the map.
  NotionWriteBackRefusal.parentUnknown => l10n.notionWriteBlockParentUnknown,
  NotionWriteBackRefusal.remoteUnreadable => l10n.notionWriteBlockUnreadable(
    failure?.message ?? '',
  ),
  NotionWriteBackRefusal.nothingToWrite => l10n.notionWriteBlockNothingToWrite,
  // Named rather than folded into the line above: "this table cannot receive anything
  // from this article" and "this agreement contradicts itself" are different sentences
  // to a reader, and the second one is the app's own fault.
  NotionWriteBackRefusal.bodyContradiction =>
    l10n.notionWriteBlockBodyContradiction,
  NotionWriteBackRefusal.copyMoved => l10n.notionWriteBlockCopyMoved,
  // The staleness the *sender* finds, as opposed to the one the copy relation carries: the
  // draft was saved again after this screen priced it. Kept apart from copyMoved because the
  // author's fix differs - re-price this draft, rather than go and re-copy the page.
  NotionWriteBackRefusal.articleChanged => l10n.notionWriteBlockArticleChanged,
  // A create that landed while its record did not. The sentence has to say the app will not
  // make a second row, because the reader's own next guess is that it will.
  NotionWriteBackRefusal.rowAwaitsAdoption =>
    l10n.notionWriteBlockRowAwaitsAdoption,
  // 「读不到」有两侧，而作者能修的那一侧不同：这一句说的是**这台设备**读不出自己那一行，
  // 不是 Notion 的那一页或那一张表（`remoteUnreadable` 那句会把人支去查网络）。
  NotionWriteBackRefusal.deviceUnreadable =>
    l10n.notionWriteBlockDeviceUnreadable,
  // Three create answers, and none of them is a re-wording of a line above: a table with
  // no title column is fixed in Notion's schema, an ask sent through the wrong verb is the
  // app's own bug, and an unnamed created row is the one refusal where the writer has to be
  // told *not* to press the button again.
  NotionWriteBackRefusal.createNeedsTitle =>
    l10n.notionWriteBlockCreateNeedsTitle,
  NotionWriteBackRefusal.notACreate => l10n.notionWriteBlockNotACreate,
  NotionWriteBackRefusal.createdRowUnnamed =>
    l10n.notionWriteBlockCreatedRowUnnamed,
  // A code nobody has worded is shown as the sender's own sentence, because that
  // sentence is the only fact available - and it is Chinese-written by the layer that
  // refused, not invented here.
  NotionWriteBackRefusal.ledgerRefused =>
    failure?.message ?? l10n.notionWriteBlockLedger,
};

/// What the screen knows about the page on the other side of this write.
///
/// Five sentences at most - four for an update, two different ones for a create - and they
/// are the difference between an author approving a number
/// and approving a fact: whether the app looked at the page's stamp at all, whether
/// that stamp moved after the copy was taken, and whether the body stays where it is.
/// Null means nothing to say, so the caller can spread a list without an empty line.
List<String> notionWriteBackCaveatLines(
  AppLocalizations l10n, {
  required bool checkedRemote,
  required bool remoteMoved,
  required NotionWriteBodyOmission? bodyOmission,
  int? existingBodyBlocks,
  required bool dateSkipped,
  bool creating = false,
}) => [
  // A create has no page, so the two stamp lines above it are statements about a row that
  // does not exist yet: "this page was edited after your copy" and "no stamp came back"
  // would both be invented. What a create has instead is the one line the author must read
  // before pressing - that this is not an edit but a new entry in their table.
  if (creating)
    l10n.notionWriteCaveatCreateRow
  else ...[
    if (remoteMoved) l10n.notionWriteCaveatMoved,
    if (!checkedRemote && !remoteMoved) l10n.notionWriteCaveatUnchecked,
  ],
  if (creating) l10n.notionWriteCaveatCreateTitle,
  // The body line is *three* sentences and not one, because the three cases leave the
  // reader with three different jobs. Saying "your text is not going" without saying
  // why - the app's choice, the page's own paragraphs, or a read that failed - is the
  // kind of line that gets skimmed, and an author who skims it publishes a page whose
  // body is still the old one.
  if (bodyOmission == NotionWriteBodyOmission.pageHasBody)
    l10n.notionWriteCaveatBodyHasBlocks(existingBodyBlocks ?? 1),
  if (bodyOmission == NotionWriteBodyOmission.unknown)
    l10n.notionWriteCaveatBodyUnknown,
  if (bodyOmission == NotionWriteBodyOmission.notAsked)
    l10n.notionWriteCaveatBodyUntouched,
  // The date slot is the one column this app refuses to fill from a clock. The
  // account's own list never mentions it - a slot with no value is nothing to write,
  // not a blocked slot - so without this line the author reads a table that has a
  // date column, sees no date in the list, and has no way to learn the omission was
  // deliberate.
  if (dateSkipped) l10n.notionWriteCaveatDateSkipped,
];
