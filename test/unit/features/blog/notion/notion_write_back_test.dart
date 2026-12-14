import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/notion/notion_article_writer_impl.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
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
    String? remoteParentId,
    bool confirmed = false,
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
        intent: NotionWriteIntent.update,
      ),
      pageId: pageId,
      tableId: tableId,
      originRecord: record,
      localArticleId: record?.localArticleId,
      localRevision: localRevision,
      remoteEditedAt: remoteEditedAt,
      remoteParentId: remoteParentId,
      readerConfirmed: confirmed,
    );
  }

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

  LocalArticle copyOf({int revision = 4}) => LocalArticle(
    id: 'local:aaaa',
    title: '下一轮',
    body: '正文',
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
  int pageStatus = 200,
}) {
  final ledger = _RecordingLedger();
  return NotionWriteBackFlow(
    settings: _FakeSettings(dataSourceId: dataSourceId),
    provenance: _FakeProvenance(record: record),
    writer: NotionArticleWriterImpl(ledger: ledger),
    client: NotionClient(
      baseUrl: Uri.parse('https://api.notion.com'),
      readToken: () async => 'token',
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/v1/pages/')) {
          if (pageStatus != 200) {
            return http.Response('{"error":"gone"}', pageStatus);
          }
          final parentJson = parent == null
              ? ''
              : ',"parent":{"type":"data_source_id","data_source_id":"$parent"}';
          return http.Response(
            '{"object":"page","id":"$_pageId"$parentJson,'
            '"last_edited_time":"2026-03-01T10:00:00.000Z"}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          '{"object":"data_source","id":"$_table","properties":{'
          '"Page":{"type":"title","title":{}},'
          '"Date":{"type":"date","date":{}},'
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
  _Call({required this.readerConfirmed, required this.alreadySent});
  final bool readerConfirmed;
  final int alreadySent;
}

/// The tenth slice's sender, recording only what this slice has to prove: that a
/// refused ask never reaches it, and that a confirmed one arrives confirmed.
class _RecordingLedger implements NotionWriteRepository {
  final List<_Call> calls = [];
  List<NotionWriteReceipt> progress = const [];
  NotionWriteOutcome? outcome;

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
      _Call(readerConfirmed: readerConfirmed, alreadySent: alreadySent),
    );
    for (final receipt in progress) {
      onProgress?.call(receipt);
    }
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
