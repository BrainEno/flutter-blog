// The agreement an article page makes with its author before it writes, and the
// news that comes back after the write is sent.
//
// The tenth slice built two halves of this: [NotionWriteAccount], which says what
// a write costs, and [NotionWriteOutcome], which says what the workspace did.
// Neither one is the thing a page has to hold, because a page has to answer three
// questions the transport never asks:
//
// * **Which row is this?** Notion's own page id, and the table it belongs to. An
//   app that addressed a row by the no-wave slug or by its own device id would be
//   naming a row the workspace never had - `ArticleRef.id` is "the public slug for
//   a remote source, the device id for the local library", and neither of those is
//   a page id (ADR 0013, ADR 0016).
// * **Whose copy of it is this?** A local article that came out of a workspace is
//   a copy with a record of where it came from and what the page had said when it
//   was taken. That record is the only honest way to tell "write this back to the
//   page I copied" apart from "write this back to whatever page has a similar
//   name", and the difference is what ADR 0014 was settled on.
// * **Did anything move since the agreement was made?** The confirmation screen
//   quotes a price; a write that charges a different one is a broken promise, and
//   the only cure is to check the numbers the agreement was built from again.
//
// So this file is the composition: one ask, and the result family the screen and
// the sender both talk in. The ask is a value, not a builder - it holds the parts
// the tenth slice's account was computed from, so a sender that walks
// [NotionWriteAsk.requests] is walking the list the reader approved.
import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';

/// What the app is about to change, and where.
final class NotionWriteAsk {
  const NotionWriteAsk({
    required this.content,
    required this.plan,
    required this.account,
    required this.pageId,
    required this.tableId,
    this.blocks = const [],
    this.webBaseUrl,
    this.localArticleId,
    this.localRevision,
    this.originRecord,
    this.readerConfirmed = false,
    this.alreadySent = 0,
    this.dateColumnSkipped = false,
    this.bodyOmission,
    this.existingBodyBlocks,
    this.remoteEditedAt,
    this.remoteParentId,
  });

  /// The fields to write. Never a summary the app cut itself - the content type
  /// says why.
  final NotionWriteContent content;

  /// What the configured map and the table's live schema say about those fields.
  final NotionWritePlan plan;

  /// The price the author was shown. [requests] is read off it, so a write cannot
  /// make a request the screen did not count.
  final NotionWriteAccount account;

  /// The page this write goes to, **in Notion's own form**.
  ///
  /// Empty means the app never found one, and that is an answer the screen shows
  /// rather than a write the sender attempts.
  final String pageId;

  /// The data source that page belongs to, as the app was told to read it.
  ///
  /// Kept beside [pageId] because the two are one fact: writing a page of table A
  /// through the column names of table B lands values in columns that do not
  /// exist, which Notion answers with a refusal - after the author pressed confirm.
  /// [remoteParentId] is what the workspace says the parent really is.
  final String tableId;

  /// Whether a person has approved this exact agreement.
  ///
  /// Carried on the ask rather than passed at the last moment, because the screen
  /// that gets the approval and the ask it approved are the same object: a bool a
  /// caller forgets to flip is a write sent without a reader, and the sender checks
  /// this against [NotionWriteAccount.asksToConfirm] before its first request.
  final bool readerConfirmed;

  /// Requests already sent, for a write that is being resumed.
  ///
  /// Zero for a fresh agreement. The ledger counts these as sent without sending them,
  /// which is what lets a receipt say how far the row got after a stop - and why a
  /// resume may not be handed an index outside the list.
  final int alreadySent;

