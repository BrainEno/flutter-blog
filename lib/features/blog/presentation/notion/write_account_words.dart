import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/presentation/notion/mapping_words.dart';
import 'package:belog/l10n/app_localizations.dart';

// Says what a write account means, in the reader's language.
//
// The account is a diagnosis. `why = optionsNeverRead, words = [散文]` is the fact,
// and the fact is only useful once it is a sentence a reader can act on - which
// field, which column, and what to do about it. The same argument that put the
// reading side's wording in `mapping_words.dart` (ADR 0016: a column mapping
// complaint is a diagnosis and not decoration) puts this file beside it, because two
// screens will have to say these things - the confirmation before a write and the
// report after one - and one problem must not get two sentences.
//
// The functions take `AppLocalizations` rather than a `BuildContext` so a bloc, a
// widget test, or a log line can call them, exactly as `mapping_words.dart` does.
//
// Nothing here decides what to show. The grouping is offered as lists
// ([notionWriteCarriedLines], [notionWriteMissingLines]) and the account's own
// [NotionWriteAccount.asksToConfirm] says whether a confirmation is owed at all: a
// screen that softened either of those would be choosing between the reader's
// decision and the app's convenience, and the program's rule (the writing side
// confirms, the reading side does not) is the reason the choice is made here.

/// The headline of a confirmation: what kind of write this is.
///
/// A create and an update are different decisions to make, and `unknown` is answered
/// with a sentence of its own instead of being rounded to either. That is the whole
/// reason the intent is a three-value enum: a screen that promised "this changes your
/// row" and added a duplicate instead would teach the reader that nothing on this
/// screen can be trusted.
String notionWriteHeadline(AppLocalizations l10n, NotionWriteAccount account) {
  if (!account.canWrite) {
    // Two dead ends, and they are fixed in different places: one sends the reader to
    // the source settings (the map names no title column), the other to the article
    // (there is nothing in it this table could receive). Falling back to the second
    // wording would be a guess, so the fallback only happens if the account is
    // inconsistent, which its own test rules out.
    final stopper = account.blocked.firstWhere(
      (item) =>
          item.why == NotionAccountWhy.noTitleColumn ||
          item.why == NotionAccountWhy.nothingToWrite,
      orElse: () => const NotionAccountItem(
        kind: NotionAccountItemKind.row,
        field: 'body',
        state: NotionAccountItemState.blocked,
        why: NotionAccountWhy.nothingToWrite,
      ),
    );
    return switch (stopper.why) {
      NotionAccountWhy.noTitleColumn => l10n.notionWriteStopNoTitleColumn,
      _ => l10n.notionWriteStopNothingToWrite,
    };
  }
  return switch (account.intent) {
    NotionWriteIntent.update => l10n.notionWriteHeadlineUpdate,
    NotionWriteIntent.create => l10n.notionWriteHeadlineCreate,
    NotionWriteIntent.unknown => l10n.notionWriteHeadlineUnknown,
  };
}

/// What this screen is called, in the reader's language.
///
/// Two titles and one switch, because the sheet now does two different things to the
/// author's workspace. The standing title says "write this back to the row" - and a
/// create has no row to write back to, so that heading would be describing a different
/// write than the one the button below it performs. A heading is the one line a reader
/// is guaranteed to read, which is why the create gets its own rather than borrowing
/// the headline a few lines further down.
String notionWriteTitle(AppLocalizations l10n, NotionWriteAccount account) =>
    account.intent == NotionWriteIntent.create
    ? l10n.notionWriteBackTitleCreate
    : l10n.notionWriteBackTitle;

/// What the consent button says.
///
/// Same rule as the title, one store higher: the word on the button is the thing the
/// author is agreeing to, and "write it back" over a write that adds a row is a
/// consent obtained with the wrong sentence.
String notionWriteConfirmLabel(
  AppLocalizations l10n,
  NotionWriteAccount account,
) => account.intent == NotionWriteIntent.create
    ? l10n.notionWriteConfirmCreateAction
    : l10n.notionWriteConfirmAction;

/// The cost of the write, in the numbers the sender will use.
///
/// One sentence, two shapes. A body that fits in a single append is not worth the
/// word "chunk" - the reader has no decision to make about how it was cut up - while
/// a body that needs four appends is, because that number is the workspace's quota
/// being spent, and a reader who cares about it is the reason the count exists.
String notionWriteCost(AppLocalizations l10n, NotionWriteAccount account) {
  final chunks = account.bodyChunks.length;
  if (chunks > 1) {
    return l10n.notionWriteCostChunks(
      account.requestsTotal,
      account.written.length,
      account.blocksSent,
      chunks,
    );
  }
  return l10n.notionWriteCost(
    account.requestsTotal,
    account.written.length,
    account.blocksSent,
    account.richTextUnits,
  );
}

