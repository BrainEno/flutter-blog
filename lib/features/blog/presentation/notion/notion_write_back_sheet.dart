/// The confirmation screen for writing one article back into its Notion row.
///
/// What the reader sees before pressing anything is the account
/// (`notion_write_account.dart`) turned into sentences by `write_account_words.dart`:
/// the kind of write this is, what it costs, what it carries, and what it leaves out
/// or changes. Nothing here recomputes any of that - the screen holds no numbers of
/// its own, which is the only way the cost shown and the cost sent stay one list.
///
/// What happens after pressing is a different set of sentences (`write_back_words.dart`)
/// about the receipt, and they are the reason this widget exists at all: a write that
/// stopped on the fourth request of nine has changed the workspace, and a screen that
/// shows a spinner and then the word "failed" leaves the reader with no way to find out
/// which paragraphs are already there.
///
/// Deliberately not here:
/// - **Finding the row.** That is `notion_write_back_flow.dart`, and it is the reason
///   this sheet takes one [NotionWriteAsk] instead of five parts: a page id, a table id
///   and a copy record have to be settled *before* an author is asked to approve a
///   number, and a screen that could reach the container to look one up is a screen that
///   could approve one thing and write another.
/// - **Deciding whether to ask.** That is [NotionWriteAccount.asksToConfirm]'s rule, and
///   the repository refuses a `readerConfirmed: false` write when it is true, so a
///   screen that got lazy could not skip the question.
/// - **Retrying on its own.** A stop is shown with the two next steps that are actually
///   honest - read the row, or send the remaining batches - and which one is offered
///   first depends on whether Notion is *known* to have rejected that request
///   ([NotionWriteCauseSafety.requestWasDefinitelyRejected]).
library;

import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/presentation/notion/write_account_words.dart';
import 'package:belog/features/blog/presentation/notion/write_back_words.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// The four things this screen can be doing.
enum NotionWriteBackStage {
  /// Reading the account over, before anything is sent.
  reviewing,

  /// Requests are going out.
  sending,

  /// Some requests went out and one did not.
  stopped,

  /// Nothing went out: the sender refused this agreement before opening a request.
  refused,

  /// Everything the account promised went out.
  done,
}

/// A sheet that shows one write account and, on confirmation, sends it.
class NotionWriteBackSheet extends StatefulWidget {
  const NotionWriteBackSheet({
    super.key,
    required this.writer,
    required this.ask,
    this.onRebrowse,
    this.onEditLocally,
    this.onFinished,
    this.onRequote,
  });

  /// The write-back this sheet runs.
  final NotionArticleWriter writer;

  /// The agreement being approved: the account it quotes, the row it addresses, and
  /// what the device knew when it was built.
  ///
  /// One object rather than the five it is made of, because the sheet must not be able
  /// to show a price and send a different one. The ask is what the entry point built
  /// from the live table and the located page, and the only thing this screen is
  /// allowed to change about it is the author's answer ([NotionWriteAsk.confirmed]).
  final NotionWriteAsk ask;

  /// Reads the row again. Offered as the first step after a stop whose batch may have
  /// landed anyway; null when the host cannot re-read (a preview, a test).
  final VoidCallback? onRebrowse;

  /// Takes the author to the device's own copy of this article.
  ///
  /// Offered while the agreement is still unapproved, because that is the only moment a
  /// price can still be changed: an author who reads "3 columns, and your tags are not
  /// among them" and wants to fix it fixes the article, not the table. Null when this
  /// page is not a copy on this device - a workspace page has no local row to open.
  final VoidCallback? onEditLocally;

  /// Called once with the terminal answer, so a host can close the sheet and refresh.
  final ValueChanged<NotionWriteBackResult>? onFinished;

  /// Builds a **fresh agreement** for the same article, or null when there is none to build.
  ///
  /// Offered only where the old quote has been proven stale: the sender refused to send
  /// because the device's row moved since the numbers were shown. A screen that only reports
  /// the staleness leaves the author with a sheet full of prices it just disowned and no way
  /// out but closing and finding the button again - and the risk then is that they press
  /// *this* sheet's confirm a second time. Rebuilding here is what makes requirement "the old
  /// quote is void" an action rather than a sentence: the ask on screen is replaced by one
  /// whose columns, request list and counts came from the current revision.
  final Future<NotionWriteAsk?> Function(NotionWriteAsk stale)? onRequote;

  @override
  State<NotionWriteBackSheet> createState() => _NotionWriteBackSheetState();
}