  /// The same agreement, with the reader's answer and a resume point.
  ///
  /// Copy rather than mutate: the screen quotes [NotionWriteAsk] and the sender runs
  /// what the screen was shown, so the only way the two can disagree is a second ask
  /// built from the first.
  NotionWriteAsk confirmed({int sent = 0}) => NotionWriteAsk(
    content: content,
    plan: plan,
    account: account,
    pageId: pageId,
    tableId: tableId,
    blocks: blocks,
    webBaseUrl: webBaseUrl,
    localArticleId: localArticleId,
    localRevision: localRevision,
    originRecord: originRecord,
    remoteEditedAt: remoteEditedAt,
    remoteParentId: remoteParentId,
    dateColumnSkipped: dateColumnSkipped,
    bodyOmission: bodyOmission,
    existingBodyBlocks: existingBodyBlocks,
    readerConfirmed: true,
    alreadySent: sent,
  );

  /// The body as the app holds it, or empty when this write leaves the body alone.
  final List<ArticleBlock> blocks;

  /// The site address a relative picture path is resolved against.
  final String? webBaseUrl;

  /// The device row this page came from, when it is a copy.
  final String? localArticleId;

  /// The revision of that row the agreement was read from.
  final int? localRevision;

  /// Whether this write left the table's date column alone on purpose.
  ///
  /// True when the column exists and would have accepted a value, but the app is
  /// holding no *authored* date for the article. An app that filled a publication
  /// date with "the minute this row was last saved on this device" would be writing
  /// a fact nobody authored, and the workspace has no way to tell that later.
  ///
  /// Kept as a stated fact on the ask rather than left to the screen, because the
  /// screen's job is to say what the write does - and "nothing" is the one thing a
  /// list of targets never shows.
  final bool dateColumnSkipped;

  /// Why the page's body was left alone, or null when this write sends it.
  ///
  /// The omission needs its own reason rather than one shared sentence, because the
  /// two cases have different cures and different authors to blame: one is this app
  /// declining to rewrite prose it only ever re-blocked for reading, the other is the
  /// workspace already holding paragraphs this build cannot remove.
  final NotionWriteBodyOmission? bodyOmission;

  /// How many body blocks the page had when the agreement was read.
  ///
  /// Shown with [NotionWriteBodyOmission.pageHasBody] so the author can find the
  /// paragraphs on screen. Null when nobody counted.
  final int? existingBodyBlocks;

  /// The copy's record, when this page is a copy.
  ///
  /// Whole rather than a timestamp, because "is this row the copy of that page"
  /// needs the origin, its namespace and the device id together: two workspaces
  /// share one API origin, so any subset can name a different copy (ADR 0013).
  final ArticleProvenance? originRecord;

  /// The page's own last-edited stamp, read when this agreement was made.
  ///
  /// Null means nobody looked. A screen that hides the question is worse than one
  /// that admits it did not ask, so the null case is said out loud.
  final DateTime? remoteEditedAt;

  /// The data source the workspace named as the page's parent, when it was read.
  ///
  /// Compared with [tableId] before writing: a page that has been moved to another
  /// table between reading and writing would take the first table's column names
  /// and be refused for them.
  final String? remoteParentId;

  /// The requests the author approved, in send order.
  List<NotionRequestPlan> get requests => account.requests;

  /// Whether this write touches the page's body at all.
  ///
  /// The difference matters twice over: it is a smaller price, and it is the
  /// honest answer to "did this app rewrite my prose", because a page sent out of
  /// Markdown arrives as blocks the app chose.
  bool get hasBlockChanges => account.blocksSent > 0;

  /// Whether this agreement creates a row instead of writing into one.
  ///
  /// Read off the account rather than a second flag, because the account is the promise the
  /// reader approved: an ask that says create while its account plans an update is two
  /// documents about one write, and the sender has no way to tell which one was shown.
  bool get isCreate => account.intent == NotionWriteIntent.create;

  /// Whether the table has a column to name a created row with.
  ///
  /// Only a create is asked: updating a row addresses it by id, so a missing title column
  /// costs the reader a diagnosis rather than a row.
  bool get hasTitleColumn => account.titleColumn != null;

