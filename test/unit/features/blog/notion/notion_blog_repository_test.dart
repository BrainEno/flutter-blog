import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/common/entities/image_upload.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/features/blog/data/repositories/notion_blog_repository.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A page as Notion writes it.
Map<String, dynamic> _page({
  String id = 'page-1',
  String title = '一篇文章',
  Map<String, dynamic> properties = const {},
}) => <String, dynamic>{
  'id': id,
  'object': 'page',
  'created_by': {'id': 'user-1'},
  'last_edited_time': '2026-12-01T00:00:00.000Z',
  'properties': <String, dynamic>{
    'Name': {
      'id': 'title',
      'type': 'title',
      'title': [
        {'plain_text': title, 'href': null},
      ],
    },
    ...properties,
  },
};

/// A block as Notion writes it.
Map<String, dynamic> _paragraph(String text) => {
  'id': 'b1',
  'type': 'paragraph',
  'has_children': false,
  'paragraph': {
    'rich_text': [
      {'plain_text': text, 'href': null},
    ],
  },
};

/// A transport that answers the three requests a read makes.
http.BaseClient _transport({
  List<Map<String, dynamic>> rows = const [],
  String? nextCursor,
  Map<String, dynamic>? page,
  List<Map<String, dynamic>> blocks = const [],
  String? requestStatusIncomplete,
}) {
  return MockClient((request) async {
    final path = request.url.path;
    if (path.startsWith('/v1/data_sources/') && path.endsWith('/query')) {
      return http.Response(
        jsonEncode({
          'results': rows,
          'has_more': nextCursor != null,
          'next_cursor': ?nextCursor,
          if (requestStatusIncomplete != null)
            'request_status': {'incomplete_reason': requestStatusIncomplete},
        }),
        200,
      );
    }
    if (path.startsWith('/v1/pages/')) {
      return http.Response(jsonEncode(page ?? _page()), 200);
    }
    if (path.startsWith('/v1/blocks/')) {
      return http.Response(
        jsonEncode({'results': blocks, 'has_more': false}),
        200,
      );
    }
    return http.Response('{"object":"error"}', 404);
  });
}

NotionBlogRepository _repositoryFor(
  http.BaseClient transport, {
  String dataSourceId = 'ds-1',
  NotionPropertyMap properties = const NotionPropertyMap(),
}) => NotionBlogRepository(
  client: NotionClient(
    baseUrl: Uri.parse('https://api.notion.com'),
    readToken: () async => 'ntn_test_token',
    httpClient: transport,
    delay: (_) async {},
  ),
  dataSourceId: dataSourceId,
  mapper: NotionArticleMapper(properties: properties),
);

/// The failure an answer carries, or null when it succeeded.
Failure? _failureOf(Either<Failure, dynamic> answer) =>
    answer.fold<Failure?>((failure) => failure, (_) => null);

/// The value an answer carries; a failure here fails the test.
T _valueOf<T>(Either<Failure, T> answer) =>
    answer.getOrElse((f) => throw StateError('本该成功: ${f.code}'));

