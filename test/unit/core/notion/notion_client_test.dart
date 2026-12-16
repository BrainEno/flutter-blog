import 'dart:convert';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A client and the waits it asked for.
///
/// The waits are recorded rather than served: a test that says "it waited two
/// seconds" should not take two seconds.
class _Harness {
  _Harness({required this.client, required this.delays, this.token});

  factory _Harness.create(
    http.BaseClient inner, {
    String? token = 'ntn_test_token',
  }) {
    final delays = _RecordedDelays();
    return _Harness(
      delays: delays,
      token: token,
      client: NotionClient(
        baseUrl: Uri.parse('https://api.notion.com'),
        readToken: () async => token,
        httpClient: inner,
        delay: delays.call,
      ),
    );
  }

  final NotionClient client;
  final _RecordedDelays delays;
  final String? token;
}

class _RecordedDelays {
  final List<Duration> waits = [];

  Future<void> call(Duration duration) async {
    waits.add(duration);
  }
}

void main() {
  group('the request it sends', () {
    test('carries the pinned version and the bearer token', () async {
      final seen = <http.Request>[];
      final harness = _Harness.create(
        MockClient((request) async {
          seen.add(request);
          return http.Response(jsonEncode({'object': 'user'}), 200);
        }),
      );

      await harness.client.readWorkspace();

      expect(seen, hasLength(1));
      expect(seen.single.headers['Notion-Version'], kNotionApiVersion);
      expect(seen.single.headers['Authorization'], 'Bearer ntn_test_token');
      expect(seen.single.url.path, '/v1/users/me');
    });

    test('never puts the token in the URL', () async {
      late Uri seen;
      final harness = _Harness.create(
        MockClient((request) async {
          seen = request.url;
          return http.Response(jsonEncode({'object': 'user'}), 200);
        }),
      );

      await harness.client.readWorkspace();

      expect(seen.toString(), isNot(contains('ntn_test_token')));
    });

    test('sends no token at all when there is none', () async {
      var called = false;
      final harness = _Harness.create(
        MockClient((request) async {
          called = true;
          return http.Response('{}', 200);
        }),
        token: null,
      );

      await expectLater(
        harness.client.readWorkspace(),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeUnauthorized,
          ),
        ),
      );
      expect(called, isFalse, reason: '没有凭据就不该浪费一次往返');
    });
  });

  // 第十四片：`POST /v1/pages` 是这片唯一收不回来的动作，所以它的每一种回答都要在**真的
  // NotionClient** 上钉住——不是 ledger 的 fake。理由很实在：ledger 只看得见客户端是「返回
  // 了一个编号」还是「抛了异常」，而这两件事的区别正是「可以再问」与「绝不能再问」。
  group('what a create may answer', () {
    test('sends the row to a data source and answers its id', () async {
      final seen = <http.Request>[];
      final harness = _Harness.create(
        MockClient((request) async {
          seen.add(request);
          return http.Response(
            jsonEncode({
              'object': 'page',
              'id': '425315cb-0ec8-80f7-96a6-ee5136b92d72',
            }),
            200,
          );
        }),
      );

      final created = await harness.client.createPage(
        dataSourceId: 'data-source-1',
        properties: const {
          'Page': {
            'title': [
              {
                'text': {'content': '一篇稿子'},
              },
            ],
          },
        },
      );

      expect(created, '425315cb-0ec8-80f7-96a6-ee5136b92d72');
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/v1/pages');
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      // 一项一条断言，而不是把一个字面量映射塞进 `expect(` 的实参里：那正是本地格式化器与
      // CI 的 dart_style 意见相左的形状（第十三片踩过）。拆开还顺带让失败自己报出是哪一项。
      final parent = body['parent'] as Map<String, dynamic>;
      expect(parent['type'], 'data_source_id');
      expect(
        parent['data_source_id'],
        'data-source-1',
        reason: '表的一行必须挂在 data source 上，不是 database 上',
      );
    });

    test('一个没有编号的成功回答是 null，不是异常', () async {
      // 这是本片最重要的一条契约。抛异常会被上层当成「一次普通失败」而允许再发；返回 null
      // 说的是「行可能已经在了，我说不出是哪一行」。
      final harness = _Harness.create(
        MockClient((request) async => http.Response('{"object":"page"}', 200)),
      );

      expect(
        await harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
          },
        ),
        isNull,
      );
    });

    test('空白编号也不算编号', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response('{"object":"page","id":"   "}', 200),
        ),
      );

      expect(
        await harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
          },
        ),
        isNull,
        reason: '空字符串一旦当编号传上去，设备就会指向一页不存在的行',
      );
    });

    test('回来的是别的东西，也照样说不出编号', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async =>
              http.Response('{"object":"list","results":[]}', 200),
        ),
      );

      expect(
        await harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
          },
        ),
        isNull,
      );
    });

    test('读不懂的成功回答仍然抛出来，并由上层算成不确定', () async {
      // 连 JSON 都不是：这一支确实抛，但抛的是 codeParse，而 codeParse 在 ledger 里映射成
      // `unexpectedAnswer` —— 「没听清」而不是「被拒」，所以它落在 outcomeUnknown 那一侧。
      final harness = _Harness.create(
        MockClient((request) async => http.Response('<html>nope</html>', 200)),
      );

      await expectLater(
        harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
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

    test('一个 500 只问一次：绝不自作主张再 POST', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          return http.Response('{}', 500);
        }),
      );

      await expectLater(
        harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
          },
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeServerError,
          ),
        ),
      );
      expect(calls, 1, reason: '500 说不出行建没建出来，第二次问就可能建两行');
    });

    test('额度用尽会等一次再问，因为那是动手之前的拒绝', () async {
      // 这条钉的是「429 可以安全重发」这个前提本身。它是关于 Notion 行为的一个**假定**，
      // 真工作区尚未验证（`docs/multi-source-program.md` 的实机清单里列着）。
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          if (calls == 1) {
            return http.Response('{}', 429, headers: {'retry-after': '1'});
          }
          return http.Response('{"object":"page","id":"row-9"}', 200);
        }),
      );

      final created = await harness.client.createPage(
        dataSourceId: 'data-source-1',
        properties: const {
          'Page': {'title': []},
        },
      );

      expect(created, 'row-9');
      expect(calls, 2);
      expect(harness.delays.waits, [const Duration(seconds: 1)]);
    });

    test('400 是一个明确没建成的答案', () async {
      final harness = _Harness.create(
        MockClient((request) async => http.Response('{}', 400)),
      );

      await expectLater(
        harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
          },
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeBadRequest,
          ),
        ),
      );
    });

    test('连不上时只问一次，并且说的是网络', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          throw const http.ClientException('connection closed mid-request');
        }),
      );

      await expectLater(
        harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {
            'Page': {'title': []},
          },
        ),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeNetwork,
          ),
        ),
      );
      expect(calls, 1);
    });

    test('发不出去的问题在开口之前就说：没有表、没有栏', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );

      await expectLater(
        harness.client.createPage(
          dataSourceId: '  ',
          properties: const {
            'Page': {'title': []},
          },
        ),
        throwsA(isA<NotionApiException>()),
      );
      await expectLater(
        harness.client.createPage(
          dataSourceId: 'data-source-1',
          properties: const {},
        ),
        throwsA(isA<NotionApiException>()),
      );
      expect(calls, 0, reason: '这两支一个请求都不该花，表里也不会有行');
    });
  });

  group('the codes a status answers with', () {
    Future<void> expectCode(int status, String code) async {
      final harness = _Harness.create(
        MockClient((request) async => http.Response('{}', status)),
      );
      await expectLater(
        harness.client.readWorkspace(),
        throwsA(
          isA<NotionApiException>()
              .having((e) => e.code, 'code', code)
              .having((e) => e.statusCode, 'status', status),
        ),
      );
    }

    test('401 is an unauthorized credential', () async {
      await expectCode(401, NotionApiException.codeUnauthorized);
    });

    test('403 is a credential that may not read this', () async {
      await expectCode(403, NotionApiException.codeForbidden);
    });

    test('404 is a data source that is not there', () async {
      await expectCode(404, NotionApiException.codeNotFound);
    });

    test('429 is a spent quota', () async {
      await expectCode(429, NotionApiException.codeRateLimited);
    });

    test('529 is a spent quota too', () async {
      await expectCode(529, NotionApiException.codeRateLimited);
    });

    test('5xx is a server that is unwell', () async {
      await expectCode(500, NotionApiException.codeServerError);
      await expectCode(503, NotionApiException.codeServerError);
    });

    test('406 is an answer that is not the whole answer', () async {
      await expectCode(406, NotionApiException.codeIncomplete);
    });

    test('the code survives the trip into a failure', () async {
      final harness = _Harness.create(
        MockClient((request) async => http.Response('{}', 401)),
      );
      try {
        await harness.client.readWorkspace();
        fail('这次请求本该失败');
      } on NotionApiException catch (error) {
        final failure = error.toFailure();
        expect(failure.code, NotionApiException.codeUnauthorized);
        expect(failure.kind, FailureKind.auth);
      }
    });
  });

  group('the wait for a spent quota', () {
    test('waits as long as Notion asked and tries once more', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          if (calls == 1) {
            return http.Response('{}', 429, headers: {'retry-after': '2'});
          }
          return http.Response(jsonEncode({'results': []}), 200);
        }),
      );

      final page = await harness.client.queryDataSource(dataSourceId: 'ds-1');

      expect(calls, 2);
      expect(harness.delays.waits, [const Duration(seconds: 2)]);
      expect(page.results, isEmpty);
    });

    test('does not wait longer than it is willing to', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          return http.Response('{}', 429, headers: {'retry-after': '60'});
        }),
      );

      await expectLater(
        harness.client.queryDataSource(dataSourceId: 'ds-1'),
        throwsA(
          isA<NotionApiException>().having(
            (e) => e.code,
            'code',
            NotionApiException.codeRateLimited,
          ),
        ),
      );
      expect(calls, 1, reason: '超过上限的等待不该真的发生');
      expect(harness.delays.waits, isEmpty);
    });

    test('gives up after the configured number of attempts', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          return http.Response('{}', 429, headers: {'retry-after': '1'});
        }),
      );

      await expectLater(
        harness.client.queryDataSource(dataSourceId: 'ds-1'),
        throwsA(isA<NotionApiException>()),
      );
      expect(calls, AppLimits.notionMaxAttempts);
      expect(harness.delays.waits, hasLength(AppLimits.notionMaxAttempts - 1));
    });

    test('a wrong token is not worth a second try', () async {
      var calls = 0;
      final harness = _Harness.create(
        MockClient((request) async {
          calls++;
          return http.Response('{}', 401);
        }),
      );

      await expectLater(
        harness.client.queryDataSource(dataSourceId: 'ds-1'),
        throwsA(isA<NotionApiException>()),
      );
      expect(calls, 1);
    });
  });

  group('the cursor', () {
    test('is handed back exactly as Notion wrote it', () async {
      const cursor = 'cur_2024-05:abc==';
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response(
            jsonEncode({
              'results': [
                {'id': 'page-1'},
              ],
              'has_more': true,
              'next_cursor': cursor,
            }),
            200,
          ),
        ),
      );

      final page = await harness.client.queryDataSource(dataSourceId: 'ds-1');

      expect(page.nextCursor, cursor);
      expect(page.hasMore, isTrue);
    });

    test('is sent back unchanged on the next request', () async {
      const cursor = 'cur_2024-05:abc==';
      late http.Request seen;
      final harness = _Harness.create(
        MockClient((request) async {
          seen = request;
          return http.Response(jsonEncode({'results': []}), 200);
        }),
      );

      await harness.client.queryDataSource(
        dataSourceId: 'ds-1',
        cursor: cursor,
      );

      expect(jsonDecode(seen.body)['start_cursor'], cursor);
    });
  });

  group('the page it asks for', () {
    test('never asks for more than Notion gives in one page', () async {
      late http.Request seen;
      final harness = _Harness.create(
        MockClient((request) async {
          seen = request;
          return http.Response(jsonEncode({'results': []}), 200);
        }),
      );

      await harness.client.queryDataSource(
        dataSourceId: 'ds-1',
        pageSize: 5000,
      );

      expect(jsonDecode(seen.body)['page_size'], AppLimits.notionPageSize);
    });

    test('asks for less when less was asked for', () async {
      late http.Request seen;
      final harness = _Harness.create(
        MockClient((request) async {
          seen = request;
          return http.Response(jsonEncode({'results': []}), 200);
        }),
      );

      await harness.client.queryDataSource(dataSourceId: 'ds-1', pageSize: 10);

      expect(jsonDecode(seen.body)['page_size'], 10);
    });
  });

  group('an answer that is not the whole answer', () {
    test('says so when Notion says so', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response(
            jsonEncode({
              'results': [
                {'id': 'page-1'},
              ],
              'has_more': false,
              'request_status': {'incomplete_reason': 'row_limit_exceeded'},
            }),
            200,
          ),
        ),
      );

      final page = await harness.client.queryDataSource(dataSourceId: 'ds-1');

      expect(page.incompleteReason, 'row_limit_exceeded');
      expect(page.isComplete, isFalse);
    });

    test('says nothing when there is nothing to say', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response(
            jsonEncode({'results': [], 'has_more': false}),
            200,
          ),
        ),
      );

      final page = await harness.client.queryDataSource(dataSourceId: 'ds-1');

      expect(page.incompleteReason, isNull);
      expect(page.isComplete, isTrue);
    });
  });

  group('the data sources of a database', () {
    test('are read from the database, not guessed from its id', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response(
            jsonEncode({
              'data_sources': [
                {
                  'id': 'ds-1',
                  'title': [
                    {'plain_text': 'Articles'},
                  ],
                },
              ],
            }),
            200,
          ),
        ),
      );

      final sources = await harness.client.readDataSources(databaseId: 'db-1');

      expect(sources, hasLength(1));
      expect(sources.single.id, 'ds-1');
      expect(sources.single.title, 'Articles');
    });
  });

  group('the columns a table declares', () {
    test('answers name to type, as the data source writes them', () async {
      // The shape is Notion's own: an object keyed by column name, each entry
      // naming itself again inside. The key is what the app reads, because the
      // page payload is keyed the same way, and the two have to agree.
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response(
            jsonEncode({
              'object': 'data_source',
              'id': 'ds-1',
              'properties': {
                'Page': {'id': 'title', 'type': 'title', 'name': 'Page'},
                'Date': {'id': 'Cdlk', 'type': 'date', 'name': 'Date'},
                'Published': {
                  'id': 'EBrN',
                  'type': 'checkbox',
                  'name': 'Published',
                },
                'Tags': {'id': 'y', 'type': 'multi_select', 'name': 'Tags'},
                'Rank': {'id': 'f', 'type': 'number', 'name': 'Rank'},
              },
            }),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.types, {
        'Page': 'title',
        'Date': 'date',
        'Published': 'checkbox',
        'Tags': 'multi_select',
        'Rank': 'number',
      });
    });

    test('asks for the data source itself, once, with no body', () async {
      final seen = <http.Request>[];
      final harness = _Harness.create(
        MockClient((request) async {
          seen.add(request);
          return http.Response('{"properties": {}}', 200);
        }),
      );

      await harness.client.readPropertyColumns(dataSourceId: 'ds-1');

      expect(seen.single.method, 'GET');
      expect(seen.single.url.path, '/v1/data_sources/ds-1');
      expect(seen.single.body, isEmpty);
    });

    test('a column with no type is left out rather than guessed', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response(
            jsonEncode({
              'properties': {
                'Odd': {'id': 'x', 'name': 'Odd'},
                'Date': {'id': 'd', 'type': 'date'},
              },
            }),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.types, {'Date': 'date'});
    });

    test(
      'an answer whose properties are not an object is a parse failure',
      () async {
        // A list where an object belongs is what an API version change looks
        // like, and an empty map here would read as "this table has no
        // columns".
        final harness = _Harness.create(
          MockClient(
            (request) async => http.Response(
              jsonEncode({
                'properties': ['Date'],
              }),
              200,
            ),
          ),
        );

        expect(
          () => harness.client.readPropertyColumns(dataSourceId: 'ds-1'),
          throwsA(
            isA<NotionApiException>().having(
              (error) => error.code,
              'code',
              NotionApiException.codeParse,
            ),
          ),
        );
      },
    );
  });

  group('the words a selecting column offers', () {
    // Notion puts a type's own settings under a key with the type's name, so
    // the option list is already in the answer that said what the column *is*.
    // These tests pin that no second request is needed, and that the client
    // reads the shape rather than keeping a list of which types select.
    //
    // The answers below are `Response.bytes` of UTF-8 rather than `Response` of
    // a string: an option's name is Chinese, and a plain response body is
    // encoded as latin-1, which dies on those characters inside the client's
    // own request - where its catch-all turns it into a network failure.
    test('come along with the column that declares them', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'Page': {'id': 'title', 'type': 'title', 'name': 'Page'},
                  'Date': {'id': 'Cdlk', 'type': 'date', 'name': 'Date'},
                  'Rank': {'id': 'f', 'type': 'number', 'name': 'Rank'},
                  'Tags': {
                    'id': 'y',
                    'type': 'multi_select',
                    'name': 'Tags',
                    'multi_select': {
                      'options': [
                        {'id': 'a', 'name': '其他', 'color': 'Default'},
                        {'id': 'b', 'name': '诗歌', 'color': 'Pink'},
                        {'id': 'c', 'name': '小说', 'color': 'Brown'},
                      ],
                    },
                  },
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.types['Tags'], 'multi_select');
      expect(schema.columns['Tags']!.options, ['其他', '诗歌', '小说']);
      expect(schema.optionWords, {
        'Tags': {'其他', '诗歌', '小说'},
      });
    });

    test('are read from a status column by the same shape', () async {
      // A status column is a selecting column with its settings under another
      // key. A client that asked "is this a select?" by type name would have to
      // be updated whenever Notion adds one; reading the shape needs no list.
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'State': {
                    'type': 'status',
                    'status': {
                      'options': [
                        {'name': 'Draft'},
                        {'name': 'Published'},
                      ],
                    },
                  },
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.optionWords, {
        'State': {'Draft', 'Published'},
      });
    });

    test('an empty list is an answer, and a missing one is not', () async {
      // The difference is the one a write plan decides on: a column that was
      // asked and offers nothing refuses every word, while a column whose
      // settings never arrived has simply not been asked.
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'Empty': {
                    'type': 'select',
                    'select': {'options': []},
                  },
                  'Unasked': {'type': 'select', 'select': {}},
                  'Date': {'type': 'date'},
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.columns['Empty']!.options, isEmpty);
      expect(schema.columns['Unasked']!.options, isNull);
      expect(schema.optionWords.keys, ['Empty']);
    });

    test('an unnamed option is skipped and the column is kept', () async {
      // Losing the column would answer "no such column" to a reader asking
      // about one that exists, so only the unusable word is dropped.
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'Tags': {
                    'type': 'multi_select',
                    'multi_select': {
                      'options': [
                        {'name': '诗歌'},
                        {'color': 'Gray'},
                        {'name': ''},
                        'not even a map',
                      ],
                    },
                  },
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.types['Tags'], 'multi_select');
      expect(schema.optionWords, {
        'Tags': {'诗歌'},
      });
    });

    test('settings that are not a list carry no answer', () async {
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'Odd': {'type': 'select', 'select': 'oops'},
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.types, {'Odd': 'select'});
      expect(schema.optionWords, isEmpty);
    });

    test('a relation column describes itself without any words', () async {
      // This is the answer the workspace actually gives: a relation nests a
      // settings object that has its own `type` key. The column's type is the
      // one at the column level, and a client that read the inner one would
      // report a relation as `single_property`.
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'English': {
                    'id': '%3DOJQ',
                    'type': 'relation',
                    'name': 'English',
                    'description': null,
                    'relation': {
                      'database_id': 'b1b40d23',
                      'limit': null,
                      'type': 'single_property',
                      'single_property': <String, dynamic>{},
                    },
                  },
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.types['English'], 'relation');
      expect(schema.optionWords, isEmpty);
    });

    test('the words keep the order the table lists them in', () async {
      // A settings screen lists the words in the order the workspace put them,
      // so sorting here would be an opinion the table never asked for.
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'Tags': {
                    'type': 'multi_select',
                    'multi_select': {
                      'options': [
                        {'id': '<o:m', 'name': '其他', 'color': 'orange'},
                        {'id': 'h<=:', 'name': '诗歌', 'color': 'purple'},
                        {'id': 'vy]c', 'name': '小说', 'color': 'blue'},
                      ],
                    },
                  },
                },
              }),
            ),
            200,
          ),
        ),
      );

      final schema = await harness.client.readPropertyColumns(
        dataSourceId: 'ds-1',
      );

      expect(schema.columns['Tags']!.options, ['其他', '诗歌', '小说']);
    });

    test('cost one request, whatever the table holds', () async {
      final seen = <http.Request>[];
      final harness = _Harness.create(
        MockClient((request) async {
          seen.add(request);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'properties': {
                  'Tags': {
                    'type': 'multi_select',
                    'multi_select': {
                      'options': [
                        {'name': '诗歌'},
                      ],
                    },
                  },
                },
              }),
            ),
            200,
          );
        }),
      );

      await harness.client.readPropertyColumns(dataSourceId: 'ds-1');

      expect(seen, hasLength(1));
    });
  });

  group('an answer that is not JSON', () {
    test('is a parse failure, not an empty result', () async {
      final harness = _Harness.create(
        MockClient((request) async => http.Response('<html>nope</html>', 200)),
      );

      await expectLater(
        harness.client.readWorkspace(),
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

  group('an answer that is not in English', () {
    test('is read as UTF-8, whatever the content type says', () async {
      // The content type here says plain text on purpose: a proxy that
      // rewrites it, or a transport that does not set one, must not turn a
      // Chinese title into mojibake. Notion's API answers JSON, and JSON is
      // UTF-8 by definition (RFC 8259).
      final body = utf8.encode(
        jsonEncode({
          'results': [
            {'id': 'page-1', 'name': '第一篇'},
          ],
          'has_more': false,
        }),
      );
      final harness = _Harness.create(
        MockClient(
          (request) async => http.Response.bytes(
            body,
            200,
            headers: {'content-type': 'text/plain'},
          ),
        ),
      );

      final page = await harness.client.queryDataSource(dataSourceId: 'ds-1');

      expect(page.results.single['name'], '第一篇');
    });
  });
}
