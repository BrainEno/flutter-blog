import 'dart:convert';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/notion/notion_api_client.dart';
import 'package:belog/features/blog/data/notion/notion_connection_manager.dart'
    hide NotionConnectionState;
import 'package:belog/features/blog/data/notion/notion_token_store.dart';
import 'package:belog/features/blog/domain/notion/notion_connection_port.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The Notion transport, against a mock HTTP client.
///
/// No test here touches the network: every request is answered by [MockClient],
/// which is what makes these assertions about the *protocol* - the pinned
/// version, the page-size cap, the rate-limit answer, the 401 classification -
/// rather than about anything Notion actually did.
void main() {
  final requests = <http.Request>[];
  late NotionApiClient client;

  NotionApiClient build(
    Future<http.Response> Function(http.Request request) answer, {
    String token = 'ntn_test-token',
  }) {
    requests.clear();
    final httpClient = MockClient((request) async {
      requests.add(request);
      return answer(request);
    });
    return NotionApiClient(
      token: token,
      httpClient: httpClient,
      rateLimiter: NotionRateLimiter(maxRequestsPerMinute: 1000),
    );
  }

  setUp(() => client = build((_) async => http.Response('{}', 200)));
  tearDown(() => client.close());

  http.Response json(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  test('every request pins the version and the bearer token', () async {
    client = build(
      (_) async => json({
        'id': 'u1',
        'name': 'Bot',
        'type': 'bot',
        'bot': {'workspace_name': 'My workspace'},
      }),
    );
    final identity = await client.me();
    expect(identity.workspaceName, 'My workspace');
    final request = requests.single;
    expect(request.headers['Notion-Version'], '2026-03-11');
    expect(request.headers['Authorization'], 'Bearer ntn_test-token');
  });

  test('data sources are searched, not assumed', () async {
    client = build(
      (_) async => json({
        'results': [
          {
            'object': 'data_source',
            'id': 'ds-1',
            'title': [
              {'plain_text': 'Articles'},
            ],
            'parent': {'database_id': 'db-1'},
          },
        ],
        'has_more': false,
      }),
    );
    final sources = await client.searchDataSources();
    expect(sources.single.id, 'ds-1');
    expect(sources.single.title, 'Articles');
    expect(sources.single.databaseId, 'db-1');
    final body = jsonDecode(requests.single.body) as Map;
    expect(body['filter'], {'property': 'object', 'value': 'data_source'});
  });

  test('the schema read discovers property types and select options', () async {
    client = build(
      (_) async => json({
        'id': 'ds-1',
        'properties': {
          'Name': {'id': 'title', 'type': 'title', 'title': {}},
          'Tags': {
            'id': 'p2',
            'type': 'multi_select',
            'multi_select': {
              'options': [
                {'name': 'draft'},
                {'name': 'notes'},
              ],
            },
          },
          'Computed': {'id': 'p3', 'type': 'formula', 'formula': {}},
        },
      }),
    );
    final schema = await client.dataSourceSchema('ds-1');
    expect(schema.titleProperty?.name, 'Name');
    expect(schema.property('Tags')?.options, ['draft', 'notes']);
    expect(schema.property('Computed')?.isWritable, isFalse);
  });

  test(
    'a query asks for a bounded page and reports whether it is complete',
    () async {
      client = build(
        (_) async => json({
          'results': [
            {'id': 'page-1', 'last_edited_time': '2026-01-01T00:00:00.000Z'},
          ],
          'has_more': true,
          'next_cursor': 'cursor-2',
        }),
      );
      final page = await client.queryDataSource('ds-1', pageSize: 100);
      expect(page.pages.single.id, 'page-1');
      expect(page.hasMore, isTrue);
      expect(page.nextCursor, 'cursor-2');
      expect(page.isComplete, isFalse);
      final body = jsonDecode(requests.single.body) as Map;
      expect(body['page_size'], 100);
    },
  );

  test('a page size above the documented cap is clamped', () async {
    client = build((_) async => json({'results': [], 'has_more': false}));
    await client.queryDataSource('ds-1', pageSize: 500);
    final body = jsonDecode(requests.single.body) as Map;
    expect(body['page_size'], lessThanOrEqualTo(100));
  });

  test(
    'a 401 is classified as authorization, not as a generic failure',
    () async {
      client = build(
        (_) async => json({
          'object': 'error',
          'code': 'unauthorized',
          'message': 'API token is invalid.',
        }, status: 401),
      );
      await expectLater(
        client.me(),
        throwsA(
          isA<NotionApiException>().having(
            (error) => error.code,
            'code',
            NotionErrorCode.unauthorized,
          ),
        ),
      );
      final failure = NotionConnectionManager.notionFailure(
        const NotionApiException(NotionErrorCode.unauthorized, 'nope'),
      );
      expect(failure.kind, FailureKind.auth);
    },
  );

  test('a 404 is "not found", which the sync treats as deleted', () async {
    client = build(
      (_) async =>
          json({'object': 'error', 'code': 'object_not_found'}, status: 404),
    );
    await expectLater(
      client.getPage('page-9'),
      throwsA(
        isA<NotionApiException>().having(
          (error) => error.code,
          'code',
          NotionErrorCode.notFound,
        ),
      ),
    );
  });

  test('a 429 is retried and then succeeds', () async {
    var attempts = 0;
    client = build((_) async {
      attempts += 1;
      if (attempts == 1) {
        return http.Response(
          jsonEncode({'code': 'rate_limited'}),
          429,
          headers: {'retry-after': '0'},
        );
      }
      return json({
        'id': 'u1',
        'name': 'Bot',
        'type': 'bot',
        'bot': {'workspace_name': 'W'},
      });
    });
    final identity = await client.me();
    expect(identity.workspaceName, 'W');
    expect(attempts, 2);
  });

  test('an empty token fails before any request is sent', () async {
    client = build((_) async => json({}), token: '');
    await expectLater(client.me(), throwsA(isA<NotionApiException>()));
    expect(requests, isEmpty);
  });

  test('a page is created under a data source, not a database', () async {
    client = build(
      (_) async => json({
        'id': 'page-new',
        'last_edited_time': '2026-02-02T00:00:00.000Z',
        'properties': {
          'Name': {
            'type': 'title',
            'title': [
              {'plain_text': 'Hello'},
            ],
          },
        },
      }),
    );
    final page = await client.createPage(
      dataSourceId: 'ds-1',
      properties: {
        'Name': {
          'title': [
            {
              'text': {'content': 'Hello'},
            },
          ],
        },
      },
    );
    expect(page.id, 'page-new');
    final body = jsonDecode(requests.single.body) as Map;
    expect(body['parent'], {'data_source_id': 'ds-1'});
  });

  test('block children are paginated and bounded', () async {
    var page = 0;
    client = build((_) async {
      page += 1;
      return json({
        'results': [
          {
            'id': 'b-$page',
            'type': 'paragraph',
            'paragraph': {
              'rich_text': [
                {'plain_text': 'text $page'},
              ],
            },
          },
        ],
        'has_more': page < 3,
        'next_cursor': page < 3 ? 'c$page' : null,
      });
    });
    final children = await client.blockChildren('page-1');
    expect(children.blocks, hasLength(3));
    expect(children.complete, isTrue);
    expect(requests, hasLength(3));
  });

  test('a malformed body is a server failure, not a crash', () async {
    client = build((_) async => http.Response('not json', 200));
    await expectLater(client.me(), throwsA(isA<NotionApiException>()));
  });

  group('the connection manager', () {
    test(
      'restores nothing and stays disconnected with an empty store',
      () async {
        final manager = NotionConnectionManager(
          store: MemoryNotionTokenStore(),
        );
        await manager.restore();
        expect(manager.state, NotionConnectionState.disconnected);
        expect(manager.hasToken, isFalse);
      },
    );

    test('a stored connection is restored without any request', () async {
      final store = MemoryNotionTokenStore(
        const NotionConnection(token: 'ntn_abc', workspaceName: 'Workspace'),
      );
      final manager = NotionConnectionManager(store: store);
      await manager.restore();
      expect(manager.state, NotionConnectionState.connected);
      expect(manager.connection?.workspaceName, 'Workspace');
    });

    test(
      'a rejected token keeps the connection but blocks the source',
      () async {
        final manager = NotionConnectionManager(
          store: MemoryNotionTokenStore(
            const NotionConnection(token: 'ntn_abc'),
          ),
        );
        await manager.restore();
        manager.markRejected(
          const NotionApiException(NotionErrorCode.unauthorized, '401'),
        );
        expect(manager.state, NotionConnectionState.rejected);
        expect(
          manager.hasToken,
          isTrue,
          reason: 'the author can see what died',
        );
      },
    );

    test('disconnecting clears only the Notion slot', () async {
      final store = MemoryNotionTokenStore(
        const NotionConnection(token: 'ntn_abc'),
      );
      final manager = NotionConnectionManager(store: store);
      await manager.restore();
      await manager.disconnect();
      expect(manager.state, NotionConnectionState.disconnected);
      expect(store.connection, isNull);
    });

    test('a token shape check rejects obvious non-tokens', () {
      expect(NotionConnectionManager.looksLikeNotionToken('ntn_abc'), isTrue);
      expect(
        NotionConnectionManager.looksLikeNotionToken('secret_abc'),
        isTrue,
      );
      expect(NotionConnectionManager.looksLikeNotionToken('hello'), isFalse);
      expect(NotionConnectionManager.looksLikeNotionToken(''), isFalse);
    });
  });
}