  /// Whether this write could produce a row somebody can find again.
  ///
  /// Two ways to fail this, and the same sentence covers both because the reader's fix is
  /// the same shape - go make a name exist: the table marks no column as its title, or the
  /// article has no title to put in the one it does mark. The second is the one a screen
  /// would otherwise miss: an empty title is not carried into the plan at all, so the
  /// column is there, the properties are built without it, and `POST /v1/pages` answers
  /// with an entry called "Untitled" in the author's table.
  bool get canNameNewRow => hasTitleColumn && content.title.trim().isNotEmpty;

  /// Whether the author's edited prose is going to the workspace with this write.
  bool get writesBody => account.blocksSent > 0 && bodyOmission == null;

  /// Whether the page's own paragraphs are staying, and the reader has to be told.
  ///
  /// Both remaining omissions count, not just the one with evidence: an app that could
  /// not read the page's blocks is in exactly the same position as one that read them -
  /// the author's edited prose is not going out. Saying "left on the server" only for
  /// `pageHasBody` would let a failed read slide past the confirmation screen, which is
  /// the difference between an author approving an omission and discovering one.
  bool get bodyLeftOnServer =>
      bodyOmission == NotionWriteBodyOmission.pageHasBody ||
      bodyOmission == NotionWriteBodyOmission.unknown;

  /// Whether this agreement contradicts itself about the body.
  ///
  /// The entry point cannot build one by accident - the omission and the blocks come
  /// from the same three lines of `prepareCopy` - but an ask that says "the page keeps
  /// its body" while carrying blocks would send prose the screen promised to leave
  /// alone, and Notion's append cannot be taken back from this app (there is no delete
  /// verb). Refused on its own sentence rather than reconciled by dropping either half:
  /// silently ignoring the blocks would be the same lie with a different shape.
  bool get bodyContradiction => bodyOmission != null && blocks.isNotEmpty;

  /// Whether there is a row, a table, and something to send to either.
  bool get canWrite =>
      tableId.trim().isNotEmpty &&
      !bodyContradiction &&
      requests.isNotEmpty &&
      (isCreate
          // A create addresses a table rather than a row: no parent to confirm, no id to
          // check - and the new row has to be nameable, which is the one thing an update
          // never needs (it addresses the row by id).
          ? canNameNewRow
          : pageId.trim().isNotEmpty && parentConfirmed);

  /// Whether the page's parent is known and does not match the configured table.
  bool get parentDisagrees => !parentUnknown && !parentConfirmed;

  /// Whether the workspace confirmed this page belongs to [tableId].
  ///
  /// **Confirmed**, not "did not contradict": the write addresses the page through
  /// column names that belong to one particular table, and a page whose parent was
  /// missing, unparseable, or of a type this app does not read is a page in an
  /// unknown table. Silence is not a match, and an ask that treated it as one would
  /// let a pre-flight read that answered nothing become permission to write.
  bool get parentConfirmed =>
      remoteParentId != null &&
      remoteParentId!.trim().isNotEmpty &&
      remoteParentId!.trim() == tableId.trim();

  /// Whether the parent could not be read as a table at all.
  ///
  /// A blank id is unknown, not a match: not one table is named by an empty string,
  /// and a comparison that trimmed only one side would let a page whose parent answered
  /// `"   "` through as if the workspace had confirmed it.
  bool get parentUnknown =>
      remoteParentId == null || remoteParentId!.trim().isEmpty;

