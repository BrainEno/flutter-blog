import 'dart:async';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/presentation/notion/notion_write_back_sheet.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The write-back confirmation, checked as a promise and as a receipt.
///
/// A confirmation screen is the place where a wrong number becomes a wrong
/// consent, so what is pinned here is the coupling rather than the layout:
///
/// * the lines shown are the account's, and the button that is enabled is the
///   account's `canWrite` - the screen holds no numbers of its own;
/// * pressing it asks the repository with `readerConfirmed: true` and the same
///   blocks the account chunked;
/// * a stop shows where it stopped, and the *first* button offered depends on
///   whether Notion is known to have rejected that batch: after a 429 the resume is
///   the primary action, after a 500 reading the row is, because resending a batch
///   that may have landed is how a paragraph arrives twice;
/// * the Chinese catalog answers in Chinese - the copy is checked for Han
///   characters because an ARB file whose zh value is English text passes every
///   key-and-placeholder gate the repository has.
final _zh = lookupAppLocalizations(const Locale('zh'));
final _en = lookupAppLocalizations(const Locale('en'));

bool _hasHan(String text) => RegExp(r'[一-鿿]').hasMatch(text);

void main() {
  const table = <String, String>{
    'Page': 'title',
    'Date': 'date',
    'Tags': 'multi_select',
    'Excerpt': 'rich_text',
    'Slug': 'rich_text',
  };
  const options = <String, Set<String>>{
    'Tags': {'其他', '诗歌', '小说'},
  };
  const map = NotionPropertyMap(
    date: 'Date',
    tags: 'Tags',
    summary: 'Excerpt',
    slug: 'Slug',
  );

  ArticleTextBlock paragraph(String text) => ArticleTextBlock(
    id: text,
    kind: ArticleTextKind.paragraph,
    text: text,
    runs: [ArticleInlineRun(text: text)],
  );

  /// An article with one tag this table does not offer: `canWrite` stays true (the
  /// other columns have somewhere to go) and `asksToConfirm` is true (something is
  /// being left out), which is the shape a confirmation exists for.
  NotionWriteAccount accountOf({
    List<ArticleBlock> blocks = const [],
    NotionWriteContent content = const NotionWriteContent(
      title: '一首诗',
      slug: 'yi-shou',
      summary: '关于春天',
      tags: ['散文'],
    ),
  }) {
    final plan = planNotionArticleWrite(
      content: content,
      columnTypes: table,
      columnOptions: options,
      map: map,
    );
    return NotionWriteAccount.from(
      content: content,
      plan: plan,
      blocks: blocks,
      body: blocks.isEmpty ? null : notionBlockChildren(blocks: blocks),
      intent: NotionWriteIntent.update,
    );
  }

  late _FakeWriter repository;

  setUp(() => repository = _FakeWriter());

  Future<void> pump(
    WidgetTester tester, {
    required NotionWriteAccount account,
    Locale locale = const Locale('en'),
    List<ArticleBlock> blocks = const [],
    VoidCallback? onRebrowse,
    bool dateSkipped = false,
    NotionWriteBodyOmission? bodyOmission = NotionWriteBodyOmission.notAsked,
    int? existingBodyBlocks,
    ArticleProvenance? origin,
    DateTime? remoteEditedAt,
  }) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: NotionWriteBackSheet(
            writer: repository,
            ask: NotionWriteAsk(
              content: const NotionWriteContent(
                title: '一首诗',
                slug: 'yi-shou',
                summary: '关于春天',
                tags: ['散文'],
              ),
              plan: planNotionArticleWrite(
                content: const NotionWriteContent(
                  title: '一首诗',
                  slug: 'yi-shou',
                  summary: '关于春天',
                  tags: ['散文'],
                ),
                columnTypes: table,
                columnOptions: options,
                map: map,
              ),
              account: account,
              pageId: 'page-1',
              tableId: 'table-1',
              blocks: blocks,
              // A checked parent, because the writer this screen drives refuses a page
              // whose table the workspace never named. The sheet's own copy does not
              // depend on it, and a fixture that left it out would be a fixture that
              // could not survive the rule being tightened.
              remoteParentId: 'table-1',
              originRecord: origin,
              localArticleId: origin?.localArticleId,
              remoteEditedAt: remoteEditedAt,
              dateColumnSkipped: dateSkipped,
              bodyOmission: bodyOmission,
              existingBodyBlocks: existingBodyBlocks,
            ),
            onRebrowse: onRebrowse,
          ),
        ),
      ),
    );
    // A build exception inside the first frame would otherwise reach the log only as
    // a stack: tool/ci/annotate_failure.sh keeps the lines matching Expected:/Actual:/
    // overflowed/Bad state, and an exception's own sentence is none of those. Asked for
    // as an expectation, the same sentence comes back in a line the annotator keeps.
    expect(tester.takeException(), isNull);
  }

  /// The blocks an account was built from, for the sheet under test.
  ///
  /// Recomputed from the account's own numbers rather than handed around by the
  /// tests: a screen shown a different body than the quote describes is the exact
  /// mistake this file exists to catch, so the helper cannot be allowed to make it.
  List<ArticleBlock> blocksFor(NotionWriteAccount account) => [
    for (var i = 0; i < account.blocksSent; i++) paragraph('第 $i 段'),
  ];

  NoWaveButton button(WidgetTester tester, String key) =>
      tester.widget<NoWaveButton>(find.byKey(ValueKey(key)));

  group('before anything is sent', () {
    testWidgets('shows the account, and only the account', (tester) async {
      final account = accountOf(blocks: [paragraph('第一段')]);
      await pump(tester, account: account, blocks: [paragraph('第一段')]);

      expect(find.byKey(const ValueKey('notion-write-cost')), findsOneWidget);
      // The tag that has nowhere to go is on screen before the button is pressed,
      // under the heading that says so.
      expect(find.text(_en.notionWriteMissingHeading), findsOneWidget);
      // Built from the same label the screen uses, because the field's word in the
      // sentence is a translation (`notionFieldLabel`), not the literal `tags`.
      expect(
        find.text(
          _en.notionWriteWhyOptionMissing(
            _en.notionSourceFieldTags,
            'Tags',
            '散文',
          ),
        ),
        findsOneWidget,
      );
      expect(button(tester, 'notion-write-confirm').onPressed, isNotNull);
    });

    testWidgets('says the body stays, and that the date was left on purpose', (
      tester,
    ) async {
      // The slice writes properties and nothing else, and the screen has to say so:
      // a reader who approved "3 columns" and got a rewritten page would have no way
      // to see what the app did. Both lines are the app *admitting an omission*, which
      // is exactly the kind of sentence a list of what-is-written can never produce.
      final account = accountOf();
      await pump(tester, account: account, dateSkipped: true);
      expect(find.text(_en.notionWriteCaveatBodyUntouched), findsOneWidget);
      expect(find.text(_en.notionWriteCaveatDateSkipped), findsOneWidget);
    });

    testWidgets('says which kind of body omission this is', (tester) async {
      // Three omissions, three sentences, because the reader's next step differs: one
      // is the app's own choice, one is the page already holding paragraphs this build
      // cannot remove, one is a read that failed. A single line for all three would tell
      // an author their text is not going and leave them to guess whose fault it is -
      // and only the middle one carries a number they can check in Notion.
      await pump(tester, account: accountOf());
      expect(find.text(_en.notionWriteCaveatBodyUntouched), findsOneWidget);
      expect(find.text(_en.notionWriteCaveatBodyHasBlocks(2)), findsNothing);

      await pump(
        tester,
        account: accountOf(),
        bodyOmission: NotionWriteBodyOmission.pageHasBody,
        existingBodyBlocks: 2,
      );
      expect(find.text(_en.notionWriteCaveatBodyHasBlocks(2)), findsOneWidget);
      expect(find.text(_en.notionWriteCaveatBodyUntouched), findsNothing);

      await pump(
        tester,
        account: accountOf(),
        bodyOmission: NotionWriteBodyOmission.unknown,
      );
      expect(find.text(_en.notionWriteCaveatBodyUnknown), findsOneWidget);
      expect(find.text(_en.notionWriteCaveatBodyHasBlocks(2)), findsNothing);
    });

    testWidgets('names a page that moved after the copy was taken, in Chinese', (
      tester,
    ) async {
      // Two facts at once: the stamp the workspace returned is newer than the copy's,
      // and the answer is rendered from the zh catalog. `test_check_localizations.py`
      // checks keys and placeholders; only a rendered line can show that the Chinese
      // file holds Chinese words.
      final account = accountOf();
      await pump(
        tester,
        account: account,
        locale: const Locale('zh'),
        origin: _provenance(),
        remoteEditedAt: DateTime.utc(2026, 3, 2, 10),
      );
      final moved = find.text(_zh.notionWriteCaveatMoved);
      expect(moved, findsOneWidget);
      expect(_hasHan(tester.widget<Text>(moved).data!), isTrue);
      // A newer stamp is the app's own reason to ask twice, not the account's.
      expect(button(tester, 'notion-write-confirm').onPressed, isNotNull);
    });

    testWidgets('a refusal that sent nothing offers only the way out', (
      tester,
    ) async {
      // An unconfirmed parent: Notion never said which table the page lives in, so
      // the sender refused before opening a request. Pressing the same button again
      // cannot change that answer, and "re-read this row" would re-read a row this
      // write never touched - so neither is on screen. The one line the reader needs
      // is the refusal itself.
      repository.outcome = const NotionWriteBackRefused(
        NotionWriteBackRefusal.parentUnknown,
      );
      await pump(tester, account: accountOf(), onRebrowse: () {});
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.text(_en.notionWriteBlockParentUnknown), findsOneWidget);
      expect(find.byKey(const ValueKey('notion-write-confirm')), findsNothing);
      expect(find.byKey(const ValueKey('notion-write-resume')), findsNothing);
      expect(find.byKey(const ValueKey('notion-write-rebrowse')), findsNothing);
      expect(find.byKey(const ValueKey('notion-write-progress')), findsNothing);
      expect(button(tester, 'notion-write-cancel').onPressed, isNotNull);
    });

    testWidgets('has no button to press when the account cannot write', (
      tester,
    ) async {
      // A table with no title column: nothing can be addressed, so the screen must
      // not offer a write at all - it must not even be a greyed-out dare.
      final account = NotionWriteAccount.from(
        content: const NotionWriteContent(title: '一首诗'),
        plan: planNotionArticleWrite(
          content: const NotionWriteContent(title: '一首诗'),
          columnTypes: const {'Rank': 'number'},
          map: map,
        ),
        intent: NotionWriteIntent.update,
      );
      expect(account.canWrite, isFalse);
      await pump(tester, account: account);

      expect(button(tester, 'notion-write-confirm').onPressed, isNull);
      expect(find.text(_en.notionWriteStopNoTitleColumn), findsOneWidget);
      expect(repository.calls, isEmpty);
    });

    testWidgets('pressing it confirms the write the reader was shown', (
      tester,
    ) async {
      final blocks = [paragraph('第一段'), paragraph('第二段')];
      final account = accountOf(blocks: blocks);
      repository.outcome = NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: account.requestsTotal,
          columnsWritten: 3,
          blocksAppended: 2,
        ),
      );
      await pump(tester, account: account, blocks: blocks);

      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      final call = repository.calls.single;
      expect(call.confirmed, isTrue);
      expect(call.alreadySent, 0);
      expect(call.blocks, blocks);
      expect(call.account, same(account));
      // Done, and the numbers are the receipt's rather than the account's.
      expect(find.text(_en.notionWriteDoneLine(3, 2)), findsOneWidget);
      expect(button(tester, 'notion-write-close').onPressed, isNotNull);
    });
  });

  group('after a stop', () {
    Future<void> stopWith(
      WidgetTester tester, {
      required NotionWriteCause cause,
      required NotionWriteAccount account,
      required int requestsSent,
      int blocksAppended = 0,
      Locale locale = const Locale('en'),
      void Function()? rebrowsed,
    }) async {
      repository.outcome = NotionWriteBackStopped(
        cause: cause,
        receipt: NotionWriteReceipt(
          requestsSent: requestsSent,
          columnsWritten: 3,
          blocksAppended: blocksAppended,
          stoppedOn: account.requests[requestsSent],
          cause: cause,
        ),
        failure: Failure(
          'Notion 拒绝了这次写入',
          kind: FailureKind.validation,
          code: 'notion.bad_request',
        ),
      );
      await pump(
        tester,
        account: account,
        locale: locale,
        blocks: blocksFor(account),
        onRebrowse: rebrowsed,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'a refused batch can be sent again, and that is the first choice',
      (tester) async {
        final account = accountOf();
        await stopWith(
          tester,
          cause: NotionWriteCause.quotaSpent,
          account: account,
          requestsSent: 0,
        );

        expect(find.text(_en.notionWriteCauseQuotaSpent), findsOneWidget);
        expect(
          find.text(_en.notionWriteStoppedLine(1, account.requestsTotal)),
          findsOneWidget,
        );
        expect(
          button(tester, 'notion-write-resume').variant,
          NoWaveButtonVariant.primary,
        );
      },
    );

    testWidgets('an unanswered batch asks the reader to read first', (
      tester,
    ) async {
      // The other half of the same rule: nothing here knows whether the blocks
      // landed, so the primary action cannot be "send them again".
      final account = accountOf(blocks: [paragraph('第一段')]);
      // The sheet offers the re-read only when its host can do it, so this test has to
      // hand it something to call.
      var rereads = 0;
      await stopWith(
        tester,
        cause: NotionWriteCause.unavailable,
        account: account,
        requestsSent: 0,
        rebrowsed: () => rereads++,
      );

      expect(find.text(_en.notionWriteCauseUnavailable), findsOneWidget);
      expect(
        button(tester, 'notion-write-rebrowse').variant,
        NoWaveButtonVariant.primary,
      );
      expect(
        button(tester, 'notion-write-resume').variant,
        NoWaveButtonVariant.secondary,
      );

      await tester.tap(find.byKey(const ValueKey('notion-write-rebrowse')));
      await tester.pump();
      // The sheet does not re-read anything itself: it hands the job back to the host
      // and closes, because the answer it was built on is now known to be stale.
      expect(rereads, 1);
      expect(
        repository.calls,
        hasLength(1),
        reason: 'a re-read is not another write',
      );
    });

    testWidgets('a refusal offers nothing to press again', (tester) async {
      // Six answers come back without a connection ever opening: no row, not an
      // update, nothing asked, no confirmation, a resume point off the list. Drawing
      // one of those like a stop would invent a "request 1 of 2" to blame, and offer a
      // button that can only produce the same refusal - so both are checked away here.
      // The way out is the one that closes the sheet.
      final account = accountOf();
      repository.outcome = const NotionWriteBackRefused(
        NotionWriteBackRefusal.ledgerRefused,
        failure: Failure(
          '这次写回要先让作者过一遍。',
          kind: FailureKind.validation,
          code: 'notion.write.needs_confirmation',
        ),
      );
      await pump(tester, account: account, onRebrowse: () {});
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('notion-write-resume')), findsNothing);
      expect(find.byKey(const ValueKey('notion-write-rebrowse')), findsNothing);
      expect(find.byKey(const ValueKey('notion-write-progress')), findsNothing);
      expect(
        find.text(_en.notionWriteStoppedLine(1, account.requestsTotal)),
        findsNothing,
      );
      expect(button(tester, 'notion-write-cancel').onPressed, isNotNull);
    });

    testWidgets('the resume label counts what the account has left', (
      tester,
    ) async {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final blocks = [for (var i = 0; i < limit + 7; i++) paragraph('第 $i 段')];
      final account = accountOf(blocks: blocks);
      // One properties request - the columns ride together in a single PATCH, and
      // `items` on that request is how many there are - plus two body batches, because
      // Notion takes at most notionBlockChildrenPerRequest children per call.
      expect(account.requestsTotal, 3);
      expect(account.bodyChunks.length, 2);
      await stopWith(
        tester,
        cause: NotionWriteCause.shapeRefused,
        account: account,
        requestsSent: 2,
        blocksAppended: limit,
      );

      expect(find.text(_en.notionWriteResumeAction(1)), findsOneWidget);
    });

    testWidgets('resuming sends from the receipt and not from the start', (
      tester,
    ) async {
      final blocks = [paragraph('第一段')];
      final account = accountOf(blocks: blocks);
      await stopWith(
        tester,
        cause: NotionWriteCause.forbidden,
        account: account,
        requestsSent: 1,
      );
      repository.outcome = NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: account.requestsTotal,
          columnsWritten: 0,
          blocksAppended: 1,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('notion-write-resume')));
      await tester.pumpAndSettle();

      expect(repository.calls.last.alreadySent, 1);
      expect(repository.calls.last.confirmed, isTrue);
    });

    testWidgets('answers in Chinese when the app is Chinese', (tester) async {
      // tool/ci/test_check_localizations.py is the ARB contract the repository has:
      // same keys in both files, every value non-empty, every placeholder declared by
      // the template present in both languages. All three hold for a Chinese file that
      // carries English sentences, which then reaches a reader as a screen that changes
      // language mid-sentence. Only a rendered widget notices, so that is where it is
      // checked - on the stop stage, whose copy is the text written this round.
      final account = accountOf();
      await stopWith(
        tester,
        cause: NotionWriteCause.forbidden,
        account: account,
        requestsSent: 0,
        locale: const Locale('zh'),
      );

      expect(find.text(_zh.notionWriteCauseForbidden), findsOneWidget);
      expect(find.text(_en.notionWriteCauseForbidden), findsNothing);

      final sentences = tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data ?? '')
          .where((text) => text.isNotEmpty)
          .toList();
      expect(sentences, isNotEmpty);
      for (final line in sentences) {
        expect(_hasHan(line), isTrue, reason: line);
      }
    });

    testWidgets('never shows the app own words', (tester) async {
      final account = accountOf();
      await stopWith(
        tester,
        cause: NotionWriteCause.shapeRefused,
        account: account,
        requestsSent: 0,
      );

      final rendered = tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data ?? '')
          .join('\n');
      for (final leaked in [
        'bodyChunk',
        'columnWrongType',
        'optionsNeverRead',
        'shapeRefused',
        'requestsSent',
        'NotionWriteCause',
      ]) {
        expect(rendered, isNot(contains(leaked)), reason: leaked);
      }
    });
  });

  group('while it runs', () {
    testWidgets('two synchronous presses start only one write', (tester) async {
      final gate = Completer<NotionWriteBackResult>();
      final account = accountOf();
      repository.gate = gate;
      repository.outcome = NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: account.requestsTotal,
          columnsWritten: 3,
          blocksAppended: 0,
        ),
      );
      await pump(tester, account: account);

      // Invoke the same callback twice before Flutter can rebuild the disabled
      // button. The synchronous guard, not the next frame, must prevent a duplicate.
      final confirm = button(tester, 'notion-write-confirm').onPressed!;
      confirm();
      confirm();
      await tester.pump();
      expect(repository.calls, hasLength(1));

      gate.complete(repository.outcome!);
      await tester.pumpAndSettle();
    });

    testWidgets('reports how far it got, per accepted request', (tester) async {
      final gate = Completer<NotionWriteBackResult>();
      final account = accountOf(blocks: [paragraph('第一段')]);
      repository.outcome = NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: 2,
          columnsWritten: 3,
          blocksAppended: 1,
        ),
      );
      repository.gate = gate;

      await pump(tester, account: account, blocks: [paragraph('第一段')]);
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pump();

      // The screen drives the callback, so the reader watching it can see the row
      // arriving rather than a spinner that knows nothing.
      repository.emit(
        NotionWriteReceipt(
          requestsSent: 1,
          columnsWritten: 3,
          blocksAppended: 0,
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('notion-write-progress')),
        findsOneWidget,
      );
      expect(
        find.text(_en.notionWriteSendingLine(1, account.requestsTotal, 0)),
        findsOneWidget,
      );

      gate.complete(repository.outcome!);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notion-write-close')), findsOneWidget);
    });
  });
}

