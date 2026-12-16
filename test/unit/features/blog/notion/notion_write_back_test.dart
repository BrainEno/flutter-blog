import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/notion/notion_article_writer_impl.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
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
    List<ArticleBlock> blocks = const [],
    NotionWriteBodyOmission? bodyOmission,
    int? existingBodyBlocks,
  }) {
    final value = content();
    final plan = planNotionArticleWrite(
      content: value,
      columnTypes: tableTypes,
      columnOptions: const {
        'Tags': {'其他', '散文'},
      },
      map: const NotionPropertyMap(
        date: 'Date',
        tags: 'Tags',
        summary: 'Excerpt',
      ),
    );
    return NotionWriteAsk(
      content: value,
      plan: plan,
      account: NotionWriteAccount.from(
        content: value,
        plan: plan,
        blocks: blocks,
        body: blocks.isEmpty ? null : notionBlockChildren(blocks: blocks),
        intent: NotionWriteIntent.update,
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

  LocalArticle copyOf({int revision = 4, String body = '正文'}) => LocalArticle(
    id: 'local:aaaa',
    title: '下一轮',
    body: body,
    summary: '作者写的摘要',
    tags: const ['散文'],
    createdAt: DateTime.utc(2026, 3, 1),
    updatedAt: DateTime.utc(2026, 3, 5),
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
  });
}

const _table = '01331af0-b39c-4c76-991c-a2d67804c5ca';
const _pageId = '425315cb-0ec8-80f7-96a6-ee5136b92d72';

/// A flow over a stub of the API: one answer for the page, one for the table.
NotionWriteBackFlow _flow({
  ArticleProvenance? record,
  String? dataSourceId = _table,
  String? parent = _table,
  String? parentJson,
  bool withDateColumn = true,
  int pageStatus = 200,
  _RecordingLedger? withLedger,
  String? childrenJson,
  int childrenStatus = 200,
}) {
  final ledger = withLedger ?? _RecordingLedger();
  return NotionWriteBackFlow(
    settings: _FakeSettings(dataSourceId: dataSourceId),
    provenance: _FakeProvenance(record: record),
    writer: NotionArticleWriterImpl(ledger: ledger),
    blockMapper: const NotionBlockMapperImpl(),
    client: NotionClient(
      baseUrl: Uri.parse('https://api.notion.com'),
      readToken: () async => 'token',
      httpClient: MockClient((request) async {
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
        return http.Response(
          '{"object":"data_source","id":"$_table","properties":{'
          '"Page":{"type":"title","title":{}},'
          '$dateColumn'
          '"Tags":{"type":"multi_select","multi_select":{"options":'
          '[{"name":"其他"},{"name":"散文"}]}},'
          '"Excerpt":{"type":"rich_text","rich_text":{}}}}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    ),
  );
}

class _Call {
  _Call({
    required this.readerConfirmed,
    required this.alreadySent,
    this.bodyBlocks = 0,
  });
  final bool readerConfirmed;
  final int alreadySent;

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
  _FakeSettings({this.dataSourceId});
  final String? dataSourceId;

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
  _FakeProvenance({ArticleProvenance? record}) : found = record;
  final ArticleProvenance? found;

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
  Future<void> record(ArticleProvenance provenance) async {}
}