  /// Whether the row moved on the device since the agreement was read.
  ///
  /// [record] is what the device believes about this article's origin *now*, and
  /// [currentLocalRevision] the revision of its row now. A record naming a
  /// different device row is not this article's provenance - which is itself the
  /// answer: something rewrote the copy relation after this screen was built.
  ///
  /// An ask that has no origin record is not asking this question at all - there is no
  /// copy relation to have moved - so it agrees with whatever the device holds, which is
  /// how a page opened straight from a workspace stays writable.
  ///
  /// A copy that *does* name a row answers false when either revision is missing. The
  /// revision is the whole of the comparison there, and an agreement this app cannot
  /// check is not an agreement it observed: reading it as one would let an ask assembled
  /// without `localRevision` - by a caller, or by a later screen that forgot to stamp
  /// one - send text the author never saw priced. The flow always stamps the revision it
  /// read, so the only way to reach this branch is to have lost it.
  bool stillAgreesAboutThisPage({
    required ArticleProvenance? record,
    required int? currentLocalRevision,
  }) {
    // The revision is compared for **every** ask that stamped one, not only for a copy. A
    // create is the case that matters most: the sheet quoted the draft at revision 4, the
    // editor saved again, and the POST would put revision 4's text in the table while the
    // author is looking at revision 5 on screen. "No copy relation can have moved" is not an
    // argument for sending a document nobody priced.
    final priced = localRevision;
    if (priced != null) {
      final now = currentLocalRevision;
      // Missing on either side is a refusal, not a pass: an agreement this app cannot check is
      // an agreement it did not check.
      if (now == null || priced != now) return false;
    } else if (originRecord != null) {
      return false;
    }
    if (originRecord == null) return record == null;
    return record != null &&
        record.localArticleId == originRecord!.localArticleId &&
        record.origin == originRecord!.origin &&
        record.originNamespace == originRecord!.originNamespace;
  }

  /// Whether Notion's page has been edited since the copy was taken.
  ///
  /// True only when both stamps are known. The question is asked for a copy,
  /// because [ArticleProvenance.originUpdatedAt] is the page's stamp at the moment
  /// it was copied - the one number that makes "the page moved after you took this
  /// copy" a fact rather than a guess. For a page opened straight from a workspace
  /// the app holds no such stamp, and the screen says it did not check.
  bool get remoteMovedSinceCopy =>
      originRecord != null &&
      remoteEditedAt != null &&
      remoteEditedAt!.isAfter(originRecord!.originUpdatedAt);

  /// Whether this agreement has to be confirmed by hand.
  ///
  /// The account's own reasons (an image dropped, a heading clamped, a body
  /// replaced) plus the two this file adds: a page that moved since the copy was
  /// taken, and a page whose parent is not the table the map reads.
  /// The body case: an author who edited the copy on this device and is about to be
  /// told their edits are not going must confirm that, not just the columns.
  bool get asksToConfirm =>
      account.asksToConfirm ||
      remoteMovedSinceCopy ||
      parentDisagrees ||
      bodyLeftOnServer;
}

/// Why the page's body is not part of this write.
enum NotionWriteBodyOmission {
  /// This entry point never asked: the page was read out of the workspace, and the app
  /// is holding a re-blocking of what Notion already has. Sending it would replace
  /// paragraphs nobody edited with near-identical ones.
  notAsked,

  /// The app could not read whether the page has body blocks. Left out rather than
  /// guessed: the guess that costs an author's prose is the one that says "empty" and
  /// then appends a second copy of the article onto the first.
  unknown,

  /// The page already has body blocks, and Notion's append **adds** rather than
  /// replaces. Without a delete verb this app cannot write an edited body over an
  /// existing one - it can only put the article in the page twice, which no amount of
  /// confirmation turns into what the author asked for.
  pageHasBody,
}

/// Why a write never started.
///
/// Each one is a sentence the author can act on, which is why they are kept apart;
/// a single "cannot write" would leave a reader staring at a table they cannot
/// tell apart from a broken token.
enum NotionWriteBackRefusal {
  /// The app has no Notion page id for this article, in any of the three ways it
  /// looks one up. The page came from somewhere the app cannot point at.
  pageUnknown,

  /// No table is configured as the current reading source, so there is nothing to
  /// write into and no column names to use.
  tableUnknown,

  /// The page the app was about to write is not in the table the map reads - it was
  /// moved, or it was reached from another workspace.
  pageInAnotherTable,

  /// The page's parent could not be read as a table this app understands: no parent,
  /// a parent of a type it does not handle, or one whose id field was empty.
  ///
  /// Its own value rather than [pageInAnotherTable], because the reader's next step
  /// differs - one answer means "this page lives elsewhere now", the other means "the
  /// workspace would not say where this page lives", which is a thing to go and re-read
  /// rather than to re-point the map at.
  parentUnknown,

