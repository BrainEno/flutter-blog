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
  // 一份稿子，三个地方要用它（账、ask.content、ask.plan）。写回屏幕上「作者看到的
  // 那一栏」与「被算进价格的那一栏」必须是同一次构造的产物，所以这里只留一个来源：
  // 三份各写各的字面量正是第十五片那条缺陷的形状——屏幕说日期栏不变，载荷照写。
  NotionWriteContent contentOf({DateTime? authoredAt}) => NotionWriteContent(
    title: '一首诗',
    slug: 'yi-shou',
    summary: '关于春天',
    tags: const ['散文'],
    date: authoredAt,
  );

  NotionWriteAccount accountOf({
    List<ArticleBlock> blocks = const [],
    NotionWriteContent? content,
    // 新建的约定与改动的约定用的是同一张表、同一份稿子，只有动词不同——屏幕要按这个
    // 不同去挑发送端的方法，也要按它换掉那几句关于「那一页」的话。
    NotionWriteIntent intent = NotionWriteIntent.update,
  }) {
    final used = content ?? contentOf();
    final plan = planNotionArticleWrite(
      content: used,
      columnTypes: table,
      columnOptions: options,
      map: map,
    );
    return NotionWriteAccount.from(
      content: used,
      plan: plan,
      blocks: blocks,
      body: blocks.isEmpty ? null : notionBlockChildren(blocks: blocks),
      intent: intent,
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
    DateTime? authoredAt,
    NotionWriteBodyOmission? bodyOmission = NotionWriteBodyOmission.notAsked,
    int? existingBodyBlocks,
    ArticleProvenance? origin,
    DateTime? remoteEditedAt,
    bool creating = false,
    // 报价过期之后「重新算一次」这条出路。null 时屏幕不该出现那个按钮——它没有地方可去。
    Future<NotionWriteAsk?> Function(NotionWriteAsk stale)? onRequote,
  }) async {
    final askContent = contentOf(authoredAt: authoredAt);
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
              content: askContent,
              plan: planNotionArticleWrite(
                content: askContent,
                columnTypes: table,
                columnOptions: options,
                map: map,
              ),
              account: account,
              pageId: creating ? '' : 'page-1',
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
            onRequote: onRequote,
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

    testWidgets('a write that fills the date column does not say it stayed', (
      tester,
    ) async {
      // 第十五片在屏幕上要看见的那一幕。作者给这篇记过一天，于是那一栏进了写入清单，
      // 「日期栏保持不变」这句话就必须消失——同屏出现两句互相否认的话，作者读到的
      // 是「应用不会碰我的表」，而按下去日期就变了。
      final day = DateTime.utc(2024, 3, 1);
      await pump(
        tester,
        account: accountOf(content: contentOf(authoredAt: day)),
        authoredAt: day,
      );

      expect(find.text(_en.notionWriteCaveatDateSkipped), findsNothing);
      expect(find.textContaining(_en.notionSourceFieldDate), findsOneWidget);
    });

    testWidgets('a date-less article names the omission and shows no column', (
      tester,
    ) async {
      // 反面那半边：这一片没有日期，屏幕要说「这一篇没有记下的创作日期」，
      // 而不是把空栏写成任何东西。清单里也不该出现发布日期那一行——列上没东西可写
      // 不是「写进去了」。
      await pump(tester, account: accountOf(), dateSkipped: true);

      expect(find.text(_en.notionWriteCaveatDateSkipped), findsOneWidget);
      expect(find.textContaining(_en.notionSourceFieldDate), findsNothing);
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

  group('the sheet over a create', () {
    /// The two questions a create asks of this screen that an update never does: which
    /// verb ran, and what happens after the row exists. Both are answered here rather
    /// than in the sender's tests because the screen is the thing that picks the verb and
    /// the thing that decides whether to offer the button again.
    NotionWriteAccount created({List<ArticleBlock> blocks = const []}) =>
        accountOf(blocks: blocks, intent: NotionWriteIntent.create);

    testWidgets('sends a create through the create verb', (tester) async {
      final account = created();
      repository.outcome = NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: account.requestsTotal,
          columnsWritten: 3,
          blocksAppended: 0,
          createdPageId: 'row-9',
        ),
      );

      await pump(tester, account: account, creating: true);
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(repository.calls, hasLength(1));
      expect(repository.calls.single.creates, isTrue);
      // The agreement the sender got is this screen's, not a fresh one: the account the
      // reader read is the account that goes out.
      expect(repository.calls.single.account.intent, NotionWriteIntent.create);
    });

    testWidgets('says a row is being made, and not that a page has no stamp', (
      tester,
    ) async {
      // `notionWriteCaveatUnchecked` is a sentence about a page this app failed to read.
      // A create has no page to have failed to read, and showing that line would send the
      // author off to check a row that does not exist yet.
      final account = created();
      await pump(tester, account: account, creating: true);

      expect(
        find.text(_en.notionWriteCaveatCreateRow),
        findsOneWidget,
        reason: '新建必须说清这是多一行，不是改一行',
      );
      expect(
        find.text(_en.notionWriteCaveatUnchecked),
        findsNothing,
        reason: '还没有一页可言',
      );
      expect(find.text(_en.notionWriteCaveatMoved), findsNothing);

      // And the Chinese catalog answers in Chinese, for the reason the file gives:
      // an ARB whose zh value is English text passes every key gate there is.
      await pump(
        tester,
        account: account,
        creating: true,
        locale: const Locale('zh'),
      );
      final zhLines = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? '')
          .join('\n');
      expect(_hasHan(zhLines), isTrue);
      expect(zhLines, contains(_zh.notionWriteCaveatCreateRow));
    });

    testWidgets('offers no resume once the row exists', (tester) async {
      // The one write this app cannot take back. `PATCH /v1/blocks/{id}/children` has no
      // idempotency key, and a second `POST /v1/pages` is a second row - so after the row
      // is made, the screen has to stop offering the button that would make another and
      // name the row it made instead.
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = NotionWriteBackStopped(
        receipt: NotionWriteReceipt(
          requestsSent: 1,
          columnsWritten: 3,
          blocksAppended: 0,
          stoppedOn: account.remainingAfter(1).first,
          cause: NotionWriteCause.unavailable,
          createdPageId: 'row-9',
        ),
        cause: NotionWriteCause.unavailable,
        failure: const Failure('Notion 此刻连不上。'),
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        // Offered because the sheet's own rule is that reading the row again is the way out
        // of an uncertain stop: without a callback the button is not rendered at all, and the
        // test would pass for the wrong reason.
        onRebrowse: () {},
        creating: true,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(account.remainingAfter(1), isNotEmpty);
      expect(find.byKey(const ValueKey('notion-write-resume')), findsNothing);
      expect(find.text(_en.notionWriteCreatedRowLine('row-9')), findsOneWidget);
      // Reading the row is still the honest next step, and it is the one left.
      expect(
        find.byKey(const ValueKey('notion-write-rebrowse')),
        findsOneWidget,
      );
    });

    testWidgets('still resumes a create that never made a row', (tester) async {
      // The guard must not become "a create cannot be resumed at all": a stop on the POST
      // itself left nothing behind, and the author's article is still unsent.
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = NotionWriteBackStopped(
        receipt: NotionWriteReceipt(
          requestsSent: 0,
          columnsWritten: 0,
          blocksAppended: 0,
          stoppedOn: account.remainingAfter(0).first,
          cause: NotionWriteCause.quotaSpent,
        ),
        cause: NotionWriteCause.quotaSpent,
        failure: const Failure('这个工作区此刻没有额度。'),
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        creating: true,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('notion-write-resume')), findsOneWidget);
      expect(find.text(_en.notionWriteCreatedRowLine('row-9')), findsNothing);
    });

    testWidgets('names the row it made after a clean finish', (tester) async {
      final account = created();
      repository.outcome = NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: account.requestsTotal,
          columnsWritten: 3,
          blocksAppended: 0,
          createdPageId: 'row-9',
        ),
      );

      await pump(tester, account: account, creating: true);
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.text(_en.notionWriteDoneLine(3, 0)), findsOneWidget);
      expect(find.text(_en.notionWriteCreatedRowLine('row-9')), findsOneWidget);
      expect(find.byKey(const ValueKey('notion-write-close')), findsOneWidget);
    });
  });
  group('a create whose result is unknown', () {
    // 与上面那组同名的小助手：放在组里是因为「新建」这个动词要能从账号上读出来，
    // 而不是从测试的名字上。
    NotionWriteAccount created({List<ArticleBlock> blocks = const []}) =>
        accountOf(blocks: blocks, intent: NotionWriteIntent.create);

    testWidgets('offers no resume, and says to look at the table first', (
      tester,
    ) async {
      // 这一支是第十四片的全部理由。旧的屏幕问的是「我们拿到编号了吗」，而一次超时恰恰
      // 拒绝回答这个问题：它既没说建成、也没说没建成。当时它拿到「没有」，于是把「接着送」
      // 摆在最显眼的位置——而「接着送」在新建这里就是再 POST 一次，作者的表里就多一份。
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = NotionWriteBackStopped(
        receipt: const NotionWriteReceipt(
          requestsSent: 0,
          columnsWritten: 0,
          blocksAppended: 0,
          stoppedOn: null,
          cause: NotionWriteCause.unreachable,
          createAsked: true,
        ),
        cause: NotionWriteCause.unreachable,
        failure: const Failure('没问到 Notion，这次写回停在半路。'),
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        onRebrowse: () {},
        creating: true,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('notion-write-resume')), findsNothing);
      expect(
        find.text(_en.notionWriteCreateUncertainLine),
        findsOneWidget,
        reason: '说不清就要说不清',
      );
      expect(
        find.text(_en.notionWriteCreateCheckTableHint),
        findsOneWidget,
        reason: '下一步是去表里看，不是再按一次',
      );
      expect(
        find.byKey(const ValueKey('notion-write-create-absent')),
        findsOneWidget,
      );
      expect(find.text(_zh.notionWriteCreateUncertainLine), findsNothing);
    });

    testWidgets('the Chinese catalog answers the uncertain stop too', (
      tester,
    ) async {
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = NotionWriteBackStopped(
        receipt: const NotionWriteReceipt(
          requestsSent: 0,
          columnsWritten: 0,
          blocksAppended: 0,
          cause: NotionWriteCause.unexpectedAnswer,
          createAsked: true,
        ),
        cause: NotionWriteCause.unexpectedAnswer,
        failure: const Failure('Notion 的回答不是预期格式'),
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        locale: const Locale('zh'),
        creating: true,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.text(_zh.notionWriteCreateUncertainLine),
        findsOneWidget,
        reason: 'zh 目录里这条必须是中文，否则两道 gate 都会绿着放过一句英文',
      );
      expect(_hasHan(_zh.notionWriteCreateUncertainLine), isTrue);
      expect(find.byKey(const ValueKey('notion-write-resume')), findsNothing);
    });

    testWidgets('after the author vouches that the row is absent, it may go', (
      tester,
    ) async {
      // 人工恢复路径：应用说不出结果，但一个真的去看过表的人能说。按下去之后 resume 才出现
      // ——它不是一个自动重试，是一次有人签字的再发。
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = NotionWriteBackStopped(
        receipt: const NotionWriteReceipt(
          requestsSent: 0,
          columnsWritten: 0,
          blocksAppended: 0,
          cause: NotionWriteCause.unavailable,
          createAsked: true,
        ),
        cause: NotionWriteCause.unavailable,
        failure: const Failure('Notion 服务暂时不可用，请稍后重试'),
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        creating: true,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notion-write-resume')), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('notion-write-create-absent')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('notion-write-resume')), findsOneWidget);
    });

    testWidgets('a row that was made and not written down is said out loud', (
      tester,
    ) async {
      final account = created();
      repository.outcome = const NotionWriteBackDone(
        NotionWriteReceipt(
          requestsSent: 1,
          columnsWritten: 3,
          blocksAppended: 0,
          createdPageId: 'row-9',
        ),
        provenance: NotionProvenanceFate.lost,
      );

      await pump(tester, account: account, creating: true);
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.text(_en.notionWriteProvenanceLostLine),
        findsOneWidget,
        reason: '远端成了、设备没记住，不能报成一个干净的成功',
      );
      expect(find.text(_en.notionWriteCreatedRowLine('row-9')), findsOneWidget);
    });
  });

  group('a quote that fell behind the draft', () {
    NotionWriteAccount created({List<ArticleBlock> blocks = const []}) =>
        accountOf(blocks: blocks, intent: NotionWriteIntent.create);

    testWidgets('the sender refuses it and the screen offers a new price', (
      tester,
    ) async {
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = const NotionWriteBackRefused(
        NotionWriteBackRefusal.articleChanged,
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        creating: true,
        // 一份「重新算过」的约定：同样的表、新的清单（正文这次一段都不送）。屏幕要的
        // 只是「拿到一个新的 ask 并换上」，所以这里给的是一个明显不同的报价。
        onRequote: (stale) async => NotionWriteAsk(
          content: stale.content,
          plan: stale.plan,
          account: accountOf(intent: NotionWriteIntent.create),
          pageId: '',
          tableId: 'table-1',
          remoteParentId: 'table-1',
        ),
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.text(_en.notionWriteBlockArticleChanged), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('notion-write-requote')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(_en.notionWriteStaleQuoteLine), findsOneWidget);
      expect(
        find.byKey(const ValueKey('notion-write-confirm')),
        findsOneWidget,
      );
    });

    testWidgets('with no way to re-quote, it says so and stops', (
      tester,
    ) async {
      final account = created(blocks: [paragraph('第一段')]);
      repository.outcome = const NotionWriteBackRefused(
        NotionWriteBackRefusal.copyMoved,
      );

      await pump(
        tester,
        account: account,
        blocks: [paragraph('第一段')],
        creating: true,
      );
      await tester.tap(find.byKey(const ValueKey('notion-write-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('notion-write-requote')), findsNothing);
      expect(find.byKey(const ValueKey('notion-write-cancel')), findsOneWidget);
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
    this.creates = false,
  });
  final bool confirmed;
  final int alreadySent;
  final List<ArticleBlock> blocks;
  final NotionWriteAccount account;

  /// 走的是新建那一支。屏幕自己挑动词，所以这个数就是「挑对了吗」唯一能钉的证据。
  final bool creates;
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
  Stream<NotionWriteBackResult> write(NotionWriteAsk ask) =>
      _run(ask, creates: false);

  /// A create is recorded as one, because the screen's two most important create claims —
  /// no resume button once a row exists, and a line naming that row — are both about which
  /// verb ran. A fake that only ever saw [write] could not be made to prove them.
  @override
  Stream<NotionWriteBackResult> create(NotionWriteAsk ask) =>
      _run(ask, creates: true);

  Stream<NotionWriteBackResult> _run(
    NotionWriteAsk ask, {
    required bool creates,
  }) {
    calls.add(
      _Call(
        confirmed: ask.readerConfirmed,
        alreadySent: ask.alreadySent,
        blocks: ask.blocks,
        account: ask.account,
        creates: creates,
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
