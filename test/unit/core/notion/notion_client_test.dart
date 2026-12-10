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