  /// Nothing this article holds can go into this table: every slot is blocked.
  nothingToWrite,

  /// This write would create a row that has no name: no title column, or no title.
  ///
  /// `POST /v1/pages` succeeds in both cases and the table gains an entry called
  /// "Untitled", which this app can neither find again nor delete, so nothing is sent.
  /// Distinct from [nothingToWrite]: there the table cannot receive *this article*; here it
  /// can receive rows, just not named ones.
  createNeedsTitle,

  /// The verb asked for a create and the agreement was not built for one (or the other
  /// way round). The two writes differ in what their first request *is*, so one agreement
  /// cannot be sent through both: the entry point picks the verb from the article's own
  /// provenance, and this refusal is what a mismatched pair means.
  notACreate,

  /// The row was created and Notion did not say which one.
  ///
  /// The one failure this app cannot take back: the article is now in the author's table
  /// under an id nothing can record, so pressing again makes a second copy. The screen has
  /// to say that plainly and offer no retry.
  createdRowUnnamed,

  /// The agreement says the body stays on the page and also carries body blocks.
  ///
  /// Its own value because the reader's action is "this was the app's mistake, send
  /// nothing" - there is nothing in the workspace to fix, and re-reading the page will
  /// not change the answer. See [NotionWriteAsk.bodyContradiction].
  bodyContradiction,

  /// The row on the device is no longer the copy this agreement was made about.
  copyMoved,

  /// The device row changed **after** this agreement was quoted, so the numbers on screen are
  /// no longer the numbers the sender would send.
  ///
  /// Checked at the moment the author presses confirm, against the revision the agreement was
  /// built from - see [NotionWriteAsk.stillAgreesAboutThisPage], which exists for exactly this
  /// question. The refusal is not a formality: the sheet says "3 columns, 2 blocks", the author
  /// approves *that*, and a paragraph they never showed Notion is a change to their workspace
  /// made on the strength of a sentence they did read. Nothing was sent, so the cure is a fresh
  /// quote, and the screen offers it rather than making the author go find the button.
  articleChanged,

  /// A row this app made in Notion is waiting to be adopted, and pressing send now would
  /// make a second one beside it.
  ///
  /// The create landed and the device could not file its provenance row (a locked store, a
  /// process killed between the two writes). [NotionWriteBackFlow] keeps a note of such rows
  /// precisely so this answer is possible instead of a silent duplicate: the app knows a row
  /// it made, it just cannot yet say which one is this article's.
  rowAwaitsAdoption,

  /// This device could not answer what its own storage holds, so the agreement could not
  /// be checked against it.
  ///
  /// Deliberately **not** [remoteUnreadable], whose sentence blames the page or the table: a
  /// SQLite read that threw is this app's own failure, and telling the author that Notion
  /// could not be reached sends them to fix the wrong thing. Nothing was sent, and nothing to
  /// re-quote will help until the device can read itself - so the screen says so and stops.
  deviceUnreadable,

  /// The ledger refused for a reason this enum has no words for yet. The failure
  /// rides along, so the screen can still say what the sender said.
  ledgerRefused,

  // The four answers an entry point finds before it can even build an agreement, and
  // the two it finds in its own settings. They live here rather than in a second
  // enum because "nothing was sent, because" is one question - and a screen that
  // switched on two vocabularies for it would be two lists of sentences to keep in
  // step, which is the thing ADR 0016 was written against.
  //
  // Kept apart from [tableUnknown] because they are different reader actions:
  // [notConfigured] means the workspace was never pointed at a table (the source page
  // is the cure), [tableUnknown] means a table is set and this write has no business
  // in it.
  notConfigured,

  /// The app is not reading a Notion workspace right now, so there is no client, no
  /// credential and no sender to ask.
  sourceNotActive,

  /// This device row has no copy record: the app wrote it, so no page it belongs to
  /// is known (ADR 0014).
  localNotCopy,

  /// The article came from a source that is not a Notion workspace - a no-wave slug,
  /// or a copy of something else. Its id is not a page id, whatever shape it has.
  originNotNotion,

