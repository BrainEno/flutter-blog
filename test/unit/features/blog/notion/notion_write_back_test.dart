import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/notion/notion_article_writer_impl.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/data/notion/notion_write_repository_impl.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:belog/features/blog/data/notion/notion_block_mapper_impl.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';
import 'package:belog/features/blog/presentation/notion/notion_write_back_flow.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The agreement a page builds, the sender that runs it, and the entry point that
/// finds the row.
///
/// Three claims are pinned here, and they are this slice's claims rather than general
/// Dart behaviour:
///
/// * an ask calls itself writable only with **Notion's** page id and table id, and
///   confirming it copies the ask instead of mutating it - the numbers on the screen and
///   the list the sender walks have to be one list;
/// * the writer refuses a bad target **before** the ledger is touched. A refusal that
///   reached the transport would be a request the author never approved;
/// * the entry point resolves the page id from the article's **source and provenance
///   record**, never from the shape of an id: a no-wave slug stays blocked even when it
///   is a well-formed uuid, and a copy of another workspace stays blocked even when its
///   page id is real (ADR 0013, ADR 0014).
void main() {
  const page = '425315cb-0ec8-80f7-96a6-ee5136b92d72';
  const table = '01331af0-b39c-4c76-991c-a2d67804c5ca';
  const tableTypes = <String, String>{
    'Page': 'title',
    'Date': 'date',
    'Tags': 'multi_select',
    'Excerpt': 'rich_text',
  };

  NotionWriteContent content() =>
      const NotionWriteContent(title: '下一轮', tags: ['散文'], summary: '作者写的摘要');

  NotionWriteAsk askOf({
    String pageId = page,
    String tableId = table,
    ArticleProvenance? record,
    int? localRevision,
    DateTime? remoteEditedAt,
    String? remoteParentId = table,
    bool confirmed = false,
    bool dateSkipped = false,
    // The create's own tests need an ask whose account says create; every earlier test in
    // this file was written when update was the only verb, so update stays the default and
    // the flag is what names the difference.
    NotionWriteIntent intent = NotionWriteIntent.update,
    List<ArticleBlock> blocks = const [],
    NotionWriteBodyOmission? bodyOmission,
    int? existingBodyBlocks,
    // 一张「没有标题列」的表只有在新建时才是要害，所以列形状留给测试换。
    // 标题同样要能换：一个有标题列的表配上空标题，建出来还是「无标题」。
    String? title,
    Map<String, String>? columnTypes,
    NotionPropertyMap propertyMap = const NotionPropertyMap(
      date: 'Date',
      tags: 'Tags',
      summary: 'Excerpt',
    ),
  }) {
    final standing = content();
    final value = title == null
        ? standing
        : NotionWriteContent(
            title: title,
            tags: standing.tags,
            summary: standing.summary,
          );
    final plan = planNotionArticleWrite(
      content: value,
      columnTypes: columnTypes ?? tableTypes,
      columnOptions: const {
        'Tags': {'其他', '散文'},
      },
      map: propertyMap,
    );
    return NotionWriteAsk(
      content: value,
      plan: plan,
      account: NotionWriteAccount.from(
        content: value,
        plan: plan,
        blocks: blocks,
        body: blocks.isEmpty ? null : notionBlockChildren(blocks: blocks),
        intent: intent,
      ),
      pageId: pageId,
      tableId: tableId,
      blocks: blocks,
      originRecord: record,
      localArticleId: record?.localArticleId,
      localRevision: localRevision,
      remoteEditedAt: remoteEditedAt,
      remoteParentId: remoteParentId,
      dateColumnSkipped: dateSkipped,
      bodyOmission: bodyOmission,
      existingBodyBlocks: existingBodyBlocks,
      readerConfirmed: confirmed,
    );
  }

  List<ArticleBlock> bodyOf(int paragraphs) => [
    for (var i = 0; i < paragraphs; i++)
      ArticleTextBlock(
        id: 'p$i',
        kind: ArticleTextKind.paragraph,
        text: '第 $i 段正文',
        runs: [ArticleInlineRun(text: '第 $i 段正文')],
      ),
  ];

  ArticleProvenance recordOf({
    String row = 'local:aaaa',
    String originId = page,
    String namespace = 'notion:$table',
    DateTime? originUpdatedAt,
  }) => ArticleProvenance(
    localArticleId: row,
    origin: ArticleRef(source: ContentSourceId.notion, id: originId),
    originNamespace: namespace,
    originTitle: '工作区标题',
    copiedAt: DateTime.utc(2026, 3, 1, 9),
    originUpdatedAt: originUpdatedAt ?? DateTime.utc(2026, 3, 1, 8),
    localRevision: 4,
  );

  LocalArticle copyOf({
    int revision = 4,
    String body = '正文',
    String title = '下一轮',
    // 第十五片：这一篇有没有「作者写下的那一天」决定了日期栏是被写还是被跳过，
    // 所以它是 fixture 的一部分。默认仍然没有——`updatedAt` 顶不了它，那正是
    // `authoredAt` 存在的理由。
    DateTime? authoredAt,
  }) => LocalArticle(
    id: 'local:aaaa',
    title: title,
    body: body,
    summary: '作者写的摘要',
    tags: const ['散文'],
    createdAt: DateTime.utc(2026, 3, 1),
    updatedAt: DateTime.utc(2026, 3, 5),
    authoredAt: authoredAt,
    revision: revision,
  );

  Blog articleOf({
    ContentSourceId source = ContentSourceId.notion,
    String id = page,
  }) => Blog(
    id: id,
    title: '下一轮',
    content: '正文',
    posterId: '',
    imageUrl: '',
    tags: const ['散文'],
    updatedAt: DateTime.utc(2026, 3, 1),
    source: source,
  );

  group('the agreement', () {
    test('a page and a table are both needed to call itself writable', () {
      expect(askOf().canWrite, isTrue);
      expect(askOf(pageId: '').canWrite, isFalse);
      expect(askOf(tableId: '  ').canWrite, isFalse);
      expect(askOf().requests, isNotEmpty);
    });

    test('an unconfirmed parent is not a writable target', () {
      // Silence from the pre-flight read is not evidence. The old shape of this rule
      // ("refuse only when the parent says another table") let a page whose parent was
      // missing, unparseable, or of an unknown type through to the transport, which is
      // the exact case where Notion refuses *after* the first request has landed.
      expect(askOf(remoteParentId: null).parentConfirmed, isFalse);
      expect(askOf(remoteParentId: null).parentUnknown, isTrue);
      expect(askOf(remoteParentId: null).canWrite, isFalse);
      expect(askOf(remoteParentId: ' ').parentUnknown, isTrue);
      expect(askOf(remoteParentId: table).parentConfirmed, isTrue);
      expect(askOf(remoteParentId: 'other').parentConfirmed, isFalse);
      expect(askOf(remoteParentId: 'other').parentUnknown, isFalse);
    });

    test('a parent that is not the configured table is a disagreement', () {
      expect(askOf(remoteParentId: table).parentDisagrees, isFalse);
      expect(askOf(remoteParentId: 'another-table').parentDisagrees, isTrue);
      // Never looked is not the same as disagreed: the screen says it did not check.
      expect(askOf().parentDisagrees, isFalse);
    });

    test('a page edited after the copy was taken is confirmed by hand', () {
      final copied = recordOf();
      expect(
        askOf(
          record: copied,
          localRevision: 4,
          remoteEditedAt: DateTime.utc(2026, 3, 2),
        ).remoteMovedSinceCopy,
        isTrue,
      );
      expect(
        askOf(
          record: copied,
          localRevision: 4,
          remoteEditedAt: DateTime.utc(2026, 3, 1, 7),
        ).remoteMovedSinceCopy,
        isFalse,
      );
      // No stamp means no claim either way.
      expect(
        askOf(record: copied, localRevision: 4).remoteMovedSinceCopy,
        isFalse,
      );
      expect(
        askOf(
          record: copied,
          localRevision: 4,
          remoteEditedAt: DateTime.utc(2026, 3, 2),
        ).asksToConfirm,
        isTrue,
      );
    });

    test('the agreement holds only for the copy it was made about', () {
      final copied = recordOf();
      final agreement = askOf(record: copied, localRevision: 4);
      expect(
        agreement.stillAgreesAboutThisPage(
          record: copied,
          currentLocalRevision: 4,
        ),
        isTrue,
      );
      expect(
        agreement.stillAgreesAboutThisPage(
          record: copied,
          currentLocalRevision: 5,
        ),
        isFalse,
      );
      expect(
        agreement.stillAgreesAboutThisPage(
          record: recordOf(row: 'local:bbbb'),
          currentLocalRevision: 4,
        ),
        isFalse,
      );
      // A row that stopped being a copy is a change, not a blank.
      expect(
        agreement.stillAgreesAboutThisPage(
          record: null,
          currentLocalRevision: 4,
        ),
        isFalse,
      );
      // No record at all means nothing to have moved.
      expect(
        askOf().stillAgreesAboutThisPage(
          record: null,
          currentLocalRevision: null,
        ),
        isTrue,
      );
      // 而一份**说了自己是对哪一版**的约定，拿不到对面那一版时不许说「没变」。比不了就是
      // 没比过：让缺一个 revision 读成通过，等于任何一个忘了盖 revision 的调用方都能发出
      // 一份作者没见过的正文。
      expect(
        askOf(
          record: copied,
          localRevision: null,
        ).stillAgreesAboutThisPage(record: copied, currentLocalRevision: 4),
        isFalse,
        reason: '报价没带 revision：应用说不出这是对哪一版',
      );
      expect(
        askOf(
          record: copied,
          localRevision: 4,
        ).stillAgreesAboutThisPage(record: copied, currentLocalRevision: null),
        isFalse,
        reason: '读不出当前那一版，同理',
      );
    });

    test(
      'confirming copies the ask, changing only the answer and the resume',
      () {
        final agreement = askOf();
        final confirmed = agreement.confirmed(sent: 2);
        expect(agreement.readerConfirmed, isFalse);
        expect(confirmed.readerConfirmed, isTrue);
        expect(confirmed.alreadySent, 2);
        expect(confirmed.account, same(agreement.account));
        expect(confirmed.pageId, agreement.pageId);
        expect(confirmed.tableId, agreement.tableId);
        expect(confirmed.requests.length, agreement.requests.length);
      },
    );
    test('正文的三种不写，是三种不同的约定', () {
      // The screen reads these booleans off the ask. If `unknown` and `pageHasBody`
      // collapsed into one answer, the author would be told to go delete blocks that may
      // not exist - or not told to go delete ones that do. Pinned as one table rather
      // than four tests, so a future change shows up as the row it broke.
      const cases = <String, NotionWriteBodyOmission?>{
        'written': null,
        'workspace page': NotionWriteBodyOmission.notAsked,
        'unreadable': NotionWriteBodyOmission.unknown,
        'page has a body': NotionWriteBodyOmission.pageHasBody,
      };
      for (final entry in cases.entries) {
        final omission = entry.value;
        // Built the way the entry point builds it: an ask that leaves the body behind
        // carries no body blocks. The contradiction case is its own test below.
        final ask = askOf(
          blocks: omission == null ? bodyOf(2) : const [],
          bodyOmission: omission,
          existingBodyBlocks: omission == NotionWriteBodyOmission.pageHasBody
              ? 3
              : omission == NotionWriteBodyOmission.unknown
              ? null
              : 0,
        );
        expect(ask.writesBody, omission == null, reason: entry.key);
        expect(
          ask.bodyLeftOnServer,
          omission == NotionWriteBodyOmission.unknown ||
              omission == NotionWriteBodyOmission.pageHasBody,
          reason: entry.key,
        );
        // The two omissions that follow an author's own edit force a confirmation of
        // their own; `notAsked` is the workspace page, where no edit of anybody's is
        // being dropped, and `written` confirms on the account's own reasons only.
        expect(
          ask.asksToConfirm,
          omission == NotionWriteBodyOmission.unknown ||
              omission == NotionWriteBodyOmission.pageHasBody ||
              ask.account.asksToConfirm,
          reason: entry.key,
        );
        expect(ask.canWrite, isTrue, reason: entry.key);
        // A copy whose body stays behind is still writable: the columns are the reason
        // the author came here, and refusing the whole write over a limitation of the
        // prose would punish a tag edit for something the body cannot do.
        expect(ask.hasBlockChanges, omission == null, reason: entry.key);
      }
    });

    test('一份自己跟自己矛盾的约定不许发出去', () async {
      // "Your text stays on the page" beside a payload that appends three blocks is not
      // two facts to choose between - it is one of them being false. The sender refuses
      // rather than picking a side, and refuses before it reaches the ledger, so nothing
      // lands in a workspace while the screen is describing another write.
      final ask = askOf(
        blocks: bodyOf(3),
        bodyOmission: NotionWriteBodyOmission.pageHasBody,
        existingBodyBlocks: 2,
      );
      expect(ask.bodyContradiction, isTrue);
      expect(ask.canWrite, isFalse);
      expect(ask.writesBody, isFalse);

      final ledger = _RecordingLedger();
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).write(ask).toList();
      expect(ledger.calls, isEmpty);
      final refused = results.single as NotionWriteBackRefused;
      expect(refused.refusal, NotionWriteBackRefusal.bodyContradiction);
    });

    test('正文为空时不算矛盾，也不许说「正文也走」', () {
      final ask = askOf();
      expect(ask.bodyContradiction, isFalse);
      expect(ask.writesBody, isFalse);
      expect(ask.bodyLeftOnServer, isFalse);
      expect(ask.bodyOmission, isNull);
      expect(ask.existingBodyBlocks, isNull);
    });
  });

  group('the sender', () {
    test(
      'a page it cannot name is refused without touching the ledger',
      () async {
        final ledger = _RecordingLedger();
        final results = await NotionArticleWriterImpl(
          ledger: ledger,
        ).write(askOf(pageId: '')).toList();
        expect(results, hasLength(1));
        expect(
          (results.single as NotionWriteBackRefused).refusal,
          NotionWriteBackRefusal.pageUnknown,
        );
        expect(ledger.calls, isEmpty);
      },
    );

    test(
      'a page in another table is refused before the first request',
      () async {
        final ledger = _RecordingLedger();
        final results = await NotionArticleWriterImpl(
          ledger: ledger,
        ).write(askOf(remoteParentId: 'another-table')).toList();
        expect(
          (results.single as NotionWriteBackRefused).refusal,
          NotionWriteBackRefusal.pageInAnotherTable,
        );
        expect(ledger.calls, isEmpty);
      },
    );

    test(
      'a parent the workspace never named does not reach the ledger',
      () async {
        final ledger = _RecordingLedger();
        final results = await NotionArticleWriterImpl(
          ledger: ledger,
        ).write(askOf(remoteParentId: null, confirmed: true)).toList();
        expect(
          (results.single as NotionWriteBackRefused).refusal,
          NotionWriteBackRefusal.parentUnknown,
        );
        expect(ledger.calls, isEmpty);
      },
    );

    test('a throw after a landed batch reports what landed, not zero', () async {
      // The defect this test exists for: the sender used to answer its own failure with
      // a hand-built empty receipt. One request had already been accepted, so the
      // screen would have said "nothing yet" over a row whose columns were written -
      // and the resume button under it would have sent that request a second time.
      final ledger = _RecordingLedger()
        ..progress = const [
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 3,
            blocksAppended: 0,
          ),
        ]
        ..throws = StateError(
          'the sender fell over after one accepted request',
        );
      // A body is part of this fixture on purpose: the agreement's request list is
      // [properties, body chunk], so "one landed" leaves a request genuinely in flight.
      // With columns only the list has one request and a landed batch is the whole
      // write, which is a different answer than the one under test.
      final agreement = askOf(confirmed: true, blocks: bodyOf(2));
      expect(agreement.requests, hasLength(2));
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).write(agreement).toList();
      final halt = results.last as NotionWriteBackStopped;
      expect(halt.receipt.requestsSent, 1);
      expect(halt.receipt.columnsWritten, 3);
      expect(halt.receipt.blocksAppended, 0);
      expect(halt.receipt.isComplete, isFalse);
      // The request named is the one that was in flight, not the one that landed.
      expect(halt.receipt.stoppedOn, agreement.requests[1]);
      expect(halt.cause, NotionWriteCause.unexpectedAnswer);
      expect(results.first, isA<NotionWriteBackProgress>());
    });

    test(
      'the resume from a throw continues where the landed batch stopped',
      () async {
        final ledger = _RecordingLedger()
          ..progress = const [
            NotionWriteReceipt(
              requestsSent: 1,
              columnsWritten: 3,
              blocksAppended: 0,
            ),
          ]
          ..throws = StateError('boom');
        final writer = NotionArticleWriterImpl(ledger: ledger);
        final first = await writer.write(askOf(confirmed: true)).toList();
        final receipt = (first.last as NotionWriteBackStopped).receipt;
        // The screen hands back what the receipt said, and the ledger is told to count
        // those requests as done rather than send them again. Whether a counted request
        // is really skipped is the tenth slice's sender's job, asserted in
        // notion_write_repository_impl_test.dart.
        final resumed = askOf(
          confirmed: true,
          blocks: bodyOf(2),
        ).confirmed(sent: receipt.requestsSent);
        expect(resumed.alreadySent, 1);
        await writer.write(resumed).toList();
        expect(ledger.calls.last.alreadySent, 1);
        expect(ledger.calls.last.readerConfirmed, isTrue);
      },
    );

    test('a throw before any request still reports an untouched row', () async {
      final ledger = _RecordingLedger()
        ..throws = StateError('nothing went out');
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).write(askOf(confirmed: true)).toList();
      final halt = results.single as NotionWriteBackStopped;
      expect(halt.receipt.requestsSent, 0);
      expect(halt.receipt.columnsWritten, 0);
      expect(halt.receipt.stoppedOn, askOf(blocks: bodyOf(2)).requests.first);
    });

    test('progress arrives before the terminal answer', () async {
      final ledger = _RecordingLedger()
        ..progress = const [
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 3,
            blocksAppended: 0,
          ),
        ]
        ..outcome = const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 3,
            blocksAppended: 0,
          ),
        );
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).write(askOf(confirmed: true)).toList();
      expect(results.first, isA<NotionWriteBackProgress>());
      expect(
        (results.first as NotionWriteBackProgress).receipt.requestsSent,
        1,
      );
      expect(results.last, isA<NotionWriteBackDone>());
      expect((results.last as NotionWriteBackDone).receipt.columnsWritten, 3);
      // The confirmation and the resume the sheet was holding travel to the ledger.
      expect(ledger.calls.single.readerConfirmed, isTrue);
      expect(ledger.calls.single.alreadySent, 0);
    });

    test('a stop keeps the cause the workspace answered with', () async {
      final ledger = _RecordingLedger()
        ..outcome = NotionWriteStopped(
          receipt: const NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 0,
            blocksAppended: 0,
            cause: NotionWriteCause.quotaSpent,
          ),
          failure: const Failure('工作区的配额用完了。', kind: FailureKind.server),
        );
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).write(askOf(confirmed: true)).toList();
      final halt = results.single as NotionWriteBackStopped;
      expect(halt.cause, NotionWriteCause.quotaSpent);
      expect(halt.receipt.requestsSent, 1);
    });

    test('the ledger\'s own codes come back as this slice\'s refusals', () async {
      final ledger = _RecordingLedger()
        ..outcome = const NotionWriteRefused(
          NotionWriteReceipt.none(),
          Failure(
            '表里还没有这一行。',
            kind: FailureKind.validation,
            code: 'notion.write.not_update',
          ),
        );
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).write(askOf(confirmed: true)).toList();
      final refused = results.single as NotionWriteBackRefused;
      expect(refused.refusal, NotionWriteBackRefusal.pageUnknown);
      // The sender's sentence rides along: a code nobody has worded is not made up.
      expect(refused.failure?.code, 'notion.write.not_update');
    });
  });

  // 第十四片：把「远端成了」与「设备知道了」分成两件事，并把一次说不清的新建钉死在
  // 不许再 POST 上。这些用例都从 `flow.writer` 走，因为这两条保证属于**这次写回**而不是
  // 属于某个屏幕——上一片它们挂在 `_open` 里，于是绕过那张屏幕的调用就悄悄两条都没有。
  group('写回的两本账', () {
    test('远端建成了、设备记不下：编号进待认清单，终端事件说 lost', () async {
      final settings = _FakeSettings(dataSourceId: table);
      final provenance = _FakeProvenance(failRecord: true);
      final ledger = _RecordingLedger()
        ..outcome = const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            createdPageId: page,
          ),
        );
      final flow = _flow(
        settings: settings,
        provenance: provenance,
        withLedger: ledger,
      );
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      final done = results.last as NotionWriteBackDone;
      expect(done.receipt.createdPageId, page);
      expect(done.provenance, NotionProvenanceFate.lost);
      expect(provenance.recorded, isEmpty, reason: 'record 真的失败了，不能假装写上去了');
      expect(settings.pending?.pageId, page, reason: '下一打开要有东西可认');
      expect(settings.pendingClears, 0);
    });

    test('待认清单先写、记录后写：中途崩了也留得下编号', () async {
      // 顺序就是这条用例的全部内容：如果先写 provenance 再写暂存，那么进程正好落在两次
      // await 之间时，Notion 已经有行而设备一无所知——那才是重复发布的入口。两个观察者
      // 把顺序读出来，而不是靠代码注释声称。
      final order = <String>[];
      final settings = _FakeSettings(
        dataSourceId: table,
        onPendingWrite: () => order.add('pending'),
      );
      final provenance = _FakeProvenance(
        failRecord: true,
        onRecord: () => order.add('record'),
      );
      final ledger = _RecordingLedger()
        ..outcome = const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            createdPageId: page,
          ),
        );
      final flow = _flow(
        settings: settings,
        provenance: provenance,
        withLedger: ledger,
      );
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      await flow.writer.create(ask.confirmed()).toList();

      expect(order, ['pending', 'record']);
      expect(settings.pending?.pageId, page);
    });

    test('连备忘都写不下时，仍然不许报成干净的成功', () async {
      // 最坏的一格：Notion 有那一行，而设备连「有这一行」都存不住。这一支必须由屏幕说
      // lost，而不是因为 record 没跑就沉默——但清单写不下去，也确实没有东西可以留给下一次。
      final order = <String>[];
      final settings = _FakeSettings(
        dataSourceId: table,
        failPending: true,
        onPendingWrite: () => order.add('pending'),
      );
      final provenance = _FakeProvenance(onRecord: () => order.add('record'));
      final ledger = _RecordingLedger()
        ..outcome = const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            createdPageId: page,
          ),
        );
      final flow = _flow(
        settings: settings,
        provenance: provenance,
        withLedger: ledger,
      );
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      expect(
        (results.last as NotionWriteBackDone).provenance,
        NotionProvenanceFate.lost,
      );
      expect(provenance.recorded, isEmpty, reason: '暂存都写不进，不该接着改设备的账');
      expect(order, ['pending'], reason: 'record 一次都不该跑');
    });

    test('下一次打开这一篇：认下那一行，当改动处理，不再 POST', () async {
      final settings = _FakeSettings(
        dataSourceId: table,
        pending: NotionPendingCreatedRow(
          localArticleId: 'local:aaaa',
          pageId: page,
          tableId: table,
          at: DateTime.utc(2026, 3, 6),
        ),
      );
      final recorded = <ArticleProvenance>[];
      final ledger = _RecordingLedger();
      final flow = _flow(
        settings: settings,
        provenance: _FakeProvenance(recorded: recorded),
        withLedger: ledger,
      );

      final start = await flow.prepareSaved(copyOf());

      final ready = start as NotionWriteBackReady;
      expect(ready.ask.isCreate, isFalse, reason: '这一行已经在了，动词必须是改动');
      expect(ready.ask.pageId, page);
      expect(recorded, hasLength(1));
      expect(recorded.single.origin.id, page);
      expect(settings.pending, isNull, reason: '认下来就该把备忘划掉');

      await flow.writer.write(ready.ask.confirmed()).toList();

      expect(ledger.calls.single.creates, isFalse);
    });

    test('待认的那一行属于别的表：不认、不建，直接拒', () async {
      final settings = _FakeSettings(
        dataSourceId: table,
        pending: NotionPendingCreatedRow(
          localArticleId: 'local:aaaa',
          pageId: page,
          tableId: 'other-table',
          at: DateTime.utc(2026, 3, 6),
        ),
      );
      final flow = _flow(settings: settings);

      final start = await flow.prepareSaved(copyOf());

      expect(start, isA<NotionWriteBackBlocked>());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.rowAwaitsAdoption,
      );
      expect(settings.pending?.pageId, page, reason: '拒了也不能把唯一线索丢掉');
    });

    test('同一个新建事件报两次，只落一条记录', () async {
      // 进度事件与终端事件都带着同一个编号：认两次就是两条互相覆盖的 provenance。
      final settings = _FakeSettings(dataSourceId: table);
      final provenance = _FakeProvenance();
      final ledger = _RecordingLedger()
        ..progress = const [
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            createdPageId: page,
          ),
        ]
        ..outcome = const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 2,
            columnsWritten: 1,
            blocksAppended: 1,
            createdPageId: page,
          ),
        );
      final flow = _flow(
        settings: settings,
        provenance: provenance,
        withLedger: ledger,
      );
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      expect(provenance.recordCalls, 1);
      expect(provenance.recorded, hasLength(1));
      expect(
        (results.last as NotionWriteBackDone).provenance,
        NotionProvenanceFate.recorded,
      );
      expect(settings.pending, isNull);
    });

    test('这篇已经指向另一行时，不去覆盖那个关系', () async {
      final settings = _FakeSettings(dataSourceId: table);
      final provenance = _FakeProvenance(
        record: recordOf(originId: 'other-page'),
      );
      final ledger = _RecordingLedger()
        ..outcome = const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            createdPageId: page,
          ),
        );
      final flow = _flow(
        settings: settings,
        provenance: provenance,
        withLedger: ledger,
      );
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      expect(
        (results.last as NotionWriteBackDone).provenance,
        NotionProvenanceFate.conflicting,
      );
      expect(provenance.recorded, isEmpty, reason: '原来那条关系不许被悄悄改掉');
      expect(settings.pending?.pageId, page);
    });

    test('报价之后稿子又存过一次：一个请求都不发', () async {
      final ledger = _RecordingLedger();
      final flow = _flow(
        withLedger: ledger,
        currentArticle: copyOf(revision: 5),
      );
      final start = await flow.prepareCreate(copyOf(revision: 4));
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.localRevision, 4);

      final results = await flow.writer.create(ask.confirmed()).toList();

      expect(ledger.calls, isEmpty);
      final refused = results.last as NotionWriteBackRefused;
      expect(refused.refusal, NotionWriteBackRefusal.articleChanged);
    });

    test('设备行被删了：说的是关系没了，而不是「稿子又存过一次」', () async {
      final ledger = _RecordingLedger();
      final flow = _flow(withLedger: ledger, articleRowGone: true);
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      expect(ledger.calls, isEmpty);
      expect(
        (results.last as NotionWriteBackRefused).refusal,
        // 读得到、而那一行不在了。说成 `articleChanged` 会把作者支去「重新按一次报价」，
        // 可按不出报价的正是那条已经不存在的记录。
        NotionWriteBackRefusal.copyMoved,
      );
    });

    test('本机库读不出这一行时，说的是设备读不出，不是 Notion 读不出', () async {
      final ledger = _RecordingLedger();
      final flow = _flow(withLedger: ledger, failCurrentArticle: true);
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      expect(ledger.calls, isEmpty);
      final refusal = (results.last as NotionWriteBackRefused).refusal;
      expect(refusal, NotionWriteBackRefusal.deviceUnreadable);
      expect(
        refusal,
        isNot(NotionWriteBackRefusal.remoteUnreadable),
        reason: '那句文案会把作者支去查网络，而坏的是这台设备的库',
      );
    });

    test('重算时设备读不出自己：回到一句 refusal，不是抛出异常', () async {
      // 这张屏幕是在作者手里还拿着的时候被按下的，`onRequote` 又是从 build 里调出去的：
      // 让异常从这里逃出去，屏幕上看到的是一个 widget build error，而不是一句话。
      final flow = _flow(
        currentArticle: copyOf(revision: 4),
        failCurrentArticle: true,
      );
      final start = await flow.prepareCreate(copyOf(revision: 4));
      final ask = (start as NotionWriteBackReady).ask;

      final fresh = await flow.requote(ask);

      // `NotionWriteBackBlocked` 上那个字段叫 `block`（`refusal` 是 `NotionWriteBackRefused`
      // 的）：两条路径把同一个枚举装在两个类型里，名字不一样。上一版我在这里写了
      // `.refusal`，被 analyze 判回——写断言前先读一遍那个类的字段。
      expect(
        (fresh as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.deviceUnreadable,
      );
    });

    test('重新算一次，给出的是新那一份的报价', () async {
      final ledger = _RecordingLedger();
      final flow = _flow(
        withLedger: ledger,
        currentArticle: copyOf(revision: 9, title: '改过的标题'),
      );
      final start = await flow.prepareCreate(copyOf(revision: 4));
      final ask = (start as NotionWriteBackReady).ask;

      final fresh = await flow.requote(ask);

      final ready = fresh as NotionWriteBackReady;
      expect(ready.ask.localRevision, 9);
      expect(ready.ask.content.title, '改过的标题');
      expect(
        ready.ask.account.requests.length,
        ask.account.requests.length,
        reason: '清单是按新那一份重算的，不是把旧的贴个新数字',
      );
    });
  });

  group('新建一行', () {
    test('一份新建的约定走 createArticle，不走 writeArticle', () async {
      final ledger = _RecordingLedger();
      final ask = askOf(intent: NotionWriteIntent.create, remoteParentId: null);
      expect(ask.isCreate, isTrue);
      // 没有页、也没有确认过的父表，都不该拦住新建：这一行本来就是这次请求生出来的。
      expect(ask.parentUnknown, isTrue);
      expect(ask.canWrite, isTrue);

      await NotionArticleWriterImpl(
        ledger: ledger,
      ).create(ask.confirmed()).toList();

      expect(ledger.calls, hasLength(1));
      expect(ledger.calls.single.creates, isTrue);
      expect(ledger.calls.single.dataSourceId, table);
      expect(ledger.calls.single.readerConfirmed, isTrue);
    });

    test('一份更新过的约定不许当新建发出去', () async {
      // 两个动词的第一次请求不是一回事：改行是 PATCH 一个编号，建行是 POST 一张表。
      // 把更新送进新建那一支，作者的表里就会多出一份他以为已经发过的文章。
      final ledger = _RecordingLedger();
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).create(askOf(confirmed: true)).toList();

      expect(ledger.calls, isEmpty);
      final refused = results.single as NotionWriteBackRefused;
      expect(refused.refusal, NotionWriteBackRefusal.notACreate);
    });

    test('一张没有标题列的表不建行', () async {
      final ledger = _RecordingLedger();
      final ask = askOf(
        intent: NotionWriteIntent.create,
        remoteParentId: null,
        columnTypes: const {'Date': 'date', 'Tags': 'multi_select'},
        propertyMap: const NotionPropertyMap(date: 'Date', tags: 'Tags'),
      );

      expect(ask.hasTitleColumn, isFalse);
      expect(ask.canWrite, isFalse);
      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).create(ask.confirmed()).toList();

      expect(ledger.calls, isEmpty);
      expect(
        (results.single as NotionWriteBackRefused).refusal,
        NotionWriteBackRefusal.createNeedsTitle,
      );
    });

    test('标题空着的新建不发货，哪怕表里有标题列', () async {
      // 表有标题列不等于这一行有名字。`NotionWriteContent.carries('title')` 恒真，所以
      // 空标题会一路走到序列化那层抛 ArgumentError——而抛异常在发送端等于「停在第 0 个
      // 请求、原因 unexpectedAnswer」，一句关于 Notion 的谎。所以在碰 ledger 之前就拒。
      final ledger = _RecordingLedger();
      final ask = askOf(
        intent: NotionWriteIntent.create,
        remoteParentId: null,
        title: '   ',
      );

      expect(ask.hasTitleColumn, isTrue);
      expect(ask.canNameNewRow, isFalse);
      expect(ask.canWrite, isFalse);

      final results = await NotionArticleWriterImpl(
        ledger: ledger,
      ).create(ask.confirmed()).toList();

      expect(ledger.calls, isEmpty);
      expect(
        (results.single as NotionWriteBackRefused).refusal,
        NotionWriteBackRefusal.createNeedsTitle,
      );
    });

    test('建好行之后停住，终止事件仍然带着那一行的编号', () async {
      // 这片最要紧的一条：正文没写完，行已经在了。编号丢了，下一次按就是第二行。
      final ledger = _RecordingLedger()
        ..outcome = NotionWriteStopped(
          receipt: const NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            stoppedOn: NotionRequestPlan(
              purpose: NotionRequestPurpose.bodyChunk,
              items: 2,
              firstBlock: 0,
            ),
            cause: NotionWriteCause.unavailable,
            createdPageId: page,
          ),
          failure: const Failure('Notion 此刻连不上。'),
        );

      final results = await NotionArticleWriterImpl(ledger: ledger)
          .create(
            askOf(
              intent: NotionWriteIntent.create,
              remoteParentId: null,
            ).confirmed(),
          )
          .toList();

      final stopped = results.last as NotionWriteBackStopped;
      expect(stopped.receipt.createdPageId, page);
    });

    test('发送端自己抛异常时，已经建好的行也还在收据里', () async {
      final ledger = _RecordingLedger()
        ..progress = const [
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
            createdPageId: page,
          ),
        ]
        ..throws = StateError('半路炸了');

      final results = await NotionArticleWriterImpl(ledger: ledger)
          .create(
            askOf(
              intent: NotionWriteIntent.create,
              remoteParentId: null,
            ).confirmed(),
          )
          .toList();

      final stopped = results.last as NotionWriteBackStopped;
      expect(stopped.receipt.createdPageId, page);
      expect(stopped.receipt.requestsSent, 1);
      expect(stopped.cause, NotionWriteCause.unexpectedAnswer);
    });

    test('批准的副本仍然是新建', () {
      // `confirmed()` 复制一份约定而不是改它——若它顺手把 account 换成 update 的，
      // 屏幕上那句「新建一行」就会在读者按下之后悄悄变成改行。
      final ask = askOf(intent: NotionWriteIntent.create, remoteParentId: null);
      expect(ask.confirmed(sent: 1).isCreate, isTrue);
      expect(ask.confirmed(sent: 1).tableId, ask.tableId);
    });
  });

  group('the entry point', () {
    test('a no-wave slug is never a page id, whatever it looks like', () async {
      final start = await _flow().prepare(
        articleOf(source: ContentSourceId.nowave),
      );
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.originNotNotion,
      );
    });

    test(
      'a Notion page names itself, and the stamp is the page\'s own',
      () async {
        final start = await _flow().prepare(articleOf());
        expect(start, isA<NotionWriteBackReady>());
        final ask = (start as NotionWriteBackReady).ask;
        expect(ask.pageId, page);
        expect(ask.tableId, table);
        expect(ask.remoteEditedAt, DateTime.utc(2026, 3, 1, 10));
        expect(ask.localArticleId, isNull);
        // The body stays alone: this slice sends columns, and says so.
        expect(ask.hasBlockChanges, isFalse);
        expect(ask.canWrite, isTrue);
      },
    );

    test('a copy writes to the page its own record names', () async {
      final copied = recordOf();
      final start = await _flow(record: copied).prepareCopy(copyOf());
      expect(start, isA<NotionWriteBackReady>());
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.pageId, copied.origin.id);
      expect(ask.localArticleId, 'local:aaaa');
      expect(ask.localRevision, 4);
      expect(ask.originRecord, copied);
      // The workspace's stamp (10:00) is newer than the copy's (08:00): the page moved
      // after it was taken, and that is the author's decision, not the app's.
      expect(ask.remoteMovedSinceCopy, isTrue);
      expect(ask.asksToConfirm, isTrue);
    });

    test('a device row that is not a copy has no page to write to', () async {
      final start = await _flow().prepareCopy(copyOf());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.localNotCopy,
      );
    });

    test('a copy of another workspace is not this table\'s article', () async {
      final start = await _flow(
        record: recordOf(namespace: 'notion:another-table'),
      ).prepareCopy(copyOf());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.otherWorkspace,
      );
    });

    test('a copy of a non-Notion origin is not a page either', () async {
      final start = await _flow(
        record: ArticleProvenance(
          localArticleId: 'local:aaaa',
          origin: ArticleRef(source: ContentSourceId.nowave, id: 'some-slug'),
          originNamespace: 'https://nowave.example',
          originTitle: '后端文章',
          copiedAt: DateTime.utc(2026, 3, 1),
          originUpdatedAt: DateTime.utc(2026, 3, 1),
          localRevision: 1,
        ),
      ).prepareCopy(copyOf());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.originNotNotion,
      );
    });

    test(
      'a page that moved out of the configured table stops the write',
      () async {
        final start = await _flow(parent: 'another-table').prepare(articleOf());
        expect(
          (start as NotionWriteBackBlocked).block,
          NotionWriteBackRefusal.pageInAnotherTable,
        );
      },
    );

    test('an empty page takes the body, and the list counts it', () async {
      // Notion's append is the whole write, so a page with no body blocks is the one
      // case where sending this app's paragraphs cannot duplicate anything. The request
      // list has to show that work - a body chunk beside the columns - because the
      // number on the screen is the number the author approved.
      final start = await _flow(record: recordOf()).prepareCopy(copyOf());
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.bodyOmission, isNull);
      expect(ask.writesBody, isTrue);
      expect(ask.existingBodyBlocks, 0);
      expect(
        ask.requests.any(
          (request) => request.purpose == NotionRequestPurpose.bodyChunk,
        ),
        isTrue,
      );
    });

    test('a page that already has paragraphs keeps them, and says so', () async {
      final start = await _flow(
        record: recordOf(),
        childrenJson:
            '{"object":"list","has_more":false,"results":['
            '{"id":"b1","type":"paragraph","paragraph":{}},'
            '{"id":"b2","type":"paragraph","paragraph":{}}]}',
      ).prepareCopy(copyOf());
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.bodyOmission, NotionWriteBodyOmission.pageHasBody);
      expect(ask.writesBody, isFalse);
      expect(ask.existingBodyBlocks, 2);
      expect(ask.asksToConfirm, isTrue);
      // The columns still have somewhere to go: refusing the whole write over the body
      // would punish a tag edit for a limitation of the prose.
      expect(ask.canWrite, isTrue);
      expect(
        ask.requests.any(
          (request) => request.purpose == NotionRequestPurpose.bodyChunk,
        ),
        isFalse,
      );
    });

    test(
      'a page whose blocks could not be read keeps its body untouched',
      () async {
        // The conservative answer, and named as such: "I could not see whether this page
        // has a body" is not the same sentence as "it has one", and appending onto an
        // unseen body is how an article ends up in a page twice.
        final start = await _flow(
          record: recordOf(),
          childrenStatus: 500,
        ).prepareCopy(copyOf());
        final ask = (start as NotionWriteBackReady).ask;
        expect(ask.bodyOmission, NotionWriteBodyOmission.unknown);
        expect(ask.writesBody, isFalse);
        expect(ask.asksToConfirm, isTrue);
        expect(ask.canWrite, isTrue);
      },
    );

    test('a first page that is empty but has_more counts as a body', () async {
      final start = await _flow(
        record: recordOf(),
        childrenJson: '{"object":"list","results":[],"has_more":true}',
      ).prepareCopy(copyOf());
      expect(
        (start as NotionWriteBackReady).ask.bodyOmission,
        NotionWriteBodyOmission.pageHasBody,
      );
    });

    test('a workspace page never sends a body', () async {
      final start = await _flow().prepare(articleOf());
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.bodyOmission, NotionWriteBodyOmission.notAsked);
      expect(ask.writesBody, isFalse);
      expect(ask.existingBodyBlocks, isNull);
    });

    test('the mapper port and the sender agree on one mapping', () {
      // The port exists so the agreement can be *counted* in the presentation layer
      // without importing the mapping. It must not be a second implementation of it:
      // a preview computed from a different mapping than the payload is a price shown
      // to a reader that the workspace then contradicts.
      const mapper = NotionBlockMapperImpl();
      final blocks = bodyOf(3);
      final viaPort = mapper.map(blocks: blocks);
      final direct = notionBlockChildren(blocks: blocks);
      expect(viaPort.children, direct.children);
      expect(viaPort.lossCounts, direct.lossCounts);
      expect(viaPort.richTextUnits, direct.richTextUnits);
    });

    test('正文的形状照的是编辑器那套解析，不是重写一遍', () async {
      // The body write is worth having only if what it sends is what the author sees.
      // This app's dialect has headings, fenced code and lists; a write-back that
      // flattened everything into paragraphs would send a summary of the article
      // instead of the article, and the confirmation screen would happily quote the
      // paragraph count back as the price.
      final start = await _flow(record: recordOf()).prepareCopy(
        copyOf(body: '## 小标题\n\n```dart\nvoid main() {}\n```\n\n- 第一项\n- 第二项'),
      );
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.writesBody, isTrue);
      // Asserted by shape rather than by position: whether two bullets are one list
      // block or two is the parser's business, and a test that reads `blocks[2]` breaks
      // on a reformat that changed nothing about what the write-back does. What must not
      // change is that a fenced block still arrives as code, the bullets as a list, and
      // the heading with its level - a body flattened into paragraphs would send a
      // summary of the article instead of the article.
      final headings = ask.blocks.whereType<ArticleTextBlock>().where(
        (block) => block.kind == ArticleTextKind.heading,
      );
      expect(headings.length, 1);
      expect(headings.single.level, 2);
      expect(
        ask.blocks.whereType<ArticleCodeBlock>().single.code,
        'void main() {}',
      );
      expect(
        ask.blocks.whereType<ArticleListBlock>().fold<int>(
          0,
          (total, block) => total + block.items.length,
        ),
        2,
      );
      expect(
        ask.blocks.whereType<ArticleTextBlock>().where(
          (block) => block.kind == ArticleTextKind.paragraph,
        ),
        isEmpty,
      );
      // The number the author approved is counted in **Notion's** children, not in the
      // editor's blocks: one list of two items becomes two `bulleted_list_item` blocks,
      // so the two numbers differ whenever a body holds a list. Pinned against the mapper itself
      // rather than a literal, because the claim worth keeping is "the screen's number
      // and the payload's number come from one mapping" - and a price quoted in the
      // wrong unit is still a wrong price, whichever way the two get confused.
      final bodyRequest = ask.requests.firstWhere(
        (request) => request.purpose == NotionRequestPurpose.bodyChunk,
      );
      expect(
        ask.account.blocksSent,
        notionBlockChildren(blocks: ask.blocks).children.length,
      );
      expect(bodyRequest.blockCount, ask.account.blocksSent);
    });

    test('一个会降级的正文形状在发送之前就说出来', () async {
      // Notion has three heading levels; the dialect has more. The mapping is the
      // sender's, so the *report* has to come from the same place - an account that
      // lists only the columns would let a fourth-level heading arrive in the page as
      // a third-level one with nobody told.
      final start = await _flow(
        record: recordOf(),
      ).prepareCopy(copyOf(body: '#### 四级标题\n\n正文。'));
      final ask = (start as NotionWriteBackReady).ask;
      final degraded = ask.account.items.where(
        (item) => item.state == NotionAccountItemState.degraded,
      );
      expect(
        degraded.map((item) => item.why),
        contains(NotionAccountWhy.headingLevelClamped),
      );
      expect(
        degraded
            .firstWhere(
              (item) => item.why == NotionAccountWhy.headingLevelClamped,
            )
            .count,
        1,
      );
    });

    test('副本的正文块真的交到了发送端手上', () async {
      // The count on the screen and the list handed to the sender are two different
      // objects, and the bug this pins is the one that costs an author their text:
      // an ask that carries the body for the account and hands an empty list to the
      // ledger. Then every number the reader approved is true of a write that
      // appends nothing.
      final ledger = _RecordingLedger();
      final flow = _flow(record: recordOf(), withLedger: ledger);
      final start = await flow.prepareCopy(
        copyOf(body: '第一段。\n\n第二段。\n\n第三段。'),
      );
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.blocks.length, 3);
      await for (final _ in NotionArticleWriterImpl(
        ledger: ledger,
      ).write(ask.confirmed())) {}
      expect(ledger.calls.single.bodyBlocks, 3);
      expect(ledger.calls.single.readerConfirmed, isTrue);
    });

    test('正文为空时清单里没有一个正文请求', () async {
      // The omission is not only a UI sentence: an empty body must not add a chunk that
      // appends nothing, because the request count on the screen is the number the
      // author approved and a phantom request makes that number a lie.
      final start = await _flow(
        record: recordOf(),
      ).prepareCopy(copyOf(body: ''));
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.writesBody, isFalse);
      expect(ask.account.blocksSent, 0);
      expect(
        ask.requests.any(
          (request) => request.purpose == NotionRequestPurpose.bodyChunk,
        ),
        isFalse,
      );
    });

    test('a table nobody chose is said rather than guessed', () async {
      final start = await _flow(dataSourceId: null).prepare(articleOf());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.tableUnknown,
      );
    });

    test(
      'an unreadable page sends nothing, and says it read nothing',
      () async {
        final start = await _flow(pageStatus: 404).prepare(articleOf());
        expect(
          (start as NotionWriteBackBlocked).block,
          NotionWriteBackRefusal.remoteUnreadable,
        );
        expect(start.failure?.code, 'notion.write_back.preflight');
      },
    );

    test('新建一行不去读任何一页，也不问父表', () async {
      // 这一条钉的是「readPage('')」那个坑：新建没有页可读，`POST /v1/pages` 的地址是
      // 表。真去读一页只会拿回一个 400，然后屏幕报「写回之前读不到那一页」——
      // 一句关于从未存在的那一页的谎。
      final requests = <String>[];
      final start = await _flow(requests: requests).prepareCreate(copyOf());

      expect(start, isA<NotionWriteBackReady>());
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.isCreate, isTrue);
      expect(ask.pageId, isEmpty);
      expect(ask.tableId, table);
      expect(
        requests.where((call) => call.contains('/v1/pages')),
        isEmpty,
        reason: '新建只读列，不读页',
      );
      expect(requests, contains('GET /v1/data_sources/$_table'));
    });

    test('副本的正文跟着新建一起走', () async {
      final start = await _flow().prepareCreate(copyOf(body: '第一段。\n\n第二段。'));
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.blocks, hasLength(2));
      expect(ask.account.blocksSent, 2);
      // 一张还不存在的页没有正文可撞，所以这片不该有任何「正文留在原处」的省略。
      expect(ask.bodyOmission, isNull);
      expect(ask.bodyLeftOnServer, isFalse);
      expect(ask.writesBody, isTrue);
    });

    test('没有选表时说不新建，而不是新建到猜的表里', () async {
      final start = await _flow(dataSourceId: null).prepareCreate(copyOf());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.tableUnknown,
      );
    });

    test('一张没有标题列的表被 entry point 挡住', () async {
      final start = await _flow(withTitleColumn: false).prepareCreate(copyOf());
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.createNeedsTitle,
      );
    });

    test('新建真的走 POST /v1/pages，正文随后落到那一新行', () async {
      // 端到端的一条：真的 ledger、真的 NotionClient、真的 properties 序列化。上面那些
      // 断言用的是记账 ledger，所以「请求到底长什么样」只有 ledger 自己的单元测看过——
      // 而这片最要紧的事实正是**编号从回答里回来，后面的正文块改用那个编号**。
      final requests = <String>[];
      final flow = _flow(realLedger: true, requests: requests);
      final start = await flow.prepareCreate(copyOf(body: '第一段。\n\n第二段。'));
      final ask = (start as NotionWriteBackReady).ask;

      final results = await flow.writer.create(ask.confirmed()).toList();

      final terminal = results.last as NotionWriteBackDone;
      expect(terminal.receipt.createdPageId, _pageId);
      expect(terminal.receipt.blocksAppended, 2);
      // 顺序就是这片的全部论点：先 POST 出一行，再把正文追加到**回答里那个编号**上。
      // 只挑写的那两次，因为 `requests` 里还留着入口读列与读页的 GET。写成三条逐个比，
      // 而不是把一个列表字面量塞进 `expect(` 的实参里：那是本地格式化器与 CI 的 dart_style
      // 意见相左的形状（第十三片记下了）。
      final writes = requests
          .where((call) => call == 'POST /v1/pages' || call.startsWith('PATCH'))
          .toList();
      expect(writes.length, 2, reason: '一次新建 = 一行 + 一批正文，不多不少');
      expect(writes.first, 'POST /v1/pages');
      expect(
        writes.last,
        'PATCH /v1/blocks/$_pageId/children',
        reason: '正文的目的地是回答里那个编号，而不是那份约定手里空着的 pageId',
      );
      expect(
        requests.any((call) => call == 'PATCH /v1/pages/$_pageId'),
        isFalse,
        reason: '新建不许顺手改动一页',
      );
      // 第十四片给这条端到端添的事实：收据里出现编号之后，设备**真的去读那一页**把时间戳拿回来
      // 再记账，而不是拿这台设备的钟编一个。钉的是「记了」与「记之前读了页」两件事——
      // 至于记账与正文 PATCH 谁先落地，代码不保证：事件流是异步投递的，ledger 交出进度收据后
      // 立刻发下一个请求，CI 的运行顺序就是 POST → PATCH → GET(记时间戳) → 记入设备。
      // 真正的硬顺序只在本地两次写之间（清单在前、记录在后），那条在上面的用例里钉。
      final posted = requests.indexOf('POST /v1/pages');
      final stamped = requests.indexOf('GET /v1/pages/$_pageId');
      expect(posted, greaterThan(-1));
      expect(stamped, greaterThan(posted), reason: '编号只能从新建的回答里回来');
    });

    test('空标题的稿子在入口就被挡住', () async {
      final start = await _flow().prepareCreate(copyOf(title: '   '));
      expect(
        (start as NotionWriteBackBlocked).block,
        NotionWriteBackRefusal.createNeedsTitle,
      );
    });

    test('没有记录的稿子走新建，有记录的走改动', () async {
      final creating = _flow(record: null).prepareSaved(copyOf());
      final updating = _flow(record: recordOf()).prepareSaved(copyOf());

      final createdAsk = (await creating as NotionWriteBackReady).ask;
      final updatedAsk = (await updating as NotionWriteBackReady).ask;
      expect(createdAsk.isCreate, isTrue);
      expect(updatedAsk.isCreate, isFalse);
      expect(updatedAsk.pageId, page);
    });

    test('建好的行被记成这一稿的来处，时间用 Notion 说的那个', () async {
      // 记下来的编号是「下一次别再新建」的唯一凭据，而 `originUpdatedAt` 是日后刷新
      // 要比的数——所以它必须是页上那个戳，不是这台设备写记录那一刻的钟。
      final recorded = <ArticleProvenance>[];
      final flow = _flow(recorded: recorded);
      final start = await flow.prepareCreate(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      await flow.rememberCreatedRow(ask, page);

      expect(recorded, hasLength(1));
      final row = recorded.single;
      expect(row.localArticleId, 'local:aaaa');
      expect(row.origin.id, page);
      expect(row.origin.source, ContentSourceId.notion);
      expect(row.originNamespace, 'notion:$table');
      expect(row.originUpdatedAt, DateTime.utc(2026, 3, 1, 10));
      expect(row.localRevision, 4);
    });

    test('设备上没有那一行时不写记录', () async {
      // 一条指向不存在的路径的来处记录，比没有记录更糟：它让下一次按「新建」看起来
      // 像改行。工作区里读来的文章（没有 localArticleId）就属于这种。
      final recorded = <ArticleProvenance>[];
      final flow = _flow(recorded: recorded);
      final start = await flow.prepare(articleOf());
      final ask = (start as NotionWriteBackReady).ask;
      expect(ask.localArticleId, isNull);

      await flow.rememberCreatedRow(ask, page);

      expect(recorded, isEmpty);
    });
  });

  group('作者的日期与表里的日期栏', () {
    // 第五片到第十一片把日期栏**钉死为不写**，理由是「这个应用没有创作日期」——
    // 那时是真的：`LocalArticle` 只有 `updatedAt`，而它是设备时钟盖的章。
    // v26 起了 `authored_at` 之后那句话不再成立，于是这一组把三件事分开钉住：
    // 有日期就写、没日期才说跳过、表里没这列就什么都不宣布。
    // 前两条是屏幕上的一句话与线上那段 JSON 的一致性，第三条是「不许描述读者
    // 找不到的问题」——一条断言都替代不了另一条。
    final authored = DateTime.utc(2024, 3, 1, 6, 30);

    test('记下过创作日期的那一篇，日期栏不再被说成跳过', () async {
      final start = await _flow(record: recordOf()).prepareCopy(
        copyOf(authoredAt: authored),
      );
      final ask = (start as NotionWriteBackReady).ask;

      expect(ask.content.date, authored);
      expect(
        ask.dateColumnSkipped,
        isFalse,
        reason: '载荷正在写那一栏，屏幕不能说它保持不变',
      );
      final target = ask.plan.targets.where((t) => t.field == 'date').single;
      expect(target.name, 'Date');
      // 屏幕上的那份账也要数到它：一个不在账上的栏位就是作者没批准过的写入。
      expect(ask.account.itemsFor('date'), isNotEmpty);
    });

    test('没有创作日期时，跳过还是那句真话', () async {
      final start = await _flow(record: recordOf()).prepareCopy(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      expect(
        ask.content.date,
        isNull,
        reason: 'updatedAt（3 月 5 日）不能顶进作者的日期槽',
      );
      expect(ask.dateColumnSkipped, isTrue);
      expect(ask.plan.targets.where((t) => t.field == 'date'), isEmpty);
    });

    test('表里根本没有日期列时，一个字都不宣布', () async {
      final start = await _flow(
        record: recordOf(),
        withDateColumn: false,
      ).prepareCopy(copyOf(authoredAt: authored));
      final ask = (start as NotionWriteBackReady).ask;

      // 有日期、没列：既不是「跳过」（那是一句关于一列不存在的话），也不该写。
      expect(ask.content.date, authored);
      expect(ask.dateColumnSkipped, isFalse);
      expect(ask.plan.targets.where((t) => t.field == 'date'), isEmpty);
    });

    test('新建的那一行带着作者的那一天', () async {
      final start = await _flow().prepareCreate(copyOf(authoredAt: authored));
      final ask = (start as NotionWriteBackReady).ask;

      expect(ask.content.date, authored);
      expect(ask.dateColumnSkipped, isFalse);
      expect(
        ask.plan.targets.where((t) => t.field == 'date').single.name,
        'Date',
      );
    });

    test('那一天真的进了发出去的 PATCH', () async {
      // 上面四条都在问「计划怎么说」。这条问线上那段 JSON——因为这一片的失败形状
      // 是「界面列了发布日期、载荷里没有」，而那一格只有 MockClient 看得见。
      final bodies = <String>[];
      final flow = _flow(
        record: recordOf(),
        realLedger: true,
        bodies: bodies,
      );
      final start = await flow.prepareCopy(copyOf(authoredAt: authored));
      final ask = (start as NotionWriteBackReady).ask;

      await flow.writer.write(ask.confirmed()).toList();

      final dated = bodies.where(
        (b) => b.contains('"Date":{"date":{"start":"2024-03-01"}}'),
      );

      expect(dated, isNotEmpty, reason: '时刻（6:30）不进表，表里只有一天');
    });

    test('没日期的那一篇，发出去的载荷里也没有日期', () async {
      final bodies = <String>[];
      final flow = _flow(
        record: recordOf(),
        realLedger: true,
        bodies: bodies,
      );
      final start = await flow.prepareCopy(copyOf());
      final ask = (start as NotionWriteBackReady).ask;

      await flow.writer.write(ask.confirmed()).toList();

      expect(bodies.any((b) => b.contains('"Date"')), isFalse);
    });
  });
}