class _NotionWriteBackSheetState extends State<NotionWriteBackSheet> {
  /// A different agreement arriving in this same slot voids everything this screen learned
  /// about the attempt it was showing.
  ///
  /// Without this, an author who re-quoted once and then closed and re-opened the sheet (or a
  /// test that pumps a second agreement into the same State) would inherit a receipt, an
  /// "I checked the table", and a re-quote marker from a write that is no longer the one on
  /// screen - the same class of mistake as quoting one document and sending another.
  @override
  void didUpdateWidget(NotionWriteBackSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.ask, widget.ask)) return;
    _requotedAsk = null;
    _stage = NotionWriteBackStage.reviewing;
    _receipt = null;
    _failure = null;
    _refusal = null;
    _provenanceFate = NotionProvenanceFate.notApplicable;
    _createAbsentConfirmed = false;
  }

  /// The agreement this screen is showing, which is the widget's until the sender proves it
  /// stale and the author asks for a new one.
  ///
  /// **Read through one getter, never a frozen copy.** A re-quoted sheet *is* a different
  /// agreement - the numbers, the request list and the verb all come from the current device
  /// row - so the replacement has to live somewhere, and every read has to go through it,
  /// because a screen that reads `widget.ask` in one place and a local copy in another is the
  /// two-source bug wearing a new hat. It is an *override* rather than a snapshot for the other
  /// half of the same reason: this sheet is routinely shown a new agreement in the same widget
  /// slot (a re-open, and in this file's own tests several pumps into one State), and state
  /// that kept the first `ask` would then quote a document the author is no longer looking at.
  NotionWriteAsk? _requotedAsk;

  NotionWriteAsk get _ask => _requotedAsk ?? widget.ask;

  NotionWriteBackStage _stage = NotionWriteBackStage.reviewing;
  NotionWriteReceipt? _receipt;

  /// What became of the device's note about a row this write made, read off the terminal
  /// event. Held separately from the receipt because the receipt is the workspace's report and
  /// this is the device's own - two stores, two answers, one screen.
  NotionProvenanceFate _provenanceFate = NotionProvenanceFate.notApplicable;
  Failure? _failure;
  NotionWriteBackRefusal? _refusal;

  bool get _sending => _stage == NotionWriteBackStage.sending;

  /// What this write may be claimed to have done to the table - the create's only real
  /// question, and the source of every button this screen may offer after a stop.
  ///
  /// Three answers are possible and a boolean is not one of them. A row made and named
  /// ([NotionCreateOutcome.confirmedSuccess]) means the article is in the table; a rejection
  /// ([confirmedFailure]) means pressing again costs one request; and
  /// ([NotionCreateOutcome.outcomeUnknown]) means the row may be in the table with an id this
  /// app never learned - the one state where a retry button is how an author's table gains a
  /// second copy of one article. The old code asked "did we get an id", which is exactly the
  /// question a timeout refuses to answer, and so offered a resume for a write it could not
  /// know anything about.
  NotionCreateOutcome get _createOutcome =>
      _receipt?.createOutcomeFor(creating: _ask.isCreate) ??
      (_ask.isCreate
          // No receipt: nothing was asked, so nothing was made. A first send is allowed.
          ? NotionCreateOutcome.confirmedFailure
          : NotionCreateOutcome.notApplicable);

  /// Whether a row this write made now exists and is named.
  bool get _createdRow =>
      _createOutcome == NotionCreateOutcome.confirmedSuccess;

  /// Whether this write may have left a nameless row in the author's table.
  bool get _createUncertain =>
      _createOutcome == NotionCreateOutcome.outcomeUnknown;

  /// Set when the author has looked at the table and says the row is not there.
  ///
  /// This is the manual recovery path, and it is deliberately an assertion by a person rather
  /// than a state this app infers: the app cannot tell whether Notion created the row, so the
  /// only thing that may unlock a second POST is somebody who has actually looked. It is held in
  /// the screen rather than in the ask, because it is about this attempt, not about the
  /// agreement - and it resets with the sheet, so the author cannot carry one glance forward
  /// into a different failure.
  bool _createAbsentConfirmed = false;

  /// Whether the agreement on screen is one this screen re-priced after the sender refused a
  /// stale quote - which the screen says out loud rather than showing new numbers silently.
  bool get _requoted => _requotedAsk != null;

  /// Rebuilds the agreement from the device's current row and shows it.
  ///
  /// Everything the old quote was is dropped with it: the receipt, the refusal, the created-row
  /// line and the author's earlier "I checked the table" all describe an attempt this screen no
  /// longer stands behind. Keeping any of them next to new numbers is how a screen ends up
  /// quoting two writes at once.
  Future<void> _requote() async {
    final rebuild = widget.onRequote;
    if (rebuild == null || _inFlight) return;
    final fresh = await rebuild(_ask);
    if (!mounted || fresh == null) return;
    setState(() {
      _requotedAsk = fresh;
      _stage = NotionWriteBackStage.reviewing;
      _receipt = null;
      _failure = null;
      _refusal = null;
      _provenanceFate = NotionProvenanceFate.notApplicable;
      _createAbsentConfirmed = false;
      // `_requoted` is read off `_requotedAsk`, so setting that above is the whole statement.
    });
  }

  // Set synchronously before the first await: disabling the button only takes
  // effect after a rebuild, so this also closes the double-tap window.
  bool _inFlight = false;

  /// Sends the agreement, and keeps counting while it goes.
  ///
  /// The resume starts where the receipt says the write got to, so a stop that
  /// answered "rejected" cannot send the batch that was already refused twice - and a
  /// stop that answered nothing at all cannot re-count columns that landed. [sent] is
  /// stamped onto a *new* ask rather than mutated on the old one: the numbers on
  /// screen are the ones the author approved, and the sender runs the same list.
  Future<void> _send() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final alreadySent = _receipt?.requestsSent ?? 0;
      // Belt on top of the button: a create whose result is unknown is not sent again on this
      // screen's own initiative. The uncertain branch below is the only way past it, and it
      // requires an author who has said they checked the table. It runs **before** the stage is
      // changed, because a guard that fires after the screen says "sending" leaves a spinner
      // with no request behind it - the author waits on a write nobody is making.
      if (_ask.isCreate && _createUncertain && !_createAbsentConfirmed) return;
      setState(() {
        _stage = NotionWriteBackStage.sending;
        _failure = null;
        _refusal = null;
      });
      NotionWriteBackResult? terminal;
      // `await for` and not `forEach`: the events are the sender's, in the order the
      // workspace confirmed them. A screen that timed its own progress would be drawing
      // a number no request produced.
      // The verb is the agreement's, not a screen's setting: an ask built as a create is
      // sent to a table, and one built as an update is sent to a row. Sending either
      // through the other is the failure this branch exists to make impossible - a create
      // through the update path PATCHes a row nobody chose, and an update through the create
      // path puts a second copy of the article in the table.
      final agreed = _ask.confirmed(sent: alreadySent);
      await for (final result
          in _ask.isCreate
              ? widget.writer.create(agreed)
              : widget.writer.write(agreed)) {
        terminal = result;
        if (!mounted) continue;
        // An unmounted sheet still drains the stream, which is the whole point: the
        // sender keeps running whether or not anyone is watching, and the next thing the
        // author reads has to be the receipt, not a guess at it.
        setState(() {
          switch (result) {
            case NotionWriteBackProgress():
              _receipt = result.receipt;
            case NotionWriteBackDone():
              _receipt = result.receipt;
              _provenanceFate = result.provenance;
              _stage = NotionWriteBackStage.done;
            case NotionWriteBackStopped():
              _receipt = result.receipt;
              _provenanceFate = result.provenance;
              _failure = result.failure;
              _stage = NotionWriteBackStage.stopped;
            case NotionWriteBackRefused():
              // No receipt: nothing was sent, and a screen that kept the previous
              // attempt's count here would be reporting requests this write did not make.
              _failure = result.failure;
              _refusal = result.refusal;
              _stage = NotionWriteBackStage.refused;
          }
        });
      }
      if (!mounted) return;
      if (terminal != null) widget.onFinished?.call(terminal);
    } finally {
      _inFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final account = _ask.account;
    return PopScope(
      // Closing mid-write is allowed - the requests are already on the wire and the
      // reader may want the app for something else - but it pops with the receipt
      // visible, so what got through is on screen while it happens.
      canPop: true,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.9,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(NoWaveSpacing.medium),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        // Intent-worded, because this heading is the line the author is
                        // guaranteed to read: a create is not a write-back, and calling it
                        // one at the top of the sheet while the button below says the same
                        // thing is how consent gets taken with the wrong sentence.
                        notionWriteTitle(l10n, account),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: NoWaveSizes.divider),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    NoWaveSpacing.medium,
                    NoWaveSpacing.medium,
                    NoWaveSpacing.medium,
                    MediaQuery.viewInsetsOf(context).bottom +
                        NoWaveSpacing.medium,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _headline(l10n),
                      const SizedBox(height: NoWaveSpacing.small),
                      ..._accountLines(l10n, account),
                      ..._stageLines(l10n, account),
                      const SizedBox(height: NoWaveSpacing.large),
                      ..._actions(l10n, account),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The decision the reader is making, or what happened to it.
  Widget _headline(AppLocalizations l10n) {
    final receipt = _receipt;
    final text = switch (_stage) {
      NotionWriteBackStage.done => notionWriteDoneSentence(l10n, receipt!),
      NotionWriteBackStage.stopped
          when receipt != null && receipt.cause != null =>
        notionWriteCauseSentence(l10n, receipt.cause!),
      NotionWriteBackStage.stopped => _failure?.message ?? '',
      NotionWriteBackStage.refused when _refusal != null =>
        notionWriteBackRefusalSentence(l10n, _refusal!, failure: _failure),
      NotionWriteBackStage.refused => l10n.notionWriteBlockLedger,
      _ => notionWriteHeadline(l10n, _ask.account),
    };
    return Semantics(
      liveRegion: _sending,
      child: Text(
        text,
        key: const ValueKey('notion-write-headline'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }

  /// The quote: cost, then what carries, then what is left out.
  List<Widget> _accountLines(
    AppLocalizations l10n,
    NotionWriteAccount account,
  ) {
    final carried = notionWriteCarriedLines(l10n, account);
    final missing = notionWriteMissingLines(l10n, account);
    return [
      Text(
        notionWriteCost(l10n, account),
        key: const ValueKey('notion-write-cost'),
      ),
      const SizedBox(height: NoWaveSpacing.medium),
      // The lines themselves carry no keys, on purpose. Two siblings in this list would
      // then share one ValueKey, and a list with duplicate keys is what
      // `Element.updateChildren` refuses - which is not a problem until the screen
      // rebuilds, i.e. exactly when a write finishes and the quote is redrawn. A test
      // that wants a line asks for its text; the headings, which are one each, are keyed.
      if (carried.isNotEmpty) ...[
        Text(
          l10n.notionWriteCarriedHeading,
          key: const ValueKey('notion-write-carried-heading'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final line in carried) Text(line),
      ],
      ..._caveatLines(l10n),
      if (missing.isNotEmpty) ...[
        const SizedBox(height: NoWaveSpacing.small),
        Text(
          l10n.notionWriteMissingHeading,
          key: const ValueKey('notion-write-missing-heading'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final line in missing) Text(line),
      ],
    ];
  }

  /// What the app did not check, and what it checked and did not like.
  ///
  /// These belong beside the price rather than under it: an author deciding whether to
  /// send needs to read the caveats *before* the number is agreed to, and the honest
  /// ones here are the two the app cannot promise away - the body this write leaves
  /// alone, and the page that has been edited by someone else since the copy was taken.
  List<Widget> _caveatLines(AppLocalizations l10n) {
    final ask = _ask;
    final lines = notionWriteBackCaveatLines(
      l10n,
      checkedRemote: ask.remoteEditedAt != null,
      remoteMoved: ask.remoteMovedSinceCopy,
      bodyOmission: ask.bodyOmission,
      existingBodyBlocks: ask.existingBodyBlocks,
      dateSkipped: ask.dateColumnSkipped,
      creating: ask.isCreate,
    );
    if (_requoted) {
      // Shown once, above the new numbers: a quote that changed under the author is the moment
      // they most need to know the screen is not the one they dismissed a second ago.
      lines.insert(0, l10n.notionWriteStaleQuoteLine);
    }
    if (lines.isEmpty) return const [];
    return [
      const SizedBox(height: NoWaveSpacing.small),
      // No keys on these either, for the reason the account lines give: the sheet
      // rebuilds on every progress event, and a duplicated sibling key is what makes
      // the whole screen fail to update.
      for (final line in lines) Text(line),
    ];
  }

  /// Where a running or finished write stands.
  List<Widget> _stageLines(AppLocalizations l10n, NotionWriteAccount account) {
    final receipt = _receipt;
    if (receipt == null || _stage == NotionWriteBackStage.reviewing) {
      return const [];
    }
    final lines = <String>[
      if (_stage == NotionWriteBackStage.sending)
        notionWriteSendingSentence(l10n, account, receipt),
      // "停在第几个请求" is a sentence about an attempt. A refusal has no attempt -
      // the sender answered before opening a connection - and a line pointing at
      // request 1 of 2 on a write that never started is the screen inventing a
      // request to blame. The refusal's own sentence is already the headline.
      if (_stage == NotionWriteBackStage.stopped && receipt.cause != null)
        notionWriteStoppedSentence(l10n, account, receipt),
    ];
    // A create that got its row is different news from one that did not, and the two leave
    // opposite next steps: once the row exists, pressing again duplicates it. Said at every
    // stage after the row exists - sending, stopped, finished - because what the author has
    // to know is true in all three.
    //
    // Its own widget with its own key, rather than another entry in `lines`: the progress
    // lines above share `notion-write-progress`, and two siblings under one key is exactly
    // what makes this screen stop rebuilding (the reason the account lines have no keys).
    final born = receipt.createdPageId;
    final createdRow = _createdRow && born != null
        ? Text(
            notionWriteCreatedRowLine(l10n, born),
            key: const ValueKey('notion-write-created-row'),
          )
        : null;
    // The state the old screen could not express at all: the create was asked, and no answer
    // this app can read came back. It is not the line above (there is no id to show) and it is
    // not an ordinary failure (the row may be sitting in the table right now), so it gets its
    // own key and its own sentence - and the sentence's whole job is to move the author from
    // this screen to that table.
    final uncertain = _createUncertain
        ? [
            Text(
              l10n.notionWriteCreateUncertainLine,
              key: const ValueKey('notion-write-create-uncertain'),
            ),
            Text(l10n.notionWriteCreateCheckTableHint),
          ]
        : const <Widget>[];
    // Whether the *device* kept up with the workspace. `done` on the remote half with a lost
    // local half is the one success this app must not present as a success, because the next
    // publish is the author's to repeat and this app is the one that forgot.
    final provenance = switch (_provenanceFate) {
      NotionProvenanceFate.lost => [
        Text(
          l10n.notionWriteProvenanceLostLine,
          key: const ValueKey('notion-write-provenance-lost'),
        ),
      ],
      NotionProvenanceFate.conflicting => [
        Text(
          l10n.notionWriteProvenanceConflictLine,
          key: const ValueKey('notion-write-provenance-lost'),
        ),
      ],
      _ => const <Widget>[],
    };
    return [
      const SizedBox(height: NoWaveSpacing.medium),
      for (final line in lines)
        if (line.isNotEmpty)
          Text(line, key: const ValueKey('notion-write-progress')),
      if (createdRow != null) ...[
        const SizedBox(height: NoWaveSpacing.small),
        createdRow,
      ],
      if (uncertain.isNotEmpty) const SizedBox(height: NoWaveSpacing.small),
      ...uncertain,
      if (provenance.isNotEmpty) const SizedBox(height: NoWaveSpacing.small),
      ...provenance,
    ];
  }

  List<Widget> _actions(AppLocalizations l10n, NotionWriteAccount account) {
    final receipt = _receipt;
    final cancel = NoWaveButton(
      key: const ValueKey('notion-write-cancel'),
      label: l10n.notionWriteCancelAction,
      variant: NoWaveButtonVariant.quiet,
      onPressed: _sending ? null : () => Navigator.of(context).pop(),
    );

    if (_stage == NotionWriteBackStage.done) {
      return [
        NoWaveButton(
          key: const ValueKey('notion-write-close'),
          label: l10n.notionWriteCloseAction,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ];
    }

    if (_stage == NotionWriteBackStage.refused) {
      // A staleness refusal is the one refusal the author can fix without leaving: the draft is
      // fine, it simply moved after this screen priced it, and the cure is a newer price. Every
      // other refusal here is about the table, the map or the workspace, and pressing the same
      // button would answer the same way - so the button appears only for the two answers where
      // re-reading really does change the question.
      final stale =
          _refusal == NotionWriteBackRefusal.articleChanged ||
          _refusal == NotionWriteBackRefusal.copyMoved;
      if (stale && widget.onRequote != null) {
        return [
          NoWaveButton(
            key: const ValueKey('notion-write-requote'),
            label: l10n.notionWriteRequoteAction,
            variant: NoWaveButtonVariant.primary,
            onPressed: _requote,
          ),
          const SizedBox(height: NoWaveSpacing.small),
          cancel,
        ];
      }
      // Nothing was sent, and nothing about the article changed by that answer: a
      // button that sends again produces the same refusal, and a button that
      // re-reads the row reads a row this app never touched. The way out is the way
      // out of any refusal - go back, and change the article, the column map, or the
      // table the app is reading.
      return [cancel];
    }

    if (_stage == NotionWriteBackStage.stopped && receipt != null) {
      final cause = receipt.cause;
      // No cause means the sender refused to start, not that Notion answered. The
      // reader can press that refusal again and again and get the same answer,
      // because nothing about it changed by failing - it is fixed by editing the
      // article, the column map, or by going back out.
      final refused = cause == null;
      final certain = cause != null && cause.requestWasDefinitelyRejected;
      final remaining = account.remainingAfter(receipt.requestsSent);
      // A create that already made its row cannot be resumed *as a create*: the same
      // request list sent again would put a second copy of the article in the table, and
      // Notion has no idempotency key to notice that. What the author does next is re-open
      // the article - by then the device row remembers the page, so the write is an update
      // with the body chunks that are still missing.

      // Nothing left to send means the stop was the last request's refusal, and a
      // button that resumes zero requests is a button that does nothing.
      // Three things may suppress the resume, and the third is the reason this is not simply
      // "did we get an id": a create whose answer never arrived may have made its row, so
      // resuming it is a second POST wearing a progress bar. An update keeps its resume (its
      // requests are addressed to a row that exists), and a create that was plainly rejected
      // keeps its too (nothing was made).
      final resume =
          refused ||
              remaining.isEmpty ||
              _createdRow ||
              (_ask.isCreate && _createUncertain && !_createAbsentConfirmed)
          ? null
          : NoWaveButton(
              key: const ValueKey('notion-write-resume'),
              label: notionWriteResumeLabel(l10n, account, receipt),
              variant: certain
                  ? NoWaveButtonVariant.primary
                  : NoWaveButtonVariant.secondary,
              onPressed: _send,
            );
      final rebrowse = refused || widget.onRebrowse == null
          ? null
          : NoWaveButton(
              key: const ValueKey('notion-write-rebrowse'),
              label: l10n.notionWriteRereadAction,
              // When it is not known whether the batch landed, reading the row is the
              // first choice and sending it again is the second one.
              variant: certain
                  ? NoWaveButtonVariant.quiet
                  : NoWaveButtonVariant.primary,
              onPressed: widget.onRebrowse,
            );
      // The only way a create with an unknown result may be asked a second time: a person who
      // looked at the table and says the row is not there. Deliberately not a retry button -
      // different words, different key, and it clears itself with the sheet - because the app
      // does not know this write failed, and pretending otherwise is what duplicates articles.
      final checkedAbsent =
          _ask.isCreate && _createUncertain && !_createAbsentConfirmed
          ? NoWaveButton(
              key: const ValueKey('notion-write-create-absent'),
              label: l10n.notionWriteCreateAbsenceAction,
              onPressed: _sending
                  ? null
                  : () {
                      setState(() => _createAbsentConfirmed = true);
                    },
            )
          : null;
      return [
        // The `?` is the analyzer's own suggestion, and it is the shorter way to say
        // "a refusal has nothing to offer here": both buttons are absent rather than
        // drawn and disabled, so a reader cannot press a button that only repeats the
        // refusal or re-sends a batch that may already have landed.
        ?rebrowse,
        if (checkedAbsent != null) ...[
          const SizedBox(height: NoWaveSpacing.small),
          checkedAbsent,
        ],
        if (resume != null) ...[
          const SizedBox(height: NoWaveSpacing.small),
          resume,
        ],
        const SizedBox(height: NoWaveSpacing.small),
        cancel,
      ];
    }

    final editLocally = widget.onEditLocally == null
        ? null
        : NoWaveButton(
            key: const ValueKey('notion-write-edit'),
            label: l10n.notionWriteEditAction,
            variant: NoWaveButtonVariant.quiet,
            onPressed: _sending ? null : widget.onEditLocally,
          );
    return [
      if (editLocally != null) ...[
        editLocally,
        const SizedBox(height: NoWaveSpacing.small),
      ],
      NoWaveButton(
        key: const ValueKey('notion-write-confirm'),
        label: notionWriteConfirmLabel(l10n, account),
        isLoading: _sending,
        // The account's own answer, not a screen's opinion about it.
        onPressed: account.canWrite && !_sending ? _send : null,
      ),
      const SizedBox(height: NoWaveSpacing.small),
      cancel,
    ];
  }
}
