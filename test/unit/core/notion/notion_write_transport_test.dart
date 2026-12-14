import 'dart:convert';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The two write verbs, checked as requests.
///
/// The read side of this client has its own test file; what is pinned here is
/// everything that stops being true the moment the app is allowed to change a
/// workspace:
///
/// * **the shape the API accepts** - `PATCH /v1/pages/{id}` with `properties`, and
///   `PATCH /v1/blocks/{id}/children` with `children`, both versioned and
///   bearer-authenticated like every other call;
/// * **the cap enforced before the request**, because a batch of 101 children that
///   reaches Notion comes back as a 400 which does not say whether the first
///   hundred landed, and that question is the whole reason the write account
///   counts in whole batches;
/// * **which answers are retried** - a refused-for-quota write is safe to send
///   again and a 500 is not, and one test per side keeps that from being
///   "retries: some";
/// * **what Notion's own code does** - it rides along on the exception so a screen
///   can tell a refused property from a refused block, while the prose message
///   next to it is dropped because it quotes the rejected value back.
void main() {
  final seen = <http.Request>[];

  NotionClient clientWith(
    int status, {
    Object? body,
    Map<String, String> headers = const {},
    int? failFirst,
    int? failStatus,
  }) {
    var calls = 0;
    return NotionClient(
      baseUrl: Uri.parse('https://api.notion.com'),
      readToken: () async => 'ntn_test_token',
      httpClient: MockClient((request) async {
        seen.add(request);
        calls++;
        if (failFirst != null && calls <= failFirst) {
          return _answer(failStatus ?? status, headers);
        }
        return _answer(status, headers, body: body);
      }),
      // Recorded rather than slept: a test that says "it waited" should not wait.
      delay: (duration) async {},
    );
  }

  setUp(() => seen.clear());

  group('the properties write', () {
    test('is a PATCH that names only properties', () async {
      final page = {'object': 'page', 'id': 'p-1'};
      await clientWith(200, body: page).updatePageProperties(
        pageId: 'p-1',
        properties: {
          'Excerpt': {
            'rich_text': [
              {
                'type': 'text',
                'text': {'content': '关于春天'},
              },
            ],
          },
        },
      );

      final request = seen.single;
      expect(request.method, 'PATCH');
      expect(request.url.path, '/v1/pages/p-1');
      expect(request.headers['Notion-Version'], kNotionApiVersion);
      expect(request.headers['Authorization'], 'Bearer ntn_test_token');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body.keys, ['properties']);
      // Only what the caller handed over travels: no parent, no children, no
      // icon. A properties write that also touched the body could not say which
      // half failed.
      expect(body['properties'], isNot(contains('children')));
    });

    test('sends a Chinese title as UTF-8 bytes', () async {
      // The body of a write is the first place this app puts non-latin1 text into
      // a request, and `http.Request.body` encodes with the content type's charset
      // - latin-1 when there is none - which does not have characters for 关于春天
      // and throws instead of sending. A poem's summary is the normal case here,
      // not an edge case, so this is pinned against the bytes and not the string.
      await clientWith(
        200,
        body: {'object': 'page', 'id': 'p-1'},
      ).updatePageProperties(
        pageId: 'p-1',
        properties: const {
          'Excerpt': {
            'rich_text': [
              {
                'type': 'text',
                'text': {'content': '关于春天，也关于别的'},
              },
            ],
          },
        },
      );

      final request = seen.single;
      expect(utf8.decode(request.bodyBytes), contains('关于春天'));
      // `request.body` - the string getter - decodes with the content type's
      // charset, which the http package defaults to latin-1 and would mangle into
      // a different 30 characters. The bytes are the fact, so the bytes are what
      // this asserts.
    });

    test('a Chinese value in a read filter travels the same way', () async {
      // The same one-line rule, covering the path that already existed: a query
      // filtered on a Chinese tag name hit the same encoder before this did.
      await clientWith(
        200,
        body: {'object': 'list', 'results': <Object>[], 'has_more': false},
      ).queryDataSource(
        dataSourceId: 'd-1',
        filter: const {
          'property': 'Tags',
          'multi_select': {'contains': '诗歌'},
        },
      );

      expect(utf8.decode(seen.single.bodyBytes), contains('诗歌'));
    });

    test('refuses a row it cannot name, without asking', () async {
      await expectLater(
        clientWith(200).updatePageProperties(
          pageId: '   ',
          properties: const {
            'Page': {'title': <Object>[]},
          },
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeRefusedLocally,
          ),
        ),
      );
      expect(seen, isEmpty);
    });

    test('refuses to send an empty set of columns', () async {
      // Notion accepts `{"properties":{}}` and changes nothing, which is a request
      // spent on nothing inside a workspace's shared quota.
      await expectLater(
        clientWith(200).updatePageProperties(pageId: 'p-1', properties: {}),
        throwsA(
          predicate<NotionApiException>(
            (e) => e.code == NotionApiException.codeRefusedLocally,
          ),
        ),
      );
      expect(seen, isEmpty);
    });

    test('reports an answer that is not a page', () async {
      await expectLater(
        clientWith(
          200,
          body: {'object': 'list', 'results': <Object>[]},
        ).updatePageProperties(
          pageId: 'p-1',
          properties: const {
            'Rank': {'number': 3},
          },
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeParse,
          ),
        ),
      );
    });
  });

  group('the body append', () {
    List<Map<String, dynamic>> paragraphs(int count) => [
      for (var i = 0; i < count; i++)
        <String, dynamic>{
          'object': 'block',
          'type': 'paragraph',
          'paragraph': {
            'rich_text': [
              {
                'type': 'text',
                'text': {'content': 'line $i'},
              },
            ],
          },
        },
    ];

    test('goes to the children endpoint in the order given', () async {
      await clientWith(
        200,
        body: {'object': 'list', 'results': paragraphs(2), 'has_more': false},
      ).appendBlockChildren(blockId: 'p-1', children: paragraphs(2));

      final request = seen.single;
      expect(request.method, 'PATCH');
      expect(request.url.path, '/v1/blocks/p-1/children');
      // ASCII-only payload, so `request.body`'s latin-1 decoding round-trips it; the
      // Chinese case has its own test above and reads `bodyBytes` instead.
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final children = body['children'] as List<Object?>;
      expect(children, hasLength(2));
      // Reading order is the payload's job to keep, and the first thing to lose
      // when a caller sorts or groups it.
      final zeroth = children.first as Map<String, dynamic>;
      final paragraph = zeroth['paragraph'] as Map<String, dynamic>;
      final items = paragraph['rich_text'] as List<Object?>;
      final text =
          (items.first as Map<String, dynamic>)['text'] as Map<String, dynamic>;
      expect(text['content'], 'line 0');
    });

    test('names the block to follow when asked to', () async {
      await clientWith(
        200,
        body: {'object': 'list', 'results': <Object>[]},
      ).appendBlockChildren(
        blockId: 'p-1',
        children: paragraphs(1),
        afterBlockId: 'b-9',
      );

      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect(body['position'], {
        'type': 'after_block',
        'after_block': {'id': 'b-9'},
      });
    });

    test('sends the cap and stops one block past it', () async {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final answer = {
        'object': 'list',
        'results': <Object>[],
        'has_more': false,
      };

      await clientWith(
        200,
        body: answer,
      ).appendBlockChildren(blockId: 'p-1', children: paragraphs(limit));
      expect(seen, hasLength(1));

      await expectLater(
        clientWith(
          200,
          body: answer,
        ).appendBlockChildren(blockId: 'p-1', children: paragraphs(limit + 1)),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeRefusedLocally,
          ),
        ),
      );
      // Two requests asked for, one made: the over-cap batch never went out, so
      // the question "did the first hundred land?" cannot be asked of the sender.
      expect(seen, hasLength(1));
    });

    test('refuses an empty batch', () async {
      await expectLater(
        clientWith(200).appendBlockChildren(blockId: 'p-1', children: const []),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.kind,
            'kind',
            FailureKind.validation,
          ),
        ),
      );
      expect(seen, isEmpty);
    });

    test('hands back the blocks Notion returned', () async {
      final page = await clientWith(
        200,
        body: {
          'object': 'list',
          'results': paragraphs(3),
          'has_more': true,
          'next_cursor': 'c-2',
        },
      ).appendBlockChildren(blockId: 'p-1', children: paragraphs(1));

      expect(page.blocks, hasLength(3));
      expect(page.hasMore, isTrue);
      expect(page.nextCursor, 'c-2');
    });
  });

  group('retrying a write', () {
    test('a refused-for-quota append is sent again', () async {
      final answer = {
        'object': 'list',
        'results': <Object>[],
        'has_more': false,
      };
      // One answer of 429, then the same request succeeds.
      final client = clientWith(
        200,
        body: answer,
        failFirst: 1,
        failStatus: 429,
      );

      await client.appendBlockChildren(
        blockId: 'p-1',
        children: [
          {
            'object': 'block',
            'type': 'paragraph',
            'paragraph': {'rich_text': []},
          },
        ],
      );

      // A 429 is answered before the body is processed, so the second attempt is
      // the same write rather than two of it.
      expect(seen, hasLength(AppLimits.notionMaxAttempts));
      expect(seen.map((r) => r.method).toSet(), {'PATCH'});
    });

    test('a 500 on a write is not sent again', () async {
      await expectLater(
        clientWith(
          500,
          body: {'object': 'error', 'code': 'internal_error'},
        ).appendBlockChildren(
          blockId: 'p-1',
          children: [
            {
              'object': 'block',
              'type': 'paragraph',
              'paragraph': {'rich_text': []},
            },
          ],
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeServerError,
          ),
        ),
      );
      // One attempt, and no wait recorded: a 500 says nothing about whether the
      // batch landed, so asking again could put the paragraph in twice.
      expect(seen, hasLength(1));
    });
  });

  group('what Notion says back', () {
    test('carries Notion own code, and none of its prose', () async {
      const notionMessage =
          'body failed validation: body.properties.Slug should not be present';
      await expectLater(
        clientWith(
          400,
          body: {
            'object': 'error',
            'code': 'validation_error',
            'message': notionMessage,
          },
        ).updatePageProperties(pageId: 'p-1', properties: const {'Rank': {}}),
        throwsA(
          isA<NotionApiException>()
              .having(
                (e) => e.code,
                'status code',
                NotionApiException.codeBadRequest,
              )
              .having((e) => e.kind, 'kind', FailureKind.validation)
              .having((e) => e.notionCode, 'notionCode', 'validation_error')
              // The rejected value travels inside Notion's sentence, and this
              // exception ends up in a log a human reads.
              .having(
                (e) => e.message.contains('validation'),
                'message keeps no prose',
                isFalse,
              ),
        ),
      );
    });

    test('a code field holding prose is not used as a code', () async {
      await expectLater(
        clientWith(
          400,
          body: {
            'object': 'error',
            'code': 'Slug is not a column in this data source',
            'message': 'x',
          },
        ).updatePageProperties(pageId: 'p-1', properties: const {'Rank': {}}),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.notionCode,
            'notionCode',
            isNull,
          ),
        ),
      );
    });

    test('says a write refusal as a write refusal', () async {
      NotionApiException? forbidden;
      NotionApiException? missing;
      try {
        await clientWith(
          403,
          body: {'object': 'error', 'code': 'restricted_resource'},
        ).updatePageProperties(pageId: 'p-1', properties: const {'Rank': {}});
      } on NotionApiException catch (error) {
        forbidden = error;
      }
      try {
        await clientWith(
          404,
          body: {'object': 'error', 'code': 'object_not_found'},
        ).updatePageProperties(pageId: 'p-1', properties: const {'Rank': {}});
      } on NotionApiException catch (error) {
        missing = error;
      }

      expect(forbidden, isA<NotionApiException>());
      // "Share the data source" is advice the reader has already followed: a
      // read-only share and no share at all are different settings.
      expect(forbidden!.message, contains('只能读'));
      expect(missing!.message, contains('不在这张表里'));

      // The same statuses on a read keep the read wording, which the reader of a
      // list already relies on.
      final read = clientWith(403);
      await expectLater(
        read.readPage(pageId: 'p-1'),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.message,
            'read wording',
            contains('没有权限读取'),
          ),
        ),
      );
    });

    test('an answer that is not JSON still becomes a plain failure', () async {
      await expectLater(
        NotionClient(
          baseUrl: Uri.parse('https://api.notion.com'),
          readToken: () async => 'ntn_test_token',
          httpClient: MockClient(
            (request) async => http.Response('<html>Bad gateway</html>', 502),
          ),
          delay: (duration) async {},
        ).appendBlockChildren(
          blockId: 'p-1',
          children: [
            {
              'object': 'block',
              'type': 'paragraph',
              'paragraph': {'rich_text': []},
            },
          ],
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.notionCode,
            'notionCode',
            isNull,
          ),
        ),
      );
    });
  });
}

http.Response _answer(int status, Map<String, String> headers, {Object? body}) {
  final text = body == null ? '{}' : jsonEncode(body);
  return http.Response(
    text,
    status,
    headers: {'content-type': 'application/json', ...headers},
  );
}