/// What the device recorded about a copy, for the sheet's caveats.
ArticleProvenance _provenance({DateTime? originUpdatedAt}) => ArticleProvenance(
  localArticleId: 'local:aaaa',
  origin: ArticleRef(source: ContentSourceId.notion, id: 'page-1'),
  originNamespace: 'notion:table-1',
  originTitle: '工作区标题',
  copiedAt: DateTime.utc(2026, 3, 1, 9),
  originUpdatedAt: originUpdatedAt ?? DateTime.utc(2026, 3, 1, 8),
  localRevision: 4,
);

class _Call {
  _Call({
    required this.confirmed,
    required this.alreadySent,
    required this.blocks,
    required this.account,
  });
  final bool confirmed;
  final int alreadySent;
  final List<ArticleBlock> blocks;
  final NotionWriteAccount account;
}

/// The sender the sheet runs, recorded rather than real.
///
/// The sheet's own port is a stream of events, so this fake answers in those terms:
/// [emit] is one request the workspace confirmed, [outcome] the terminal answer, and
/// [gate] the pause a test needs to look at the screen while a write is still running.
/// The mapping from the ledger's answer to these events is the writer's own test's
/// business, not this screen's.
class _FakeWriter implements NotionArticleWriter {
  final List<_Call> calls = [];

  NotionWriteBackResult? outcome;

  /// When set, the write waits on this until the test completes it.
  Completer<NotionWriteBackResult>? gate;

  void Function(NotionWriteBackResult)? _emit;

  void emit(NotionWriteReceipt receipt) =>
      _emit?.call(NotionWriteBackProgress(receipt));

  @override
  Stream<NotionWriteBackResult> write(NotionWriteAsk ask) {
    calls.add(
      _Call(
        confirmed: ask.readerConfirmed,
        alreadySent: ask.alreadySent,
        blocks: ask.blocks,
        account: ask.account,
      ),
    );
    final results = StreamController<NotionWriteBackResult>();
    _emit = (result) {
      if (!results.isClosed) results.add(result);
    };
    () async {
      final settled = gate == null ? outcome! : await gate!.future;
      if (!results.isClosed) results.add(settled);
      await results.close();
    }();
    return results.stream;
  }
}