/// The lines the write carries, one sentence each.
List<String> notionWriteCarriedLines(
  AppLocalizations l10n,
  NotionWriteAccount account,
) => [for (final item in account.written) notionWriteItemSentence(l10n, item)];

/// The lines the write leaves out, and the lines it carries changed.
///
/// One list, because a screen shows them under one heading and the sentence itself
/// carries the difference ("写不进去" against "和写的不一样"). The title-column dead
/// end is skipped: it is already the headline, and a confirmation that said it twice
/// would read like two problems.
///
/// Blocked first, degraded after, in that order and on purpose: a reader who is
/// deciding whether to press the button needs the missing things before the
/// cosmetically-changed ones.
List<String> notionWriteMissingLines(
  AppLocalizations l10n,
  NotionWriteAccount account,
) => [
  for (final item in account.blocked)
    if (item.why != NotionAccountWhy.noTitleColumn)
      notionWriteItemSentence(l10n, item),
  for (final item in account.degraded) notionWriteItemSentence(l10n, item),
];

/// One line of the account, in the reader's language.
///
/// Total over [NotionAccountWhy], so a reason added to that enum fails here rather
/// than reaching a reader as a blank string - the same reason [notionIssueSentence]
/// switches instead of mapping.
String notionWriteItemSentence(AppLocalizations l10n, NotionAccountItem item) {
  final field = notionFieldLabel(l10n, item.field);
  final name = item.name ?? '';
  return switch (item.why) {
    NotionAccountWhy.columnWritten => l10n.notionWriteWhyColumnWritten(
      field,
      name,
    ),
    NotionAccountWhy.bodyWritten => l10n.notionWriteWhyBody(item.count),
    NotionAccountWhy.columnAbsent => l10n.notionWriteWhyColumnAbsent(
      field,
      name,
    ),
    NotionAccountWhy.columnReadOnly => l10n.notionWriteWhyColumnReadOnly(
      field,
      name,
      item.detail ?? '',
    ),
    NotionAccountWhy.columnWrongType => l10n.notionWriteWhyColumnWrongType(
      field,
      name,
      item.detail ?? '',
    ),
    // The words are joined with an ASCII separator on purpose, as in the payload:
    // a Chinese enumeration comma inside an English sentence is a typo to a reader
    // who only speaks English, and one ARB string cannot have two separators.
    NotionAccountWhy.optionMissing => l10n.notionWriteWhyOptionMissing(
      field,
      name,
      item.words.join(', '),
    ),
    // Its own sentence, and the difference is the point: retyping the tag cures
    // [optionMissing] and does nothing for this one, which is cured by letting the
    // app read the table again. Merging the two would send a reader to edit a tag
    // that was never the problem - the cost of a conflated reason, paid by the person
    // with no way to check.
    NotionAccountWhy.optionsNeverRead => l10n.notionWriteWhyOptionsNeverRead(
      field,
      name,
    ),
    NotionAccountWhy.needsIdentity => l10n.notionWriteWhyNeedsIdentity(
      field,
      name,
    ),
    NotionAccountWhy.wouldOverwriteTitle => l10n.notionWriteWhyOverwritesTitle(
      field,
      name,
    ),
    NotionAccountWhy.noTitleColumn => l10n.notionWriteStopNoTitleColumn,
    NotionAccountWhy.nothingToWrite => l10n.notionWriteStopNothingToWrite,
    // The picture gets its wording from the count, because the two answers differ by
    // more than tone: a body that carries the pictures lost only the cover, and a body
    // that carries none lost the pictures too.
    NotionAccountWhy.imageNotWritable =>
      item.count > 0
          ? l10n.notionWriteWhyImageLinked(item.count)
          : l10n.notionWriteWhyImageNotWritten,
    NotionAccountWhy.headingLevelClamped => l10n.notionWriteWhyHeading(
      item.count,
    ),
    NotionAccountWhy.attributionNotWritten => l10n.notionWriteWhyAttribution(
      item.count,
    ),
    NotionAccountWhy.imageAltNotWritten => l10n.notionWriteWhyImageAlt(
      item.count,
    ),
    NotionAccountWhy.imageUrlNotAbsolute => l10n.notionWriteWhyImageUrl(
      item.count,
    ),
  };
}
