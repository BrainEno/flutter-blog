import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/data/notion/notion_write_repository_impl.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/notion/notion_write_receipt.dart';
import 'package:flutter_test/flutter_test.dart';

/// The sender, checked against the quote it is supposed to honour.
///
/// The account's claim is that the list a reader approves *is* the list the sender
/// walks. Everything here tests that claim from the sender's side, with a client that
/// records what it was asked to do:
///
/// * the requests made are the account's, in the account's order, with the account's
///   split - and no others;
/// * a stop keeps an honest count, so [NotionWriteAccount.remainingAfter] can be
///   resumed at a whole batch rather than at a guess;
/// * nothing at all goes out when the account, the intent or the reader's answer says
///   it should not;
/// * a payload that cannot honour the list is caught before the request, because the
///   400 Notion would answer with does not say which of the app's paragraphs arrived.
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
  const content = NotionWriteContent(
    title: '一首诗',
    slug: 'yi-shou',
    summary: '关于春天',
    tags: ['诗歌'],
  );

  ArticleTextBlock paragraph(String text) => ArticleTextBlock(
    id: text,
    kind: ArticleTextKind.paragraph,
    text: text,
    runs: [ArticleInlineRun(text: text)],
  );

  List<ArticleBlock> paragraphs(int count) => [
    for (var i = 0; i < count; i++) paragraph('第 ${i + 1} 段'),
  ];

  NotionWriteAccount accountOf({
    required List<ArticleBlock> blocks,
    NotionWriteIntent intent = NotionWriteIntent.update,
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
      intent: intent,
    );
  }

  NotionWritePlan planOf() => planNotionArticleWrite(
    content: content,
    columnTypes: table,
    columnOptions: options,
    map: map,
  );

  late _FakeClient client;
  late NotionWriteRepositoryImpl repository;

  setUp(() {
    client = _FakeClient();
    repository = NotionWriteRepositoryImpl(client: client);
  });

  /// Runs the write with this file's fixtures.
  Future<NotionWriteOutcome> write({
    required NotionWriteAccount account,
    List<ArticleBlock>? blocks,
    bool confirmed = true,
    int alreadySent = 0,
    void Function(NotionWriteReceipt)? onProgress,
  }) => repository.writeArticle(
    pageId: 'page-1',
    content: content,
    plan: planOf(),
    account: account,
    readerConfirmed: confirmed,
    blocks: blocks ?? const [],
    alreadySent: alreadySent,
    onProgress: onProgress,
  );

  group('the requests it makes', () {
    test('is one properties request for a bodyless article', () async {
      final account = accountOf(blocks: const []);
      final outcome = await write(account: account);

      expect(outcome.isComplete, isTrue);
      expect(
        client.calls,
        ['properties:4'],
        reason: 'title, slug, summary and tags all have a column here',
      );
      expect(outcome.receipt.columnsWritten, 4);
      expect(outcome.receipt.blocksAppended, 0);
    });

    test('walks the account in its order: columns first, then the body', () async {
      final blocks = paragraphs(3);
      final account = accountOf(blocks: blocks);
      // The blocks are handed to the write as well as to the account: a sender given
      // the quote for a body and no body of its own stops at the mismatch, which is
      // a different test further down.
      final outcome = await write(account: account, blocks: blocks);

      expect(client.calls, ['properties:4', 'children:3']);
      expect(outcome.receipt.requestsSent, 2);
      expect(outcome.receipt.blocksAppended, 3);
    });

    test(
      'cuts the body where the account said, and not anywhere else',
      () async {
        final limit = AppLimits.notionBlockChildrenPerRequest;
        final blocks = paragraphs(limit * 2 + 30);
        final account = accountOf(blocks: blocks);

        expect(account.bodyChunks.map((c) => c.items), [limit, limit, 30]);
        final outcome = await write(account: account, blocks: blocks);

        expect(client.calls, [
          'properties:4',
          'children:$limit',
          'children:$limit',
          'children:30',
        ]);
        expect(outcome.receipt.blocksAppended, limit * 2 + 30);
        expect(outcome.remainingIn(account), isEmpty);
      },
    );

    test('sends the blocks the chunk named, in order', () async {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final blocks = paragraphs(limit + 2);
      final account = accountOf(blocks: blocks);

      await write(account: account, blocks: blocks);

      final second = client.appended[1];
      expect(second, hasLength(2));
      // The resume point is a block index, so the second batch has to start at the
      // block the first one stopped after - off by one here is one paragraph lost or
      // one paragraph twice.
      expect(_textOf(second.first), '第 ${limit + 1} 段');
      expect(_textOf(second.last), '第 ${limit + 2} 段');
    });
  });

  group('stopping', () {
    test('keeps the count of what got through', () async {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final blocks = paragraphs(limit + 5);
      final account = accountOf(blocks: blocks);
      client.failChildrenOn = 2;
      client.thrown = const NotionApiException(
        code: NotionApiException.codeRateLimited,
        message: 'Notion 的请求额度暂时用尽，请稍后再试',
        kind: FailureKind.server,
        notionCode: 'rate_limited',
      );

      final outcome = await write(account: account, blocks: blocks);
      final stopped = outcome as NotionWriteStopped;

      expect(stopped.receipt.requestsSent, 2);
      expect(stopped.receipt.columnsWritten, 4);
      expect(stopped.receipt.blocksAppended, limit);
      expect(stopped.receipt.stoppedOn, account.requests[2]);
      expect(stopped.receipt.cause, NotionWriteCause.quotaSpent);
      expect(stopped.failure.code, 'notion.rate_limited:rate_limited');
      // The list the reader is offered next is exactly the batch that was refused.
      expect(outcome.remainingIn(account).map((r) => r.items), [5]);
    });

    test(
      'a write that stopped offers the failed batch, not the finished ones',
      () async {
        final blocks = paragraphs(AppLimits.notionBlockChildrenPerRequest + 5);
        final account = accountOf(blocks: blocks);
        client.failChildrenOn = 2;
        client.thrown = const NotionApiException(
          code: NotionApiException.codeBadRequest,
          message: 'Notion 拒绝了这次写入',
          kind: FailureKind.validation,
          notionCode: 'validation_error',
        );

        final outcome = await write(account: account, blocks: blocks);

        expect(outcome.receipt.cause, NotionWriteCause.shapeRefused);
        // A refused shape was *rejected*: sending that batch again is the right next
        // step. A 500 is the opposite case, tested below.
        expect(outcome.receipt.cause!.requestWasDefinitelyRejected, isTrue);
      },
    );

    test('an answer that never came is not counted as rejected', () async {
      final blocks = paragraphs(2);
      final account = accountOf(blocks: blocks);
      client.failChildrenOn = 1;
      client.thrown = const NotionApiException(
        code: NotionApiException.codeServerError,
        message: 'Notion 服务暂时不可用，请稍后重试',
        kind: FailureKind.server,
      );

      final outcome = await write(account: account, blocks: blocks);

      expect(outcome.receipt.cause, NotionWriteCause.unavailable);
      // The batch may be in the author's page already. Whether to send it again is
      // a question the screen can only ask by reading the row.
      expect(outcome.receipt.cause!.requestWasDefinitelyRejected, isFalse);
    });

    test('an exception that is not a Notion answer is a stop too', () async {
      final blocks = paragraphs(2);
      final account = accountOf(blocks: blocks);
      client.failChildrenOn = 1;
      client.rawError = SocketLikeError();

      final outcome = await write(account: account, blocks: blocks);

      expect(outcome.receipt.cause, NotionWriteCause.unreachable);
      expect((outcome as NotionWriteStopped).failure.kind, FailureKind.network);
      expect(outcome.receipt.requestsSent, 1);
      // The columns did go out, and the receipt says so even though no request of
      // this article's body made it: the row is changed, and a screen that said
      // otherwise would send the reader to fix a table that was already written.
      expect(outcome.receipt.columnsWritten, 4);
      expect(outcome.receipt.blocksAppended, 0);
    });
  });

  group('resuming', () {
    test('sends only what is left, and reports the whole write', () async {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final blocks = paragraphs(limit + 5);
      final account = accountOf(blocks: blocks);

      final outcome = await write(
        account: account,
        blocks: blocks,
        alreadySent: 2,
      );

      expect(client.calls, ['children:5']);
      expect(outcome.receipt.requestsSent, 3);
      // A resume is not an amnesia: the reader still has to be able to say how much
      // of the article the workspace holds, and the only honest source for that is
      // the resumed count.
      expect(outcome.receipt.columnsWritten, 4);
      expect(outcome.receipt.blocksAppended, limit + 5);
      expect(outcome.isComplete, isTrue);
    });

    test('refuses a start point that is not in the list', () async {
      final account = accountOf(blocks: paragraphs(2));

      final tooFar = await write(
        account: account,
        blocks: paragraphs(2),
        alreadySent: 9,
      );
      final negative = await write(
        account: account,
        blocks: paragraphs(2),
        alreadySent: -1,
      );

      expect(tooFar, isA<NotionWriteRefused>());
      expect(negative, isA<NotionWriteRefused>());
      expect(client.calls, isEmpty);
      expect(tooFar.receipt.requestsSent, 0);
    });

    test(
      'progress is reported once per accepted request, and never for a skipped one',
      () async {
        final blocks = paragraphs(AppLimits.notionBlockChildrenPerRequest + 5);
        final account = accountOf(blocks: blocks);
        final seen = <int>[];

        await write(
          account: account,
          blocks: blocks,
          onProgress: (progress) => seen.add(progress.requestsSent),
        );

        expect(seen, [1, 2, 3]);
        expect(seen.isSorted, isTrue);

        final resumed = <int>[];
        await write(
          account: account,
          blocks: blocks,
          alreadySent: 2,
          onProgress: (progress) => resumed.add(progress.requestsSent),
        );
        expect(resumed, [3]);
      },
    );
  });

  group('what it will not send', () {
    test('an account that cannot write is refused without a request', () async {
      // A table with no title column: the account holds the request list empty, and
      // the sender has to agree with it rather than send the columns anyway.
      final plan = planNotionArticleWrite(
        content: content,
        columnTypes: const {'Rank': 'number'},
        columnOptions: options,
        map: map,
      );
      final account = NotionWriteAccount.from(
        content: content,
        plan: plan,
        intent: NotionWriteIntent.update,
      );
      expect(account.canWrite, isFalse);

      final outcome = await write(account: account);

      expect(outcome, isA<NotionWriteRefused>());
      expect(outcome.receipt, const NotionWriteReceipt.none());
      expect(client.calls, isEmpty);
    });

    test('an unconfirmed write is refused when the account says to ask', () async {
      // An update that has something to report - a tag this table does not offer -
      // so `asksToConfirm` is true while the intent stays an update: the rule is
      // about asking, and the create case is tested separately below.
      const atStake = NotionWriteContent(title: '一首诗', tags: ['散文']);
      final plan = planNotionArticleWrite(
        content: atStake,
        columnTypes: table,
        columnOptions: options,
        map: map,
      );
      final account = NotionWriteAccount.from(
        content: atStake,
        plan: plan,
        intent: NotionWriteIntent.update,
      );
      expect(account.canWrite, isTrue);
      expect(account.asksToConfirm, isTrue);

      final outcome = await repository.writeArticle(
        pageId: 'page-1',
        content: atStake,
        plan: plan,
        account: account,
        readerConfirmed: false,
      );

      expect(outcome, isA<NotionWriteRefused>());
      expect(
        (outcome as NotionWriteRefused).failure.code,
        'notion.write.needs_confirmation',
      );
      expect(client.calls, isEmpty);
    });

    test('a row that is not in the table yet is refused outright', () async {
      // Sending an update's requests against a row the workspace does not have would
      // answer 404 having written nothing, after promising a new row.
      final account = accountOf(
        blocks: const [],
        intent: NotionWriteIntent.create,
      );

      final outcome = await write(account: account);

      expect(outcome, isA<NotionWriteRefused>());
      expect(
        (outcome as NotionWriteRefused).failure.code,
        'notion.write.not_update',
      );
      expect(client.calls, isEmpty);
    });

    test(
      'an unknown intent is refused, because nobody agreed to either answer',
      () async {
        final account = accountOf(
          blocks: const [],
          intent: NotionWriteIntent.unknown,
        );

        final outcome = await write(account: account);

        expect(outcome, isA<NotionWriteRefused>());
        expect(client.calls, isEmpty);
      },
    );

    test('a row with no name is refused before anything is asked', () async {
      final outcome = await repository.writeArticle(
        pageId: '  ',
        content: content,
        plan: planOf(),
        account: accountOf(blocks: const []),
        readerConfirmed: true,
      );

      expect(outcome, isA<NotionWriteRefused>());
      expect(client.calls, isEmpty);
    });
  });

  group('the list and the payload disagreeing', () {
    test('a body shorter than the account promised stops the write', () async {
      final account = accountOf(blocks: paragraphs(5));

      // Four blocks handed to a quote made from five: the sender would have appended
      // a batch Notion answers 400 to (or, worse, silently fewer blocks than the
      // reader approved).
      final outcome = await write(account: account, blocks: paragraphs(4));

      expect(outcome, isA<NotionWriteStopped>());
      expect(outcome.receipt.cause, NotionWriteCause.refusedLocally);
      expect(outcome.receipt.requestsSent, 1);
      expect(outcome.receipt.blocksAppended, 0);
      // Nothing of the body left the device, and the columns are still reported as
      // written - the row really was changed.
      expect(client.calls, ['properties:4']);
    });

    test(
      'a body with no blocks at all stops the write, and says where',
      () async {
        final account = accountOf(blocks: paragraphs(2));

        final outcome = await write(account: account, blocks: const []);

        expect(outcome, isA<NotionWriteStopped>());
        expect(outcome.receipt.stoppedOn, account.requests.last);
        expect(outcome.receipt.blocksAppended, 0);
      },
    );

    test(
      'a planned column write with no columns stops instead of patching nothing',
      () async {
        // The account was built from a plan whose title column exists; this call hands
        // the same account with a plan that names nothing, which is the drift the
        // sender has to catch rather than send.
        final account = accountOf(blocks: const []);
        final local = _FakeClient();
        final empty = NotionWriteRepositoryImpl(client: local);
        final outcome = await empty.writeArticle(
          pageId: 'page-1',
          content: const NotionWriteContent(title: '一首诗'),
          plan: planNotionArticleWrite(
            content: const NotionWriteContent(title: '一首诗'),
            columnTypes: const {},
            map: const NotionPropertyMap(),
          ),
          account: account,
          readerConfirmed: true,
        );

        // A stop and not a refusal, because the account really did promise a column
        // write - and nothing went out, because the sender checks the payload against
        // the list before it asks. A receipt claiming one request here would be the
        // screen saying a row changed when the workspace never heard about it.
        final stopped = outcome as NotionWriteStopped;
        expect(stopped.receipt.requestsSent, 0);
        expect(stopped.receipt.columnsWritten, 0);
        expect(stopped.receipt.stoppedOn, account.requests[0]);
        expect(stopped.receipt.cause, NotionWriteCause.refusedLocally);
        expect(stopped.failure.code, 'notion.write.empty_properties');
        expect(
          local.calls,
          isEmpty,
          reason: 'the transport was never asked to patch',
        );
      },
    );
  });
}