  /// This copy came from a different workspace than the one the app is reading, so the
  /// column names in hand are the wrong table's (ADR 0013).
  otherWorkspace,

  /// The table or the page could not be read before writing. Nothing was sent; the
  /// reason is Notion's own, carried in the failure.
  remoteUnreadable,
}

/// One moment of a write the author is watching.
sealed class NotionWriteBackResult {
  const NotionWriteBackResult();
}

/// A request landed.
///
/// The screen counts these against the number it showed. A progress line that moved
/// without the workspace being told anything would be the app inventing time it did
/// not spend.
final class NotionWriteBackProgress extends NotionWriteBackResult {
  const NotionWriteBackProgress(this.receipt);
  final NotionWriteReceipt receipt;
}

/// What became of the device's own note about a row this app made in Notion.
///
/// A create is two writes in two stores with nothing between them: Notion's table and this
/// device's provenance record. Reporting them as one boolean - "it worked" - is the bug this
/// enum exists to prevent, because the failure mode is asymmetric. If the workspace took the
/// row and the device did not keep its note, the *next* publish finds no record, chooses
/// create again, and the author's table holds two copies of one article. The remote half
/// succeeding while the local half fails is therefore not a success, and not a failure either:
/// it is a state with a name, an on-screen sentence, and a recovery path that does not POST.
enum NotionProvenanceFate {
  /// Nobody had a record to write: this was an update, or a write that never made a row.
  notApplicable,

  /// The note is on the device. Repeated sightings of the same row answer this way too - the
  /// record already names that row, and rewriting it would stamp a fresh `copiedAt` onto a
  /// copy relation that did not change.
  recorded,

  /// The row was made and the note could not be. See [NotionWriteBackFlow.rememberCreatedRow]:
  /// the id was left in the pending queue, so the app can adopt it on the next look instead of
  /// creating beside it.
  lost,

  /// The row was made, its id is on file, and the device already carries a note pointing at
  /// **another** row. Adopting silently would overwrite a copy relation the author may still
  /// need, so this says "look at these two rows" and stops.
  conflicting,
}

/// Everything the agreement asked for is in the table.
///
/// [provenance] is the other half of "done" for a create: the workspace has the row whatever
/// this says, and what it says is whether this device can find that row again.
final class NotionWriteBackDone extends NotionWriteBackResult {
  const NotionWriteBackDone(
    this.receipt, {
    this.provenance = NotionProvenanceFate.notApplicable,
  });
  final NotionWriteReceipt receipt;
  final NotionProvenanceFate provenance;
}

/// A request was refused; what already landed stays landed.
///
/// Notion's append has no idempotency key and no transaction, so half a write is a
/// real state of the author's page (ADR 0015). The receipt says how far it got.
final class NotionWriteBackStopped extends NotionWriteBackResult {
  const NotionWriteBackStopped({
    required this.receipt,
    required this.cause,
    required this.failure,
    this.provenance = NotionProvenanceFate.notApplicable,
  });

  final NotionWriteReceipt receipt;

  /// Which kind of stop this is, in the reader's vocabulary. Carried rather than
  /// read off [receipt] because a refusal that arrived locally has no cause of
  /// Notion's, and the two need different sentences.
  final NotionWriteCause cause;
  final Failure failure;

  /// Carried here as well as on [NotionWriteBackDone], because a create that stops on its
  /// body has still created a row: the record - and its failure - belongs to the first
  /// request, not to the last one.
  final NotionProvenanceFate provenance;
}

/// The write never started, and the reason is one of the app's own.
///
/// A writer that answered "done" to any of these would be reporting a change it
/// never made. Nothing was sent: the workspace is as it was.
final class NotionWriteBackRefused extends NotionWriteBackResult {
  const NotionWriteBackRefused(this.refusal, {this.failure});

  final NotionWriteBackRefusal refusal;

  /// The failure to show, when the refusal has one worth localizing.
  final Failure? failure;
}
