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
/// - **An entry point.** The Notion source's capability still says `publish: false`, so
///   nothing in the app opens this sheet yet, and it should stay that way until the
///   write has been run against a real workspace once by hand (ADR 0003: a button that
///   always fails is worse than no button). Building the screen first is safe precisely
///   because the screen cannot be reached.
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
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';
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

  /// Everything the account promised went out.
  done,
}

/// A sheet that shows one write account and, on confirmation, sends it.
class NotionWriteBackSheet extends StatefulWidget {
  const NotionWriteBackSheet({
    super.key,
    required this.repository,
    required this.pageId,
    required this.content,
    required this.plan,
    required this.account,
    this.blocks = const [],
    this.webBaseUrl,
    this.onRebrowse,
    this.onFinished,
  });

  /// The write-back this sheet runs.
  final NotionWriteRepository repository;

  /// The row to write into.
  final String pageId;

  /// The article, and the plan and account built from it.
  final NotionWriteContent content;
  final NotionWritePlan plan;
  final NotionWriteAccount account;

  /// The body blocks, in reading order - the same list the account chunked.
  final List<ArticleBlock> blocks;

  /// What a relative image address is relative to, as the blocks builder wants it.
  final String? webBaseUrl;

  /// Reads the row again. Offered as the first step after a stop whose batch may have
  /// landed anyway; null when the host cannot re-read (a preview, a test).
  final VoidCallback? onRebrowse;

  /// Called once with the outcome, so a host can close the sheet and refresh.
  final ValueChanged<NotionWriteOutcome>? onFinished;

  @override
  State<NotionWriteBackSheet> createState() => _NotionWriteBackSheetState();
}

class _NotionWriteBackSheetState extends State<NotionWriteBackSheet> {
  NotionWriteBackStage _stage = NotionWriteBackStage.reviewing;
  NotionWriteReceipt? _receipt;
  Failure? _failure;

  bool get _sending => _stage == NotionWriteBackStage.sending;

  /// True from the first synchronous step of a send until its outcome arrives.
  ///
  /// The buttons are disabled through `_sending`, but that only takes effect at
  /// the next rebuild. A second press that lands before the rebuild would start a
  /// second write from the same receipt, and that is how a body gets appended
  /// twice. The resume button has no `_sending` check of its own, so this guard
  /// is the one that covers it.
  bool _inFlight = false;

  Future<void> _send() async {
    if (_inFlight) return;
    // Resuming starts where the receipt says the write got to, so a stop that
    // answered "rejected" cannot send the batch that was already refused twice -
    // and a stop that answered nothing at all cannot re-count columns that landed.
    final alreadySent = _receipt?.requestsSent ?? 0;
    setState(() {
      _stage = NotionWriteBackStage.sending;
      _failure = null;
    });
    final outcome = await _write(alreadySent);
    if (!mounted) return;
    setState(() {
      _receipt = outcome.receipt;
      _stage = switch (outcome) {
        NotionWriteCompleted() => NotionWriteBackStage.done,
        NotionWriteStopped() => NotionWriteBackStage.stopped,
        NotionWriteRefused() => NotionWriteBackStage.stopped,
      };
      _failure = switch (outcome) {
        NotionWriteStopped(:final failure) => failure,
        NotionWriteRefused(:final failure) => failure,
        NotionWriteCompleted() => null,
      };
    });
    widget.onFinished?.call(outcome);
  }

  /// The one place the repository is called from the sheet, so the in-flight flag
  /// is set before the first await and cleared when the outcome is back - a stop
  /// must stay resumable, so the flag cannot outlive the call.
  Future<NotionWriteOutcome> _write(int alreadySent) async {
    _inFlight = true;
    try {
      return await widget.repository.writeArticle(
        pageId: widget.pageId,
        content: widget.content,
        plan: widget.plan,
        account: widget.account,
        // The reader is pressing the button that this line is under.
        readerConfirmed: true,
        blocks: widget.blocks,
        webBaseUrl: widget.webBaseUrl,
        alreadySent: alreadySent,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _receipt = progress);
        },
      );
    } finally {
      _inFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final account = widget.account;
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
                        l10n.notionWriteBackTitle,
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
      _ => notionWriteHeadline(l10n, widget.account),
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
    return [
      const SizedBox(height: NoWaveSpacing.medium),
      for (final line in lines)
        if (line.isNotEmpty)
          Text(line, key: const ValueKey('notion-write-progress')),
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

    if (_stage == NotionWriteBackStage.stopped && receipt != null) {
      final cause = receipt.cause;
      // No cause means the sender refused to start, not that Notion answered. The
      // reader can press that refusal again and again and get the same answer,
      // because nothing about it changed by failing - it is fixed by editing the
      // article, the column map, or by going back out.
      final refused = cause == null;
      final certain = cause != null && cause.requestWasDefinitelyRejected;
      final remaining = account.remainingAfter(receipt.requestsSent);
      // Nothing left to send means the stop was the last request's refusal, and a
      // button that resumes zero requests is a button that does nothing.
      final resume = refused || remaining.isEmpty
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
      return [
        // The `?` is the analyzer's own suggestion, and it is the shorter way to say
        // "a refusal has nothing to offer here": both buttons are absent rather than
        // drawn and disabled, so a reader cannot press a button that only repeats the
        // refusal or re-sends a batch that may already have landed.
        ?rebrowse,
        if (resume != null) ...[
          const SizedBox(height: NoWaveSpacing.small),
          resume,
        ],
        const SizedBox(height: NoWaveSpacing.small),
        cancel,
      ];
    }

    return [
      NoWaveButton(
        key: const ValueKey('notion-write-confirm'),
        label: l10n.notionWriteConfirmAction,
        isLoading: _sending,
        // The account's own answer, not a screen's opinion about it.
        onPressed: account.canWrite && !_sending ? _send : null,
      ),
      const SizedBox(height: NoWaveSpacing.small),
      cancel,
    ];
  }
}