String _textOf(Map<String, dynamic> block) {
  final paragraph = block['paragraph'] as Map<String, dynamic>;
  final items = paragraph['rich_text'] as List<Object?>;
  final text =
      (items.first as Map<String, dynamic>)['text'] as Map<String, dynamic>;
  return text['content'] as String;
}

extension on List<int> {
  bool get isSorted {
    for (var i = 1; i < length; i++) {
      if (this[i] <= this[i - 1]) return false;
    }
    return true;
  }
}

/// Something that is not a Notion answer at all - a socket, a DNS failure.
class SocketLikeError implements Exception {
  @override
  String toString() => 'socket said no';
}

/// The transport, reduced to the two verbs this file is about.
///
/// Everything else on [NotionClient] is unread here: a fake that had to implement
/// the whole reader would be a fake that changes every time the reader grows, and
/// `noSuchMethod` says out loud that this test never touches those methods.
class _FakeClient implements NotionClient {
  /// What was asked for, in order: `properties:<columns>` or `children:<blocks>`.
  final List<String> calls = [];

  /// The children of each append, in order.
  final List<List<Map<String, dynamic>>> appended = [];

  /// Which append call fails first (1-based); null sends everything.
  int? failChildrenOn;

  /// The exception to throw, when a numbered call fails.
  NotionApiException? thrown;

  /// A non-Notion failure, which is a different branch of the same catch.
  Object? rawError;

  @override
  Future<Map<String, dynamic>> updatePageProperties({
    required String pageId,
    required Map<String, dynamic> properties,
  }) async {
    calls.add('properties:${properties.length}');
    return {'object': 'page', 'id': pageId};
  }

  @override
  Future<NotionBlockPage> appendBlockChildren({
    required String blockId,
    required List<Map<String, dynamic>> children,
    String? afterBlockId,
  }) async {
    calls.add('children:${children.length}');
    appended.add(children);
    final failing = failChildrenOn != null && appended.length == failChildrenOn;
    if (failing && rawError != null) throw rawError!;
    if (failing && thrown != null) throw thrown!;
    return const NotionBlockPage(blocks: [], hasMore: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'the write transport does not ask: ${invocation.memberName}',
  );
}