void main() {
  test('DIAGNOSTIC', () async {
    final parts = <String>[];
    final requests = <String>[];
    final client = NotionClient(
      baseUrl: Uri.parse('https://api.notion.com'),
      readToken: () async => 'ntn_test_token',
      httpClient: MockClient((request) async {
        requests.add('${request.method} ${request.url} ${request.body}');
        final path = request.url.path;
        if (path.startsWith('/v1/data_sources/') && path.endsWith('/query')) {
          return http.Response(
            jsonEncode({
              'results': [_page(title: 'T')],
              'has_more': false,
            }),
            200,
          );
        }
        return http.Response('{"object":"error"}', 404);
      }),
      delay: (_) async {},
    );
    try {
      final answer = await client.queryDataSource(dataSourceId: 'ds-1');
      parts.add('clientOk=${answer.results.length}');
    } catch (error) {
      parts.add('clientErr=${error.runtimeType} $error');
    }
    parts.add('requests=$requests');
    try {
      final mapped = const NotionArticleMapper().map(page: _page(title: 'T'));
      parts.add('mapped=${mapped?.article.title}');
    } catch (error) {
      parts.add('mapErr=${error.runtimeType} $error');
    }
    final repository = _repositoryFor(_transport(rows: [_page(title: 'T')]));
    final answer = await repository.getAllBlogs(page: 1);
    parts.add('listCode=${_failureOf(answer)?.code}');
    parts.add('listMessage=${_failureOf(answer)?.message}');
    expect(parts.join(' || '), 'DIAGNOSTIC');
  });

  group('the list', () {
    test('is the pages of the data source', () async {
      final repository = _repositoryFor(
        _transport(
          rows: [
            _page(id: 'page-1', title: '第一篇'),
            _page(id: 'page-2', title: '第二篇'),
          ],
        ),
      );

      final answer = await repository.getAllBlogs(page: 1);

      expect(answer.isRight(), isTrue);
      final page = _valueOf(answer);
      expect(page.blogs.map((b) => b.title), ['第一篇', '第二篇']);
      expect(page.source, BlogFeedSource.network);
      expect(page.blogs.first.source, ContentSourceId.notion);
    });

    test('hands the cursor back as it came', () async {
      final repository = _repositoryFor(
        _transport(rows: [_page()], nextCursor: 'cur_1'),
      );

      final answer = await repository.getAllBlogs(page: 1);

      expect(_valueOf(answer).nextCursor, 'cur_1');
    });

    test('leaves a draft out', () async {
      final repository = _repositoryFor(
        _transport(
          rows: [
            _page(id: 'page-1', title: '公开的'),
            _page(
              id: 'page-2',
              title: '草稿',
              properties: {
                'Status': {
                  'id': 'status',
                  'type': 'select',
                  'select': {'id': 'draft', 'name': 'Draft'},
                },
              },
            ),
          ],
        ),
      );

      final answer = await repository.getAllBlogs(page: 1);

      expect(_valueOf(answer).blogs.map((b) => b.title), ['公开的']);
    });

    test('says so when the answer is not the whole answer', () async {
      final repository = _repositoryFor(
        _transport(
          rows: [_page()],
          requestStatusIncomplete: 'row_limit_exceeded',
        ),
      );

      final answer = await repository.getAllBlogs(page: 1);

      expect(_valueOf(answer).incompleteReason, 'row_limit_exceeded');
    });

    test('is never served from the local cache', () async {
      final repository = _repositoryFor(_transport());

      final answer = await repository.getAllBlogs(
        page: 1,
        source: BlogFeedSource.cache,
      );

      expect(answer.isLeft(), isTrue);
      expect(_failureOf(answer)?.code, 'source.unsupported');
    });

    test('a spent quota is a failure, not an empty list', () async {
      final repository = _repositoryFor(
        MockClient((request) async => http.Response('{}', 429)),
      );

      final answer = await repository.getAllBlogs(page: 1);

      expect(answer.isLeft(), isTrue);
      expect(_failureOf(answer)?.code, NotionApiException.codeRateLimited);
    });
  });

  group('one article', () {
    test('is the page and its body', () async {
      final repository = _repositoryFor(
        _transport(
          page: _page(title: '一篇'),
          blocks: [_paragraph('正文')],
        ),
      );

      final answer = await repository.getBlogById('page-1');

      final article = _valueOf(answer);
      expect(article.title, '一篇');
      expect(article.content, contains('正文'));
      expect(article.source, ContentSourceId.notion);
    });

    test('a page that is not an article is not one', () async {
      final repository = _repositoryFor(_transport(page: _page(title: '')));

      final answer = await repository.getBlogById('page-1');

      expect(answer.isLeft(), isTrue);
      expect(_failureOf(answer)?.code, 'notion.notAnArticle');
    });

    test('a page that is not there is not found', () async {
      final repository = _repositoryFor(
        MockClient((request) async => http.Response('{}', 404)),
      );

      final answer = await repository.getBlogById('page-1');

      expect(answer.isLeft(), isTrue);
      expect(_failureOf(answer)?.code, NotionApiException.codeNotFound);
    });
  });

  group('the search', () {
    test('asks the data source for the matching rows', () async {
      late Map<String, dynamic> body;
      final repository = _repositoryFor(
        MockClient((request) async {
          if (request.method == 'POST') {
            body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'results': [_page(title: '命中')],
                'has_more': false,
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );

      final answer = await repository.searchBlogs(' 命中 ');

      expect(_valueOf(answer), hasLength(1));
      expect(body['filter'], {
        'property': 'title',
        'title': {'contains': '命中'},
      });
    });

    test('filters on the title column the workspace named', () async {
      late Map<String, dynamic> body;
      final repository = _repositoryFor(
        MockClient((request) async {
          if (request.method == 'POST') {
            body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({'results': [], 'has_more': false}),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
        properties: const NotionPropertyMap(title: '文章标题'),
      );

      await repository.searchBlogs('命中');

      expect((body['filter'] as Map<String, dynamic>)['property'], '文章标题');
    });

    test('an empty query asks nothing', () async {
      var called = false;
      final repository = _repositoryFor(
        MockClient((request) async {
          called = true;
          return http.Response('{}', 500);
        }),
      );

      final answer = await repository.searchBlogs('   ');

      expect(answer.isRight(), isTrue);
      expect(_valueOf(answer), isEmpty);
      expect(called, isFalse);
    });
  });

  group('what this source cannot do', () {
    test('every write answers the same thing', () async {
      final repository = _repositoryFor(_transport());

      final codes = <String?>[
        _failureOf(
          await repository.uploadCover(
            image: ImageUpload(bytes: Uint8List.fromList([1, 2, 3])),
          ),
        )?.code,
        _failureOf(
          await repository.uploadBlog(
            title: 't',
            content: 'c',
            posterId: 'p',
            tags: const [],
          ),
        )?.code,
        _failureOf(await repository.deleteBlog('page-1'))?.code,
        _failureOf(await repository.getDeletedBlogs())?.code,
        _failureOf(await repository.restoreDeletedBlog('a-1'))?.code,
        _failureOf(
          await repository.editBlog(
            blogId: 'page-1',
            title: 't',
            content: 'c',
            tags: const [],
          ),
        )?.code,
        _failureOf(await repository.toggleLikeBlog('u', 'page-1'))?.code,
        _failureOf(await repository.isBlogLiked('u', 'page-1'))?.code,
        _failureOf(await repository.getUserLikedBlogs('u'))?.code,
        _failureOf(await repository.getRelatedArticles('page-1'))?.code,
      ];

      expect(codes, everyElement('source.unsupported'));
    });

    test('the reads this source does not have answer the same thing', () async {
      final repository = _repositoryFor(_transport());

      final codes = <String?>[
        _failureOf(
          await repository.getOnlineFeed(page: 1, kind: BlogFeedKind.latest),
        )?.code,
        _failureOf(await repository.resolveTag('flutter'))?.code,
        _failureOf(
          await repository.getArticlesByTag('flutter', offset: 0),
        )?.code,
        _failureOf(await repository.getOfflineLibrary())?.code,
        _failureOf(await repository.clearOfflineLibrary())?.code,
        _failureOf(await repository.getBlogsByUser('u'))?.code,
        _failureOf(
          await repository.getAuthorArticlePage(
            'u',
            kind: BlogFeedKind.latest,
            offset: 0,
          ),
        )?.code,
        _failureOf(await repository.getMyArticles(userId: 'u'))?.code,
        _failureOf(await repository.getMyArticleEditions(userId: 'u'))?.code,
      ];

      expect(codes, everyElement('source.unsupported'));
    });
  });
}