const _table = '01331af0-b39c-4c76-991c-a2d67804c5ca';
const _pageId = '425315cb-0ec8-80f7-96a6-ee5136b92d72';

/// The same table, page and children, answered from a stub: one flow object to test.
///
/// The client is built first and handed to *both* halves - the flow's pre-flight reads and
/// the ledger the writer drives - because the point of `realLedger` is to send a write
/// through the transport the app actually uses. With the recording ledger alone, the shape
/// of `POST /v1/pages` (parent type, body keys, and what the app does with an answer that
/// has no id in it) would only ever be read back from the ledger's own unit test.
NotionWriteBackFlow _flow({
  ArticleProvenance? record,
  String? dataSourceId = _table,
  String? parent = _table,
  String? parentJson,
  bool withDateColumn = true,
  // 一张没有标题列的表只能在这里造：`plan.titleColumn` 是从 Notion 回来的列形状读的，
  // 而新建一片最要紧的拒绝正是「这行建出来没有名字」。
  bool withTitleColumn = true,
  int pageStatus = 200,
  _RecordingLedger? withLedger,
  String? childrenJson,
  int childrenStatus = 200,
  // null 让 `POST /v1/pages` 回一个 400：那一支也要能被拒绝，不然「建不成」这条路径
  // 在这个文件里从来没被走过。
  String? createdPageId = _pageId,
  List<String>? requests,
  List<ArticleProvenance>? recorded,
  bool realLedger = false,
  // 第十四片：待认清单与「设备上当前的那一行」都得被测试握住，所以两个 fake 也开成参数——
  // 「暂存写过几次」「record 到底落没落盘」要拿对象本身来问，而不是再造一个。
  _FakeSettings? settings,
  _FakeProvenance? provenance,
  LocalArticle? currentArticle,
  // 「本机库自己读不出来」与「读得到、而那一行不在了」是两句不同的话：前者是设备的库坏了，
  // 后者是作者删了稿子。两条都要能被注入，界面上才可能出现不同的拒绝。
  bool failCurrentArticle = false,
  bool articleRowGone = false,
  // 第十五片要看的是「真正发出去的那段 JSON 里有没有日期栏」，所以请求体也要留一份。
  List<String>? bodies,
}) {
  final client = NotionClient(
    baseUrl: Uri.parse('https://api.notion.com'),
    readToken: () async => 'token',
    httpClient: MockClient((request) async {
      requests?.add('${request.method} ${request.url.path}');
      bodies?.add(request.body);
      // A create is addressed to the table and answered with the row it made, so it needs
      // its own branch ahead of the page branch: `POST /v1/pages` has no id in its path,
      // and letting it fall through to the data-source answer would hand this app a
      // `data_source` object where a page is expected - which is a fixture's mistake that
      // looks exactly like a code bug, the most expensive kind in a file like this.
      if (request.method == 'POST' && request.url.path == '/v1/pages') {
        return http.Response(
          createdPageId == null
              ? '{"object":"error","code":"validation_error"}'
              : '{"object":"page","id":"$createdPageId",'
                    '"parent":{"type":"data_source_id","data_source_id":"$_table"},'
                    '"last_edited_time":"2026-03-06T08:00:00.000Z"}',
          createdPageId == null ? 400 : 200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/children')) {
        if (childrenStatus != 200) {
          return http.Response('{"error":"gone"}', childrenStatus);
        }
        return http.Response(
          childrenJson ?? '{"object":"list","results":[],"has_more":false}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.startsWith('/v1/pages/')) {
        if (pageStatus != 200) {
          return http.Response('{"error":"gone"}', pageStatus);
        }
        // `parentJson` lets a test hand back a parent shape this app has never been
        // told to read; `parent` writes the ordinary data-source answer.
        final rawParent =
            parentJson ??
            (parent == null
                ? ''
                : ',"parent":{"type":"data_source_id","data_source_id":"$parent"}');
        return http.Response(
          '{"object":"page","id":"$_pageId"$rawParent,'
          '"last_edited_time":"2026-03-01T10:00:00.000Z"}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      final dateColumn = withDateColumn
          ? '"Date":{"type":"date","date":{}},'
          : '';
      final titleColumn = withTitleColumn
          ? '"Page":{"type":"title","title":{}},'
          : '';
      return http.Response(
        '{"object":"data_source","id":"$_table","properties":{'
        '$titleColumn'
        '$dateColumn'
        '"Tags":{"type":"multi_select","multi_select":{"options":'
        '[{"name":"其他"},{"name":"散文"}]}},'
        '"Excerpt":{"type":"rich_text","rich_text":{}}}}',
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  final ledger =
      withLedger ??
      (realLedger
          ? NotionWriteRepositoryImpl(client: client)
          : _RecordingLedger());
  // 三条注入路：没有读者（跳过检查并记一句）、读者抛（deviceUnreadable）、读者答 null
  // （那一行没了 = copyMoved）。取一份局部值再闭包读它：闭包里读参数上的可空字段，Dart 不认
  // 外层的判空（第十三片 CI 报过同一类）。
  final priced = currentArticle;
  final Future<LocalArticle?> Function(String id)? reader;
  if (failCurrentArticle) {
    reader = (String id) async =>
        throw const Failure('设备读不出这一行', code: 'sqlite.busy');
  } else if (articleRowGone) {
    reader = (String id) async => null;
  } else if (priced != null) {
    reader = (String id) async => id == priced.id ? priced : null;
  } else {
    reader = null;
  }
  return NotionWriteBackFlow(
    settings: settings ?? _FakeSettings(dataSourceId: dataSourceId),
    provenance:
        provenance ?? _FakeProvenance(record: record, recorded: recorded),
    currentArticle: reader,
    writer: NotionArticleWriterImpl(ledger: ledger),
    blockMapper: const NotionBlockMapperImpl(),
    client: client,
  );
}

class _Call {
  _Call({
    required this.readerConfirmed,
    required this.alreadySent,
    this.bodyBlocks = 0,
    this.creates = false,
    this.dataSourceId = '',
  });
  final bool readerConfirmed;
  final int alreadySent;

  /// 这一次是不是新建一行。两个动词走同一份清单，所以「清单对、动词错」是这个切片最容易犯的
  /// 错——把它记下来，测试才能说「没有把一份新建的约定送去改行」。
  final bool creates;

  /// 新建时拿到的表编号：`POST /v1/pages` 的地址就是它，空着等于发不出去。
  final String dataSourceId;

  /// 交给发送端的正文块数。记这一个数字是为了钉住本片最容易悄悄退回去的地方：清单上写着
  /// 三个正文块、真正的调用却拿到空列表——那时读者批准的是一份屏幕与线上不一致的约定。
  final int bodyBlocks;
}

/// The tenth slice's sender, recording only what this slice has to prove: that a
/// refused ask never reaches it, and that a confirmed one arrives confirmed.
class _RecordingLedger implements NotionWriteRepository {
  final List<_Call> calls = [];
  List<NotionWriteReceipt> progress = const [];
  NotionWriteOutcome? outcome;

  /// Set to make the sender throw after the progress receipts are delivered: the
  /// case a write-back's own reporting has to survive.
  Object? throws;

  @override
  Future<NotionWriteOutcome> writeArticle({
    required String pageId,
    required NotionWriteContent content,
    required NotionWritePlan plan,
    required NotionWriteAccount account,
    required bool readerConfirmed,
    List<ArticleBlock> blocks = const [],
    String? webBaseUrl,
    int alreadySent = 0,
    void Function(NotionWriteReceipt progress)? onProgress,
  }) async {
    calls.add(
      _Call(
        readerConfirmed: readerConfirmed,
        alreadySent: alreadySent,
        bodyBlocks: blocks.length,
      ),
    );
    return _answer(onProgress);
  }

  @override
  Future<NotionWriteOutcome> createArticle({
    required String dataSourceId,
    required NotionWriteContent content,
    required NotionWritePlan plan,
    required NotionWriteAccount account,
    required bool readerConfirmed,
    List<ArticleBlock> blocks = const [],
    String? webBaseUrl,
    void Function(NotionWriteReceipt progress)? onProgress,
  }) async {
    calls.add(
      _Call(
        readerConfirmed: readerConfirmed,
        alreadySent: 0,
        bodyBlocks: blocks.length,
        creates: true,
        dataSourceId: dataSourceId,
      ),
    );
    // No resume: the fake asserts it by refusing to accept an `alreadySent` at all, which
    // is the port's shape rather than this fake's invention.
    return _answer(onProgress);
  }

  /// The answer both verbs give: the recorded progress receipts, then [outcome].
  ///
  /// One method because the two verbs differ in what the *caller* passed and not in what
  /// this fake replays - and a fake that delivered progress twice would be a fake whose
  /// resume tests prove nothing about the count the screen stored.
  NotionWriteOutcome _answer(
    void Function(NotionWriteReceipt progress)? onProgress,
  ) {
    for (final receipt in progress) {
      onProgress?.call(receipt);
    }
    final thrown = throws;
    if (thrown != null) throw thrown;
    return outcome ??
        const NotionWriteCompleted(
          NotionWriteReceipt(
            requestsSent: 1,
            columnsWritten: 1,
            blocksAppended: 0,
          ),
        );
  }
}

class _FakeSettings implements NotionSourceSettings {
  _FakeSettings({
    this.dataSourceId,
    this.pending,
    this.failPending = false,
    this.onPendingWrite,
  });
  final String? dataSourceId;

  /// 已经建出来、但设备还没记下的那一行（第十四片的待认清单）。
  NotionPendingCreatedRow? pending;

  /// 让暂存本身失败：那是一条「远端有行、设备连备忘都写不下」的路径。
  final bool failPending;

  /// 用来钉「先写暂存、再写记录」这个顺序的观察者。
  final void Function()? onPendingWrite;
  int pendingWrites = 0;
  int pendingClears = 0;

  @override
  Future<NotionPendingCreatedRow?> readPendingCreatedRow(
    String localArticleId,
  ) async {
    // 取一份局部值再比，而不是 `pending!`：字段随时可能被别处改写，而这条 `=>` 的 ternary
    // 形状正是本地格式化器与 CI 的 dart_style 意见相左的那一类（第十三片）。
    final stored = pending;
    return stored != null && stored.localArticleId == localArticleId
        ? stored
        : null;
  }

  @override
  Future<void> writePendingCreatedRow(NotionPendingCreatedRow row) async {
    pendingWrites++;
    onPendingWrite?.call();
    if (failPending) throw const Failure('存不下', code: 'sqlite.busy');
    pending = row;
  }

  @override
  Future<void> clearPendingCreatedRow(String localArticleId) async {
    pendingClears++;
    final stored = pending;
    if (stored != null && stored.localArticleId == localArticleId) {
      pending = null;
    }
  }

  @override
  AppDatabase get database => throw UnsupportedError('not needed');

  @override
  Future<String?> readDataSourceId() async => dataSourceId;

  @override
  Future<Map<String, String>> readPropertyMap() async => const {
    'date': 'Date',
    'tags': 'Tags',
    'summary': 'Excerpt',
  };

  @override
  Future<void> clearDataSourceId() async {}

  @override
  Future<void> clearPropertyMap() async {}

  @override
  Future<void> writeDataSourceId(String dataSourceId) async {}

  @override
  Future<void> writePropertyMap(Map<String, String> propertyMap) async {}
}

class _FakeProvenance implements ArticleProvenanceStore {
  _FakeProvenance({
    ArticleProvenance? record,
    List<ArticleProvenance>? recorded,
    this.failRecord = false,
    this.onRecord,
  }) : found = record,
       recorded = recorded ?? [];
  final ArticleProvenance? found;

  /// 一次 `record` 都不许真的写进去（用来演「远端成了、设备写不下」）。
  final bool failRecord;

  /// 与 [_FakeSettings.onPendingWrite] 配对：两次写谁的在前，是这套恢复机制的全部根据。
  final void Function()? onRecord;
  int recordCalls = 0;

  /// 写进来的记录，按写入顺序。新建一片要把页编号还记回设备上，所以「记了没有」
  /// 与「记了什么」都是这片要钉的东西。
  final List<ArticleProvenance> recorded;

  @override
  Future<ArticleProvenance?> copyRecordOfLocalArticle(
    String localArticleId,
  ) async =>
      found == null || found!.localArticleId != localArticleId ? null : found;

  @override
  Future<ArticleProvenance?> copyRecordOf({
    required ArticleRef origin,
    required String originNamespace,
  }) async => found;

  @override
  Future<void> record(ArticleProvenance provenance) async {
    recordCalls++;
    onRecord?.call();
    if (failRecord) throw const Failure('记不下', code: 'sqlite.full');
    recorded.add(provenance);
  }
}
