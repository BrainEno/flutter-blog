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

/// A date column.
Map<String, dynamic> _date(String value) => {
  'id': 'dt',
  'type': 'date',
  'date': {'start': value, 'end': null},
};

/// A checkbox column, which is what a publish flag usually is.
Map<String, dynamic> _checkbox(bool value) => {
  'id': 'cb',
  'type': 'checkbox',
  'checkbox': value,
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
///
/// The answers say they are JSON, the way Notion says it. That is not
/// decoration: `http.Response` writes a body as Latin-1 unless the content
/// type says otherwise, and a Chinese title is not a Latin-1 character - so
/// a mock that stays quiet about the content type fails while encoding, and
/// the failure looks like a network error rather than a wrong mock.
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
        headers: {'content-type': 'application/json'},
      );
    }
    if (path.startsWith('/v1/pages/')) {
      return http.Response(
        jsonEncode(page ?? _page()),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (path.startsWith('/v1/blocks/')) {
      return http.Response(
        jsonEncode({'results': blocks, 'has_more': false}),
        200,
        headers: {'content-type': 'application/json'},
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

    test('counts what the rows could not read, once per column', () async {
      // The list is where a wrong column name costs the reader: an article
      // with no date and no line saying why. So the page answers with the
      // complaint counted, not repeated per row (ADR 0016).
      final repository = _repositoryFor(
        _transport(
          rows: [
            _page(id: 'a', properties: {'Published': _checkbox(true)}),
            _page(id: 'b', properties: {'Published': _checkbox(false)}),
          ],
        ),
      );

      final findings = _valueOf(
        await repository.getAllBlogs(page: 1),
      ).mappingFindings;

      final date = findings.firstWhere((f) => f.field == 'date');
      expect(date.name, 'Published');
      expect(date.problem, NotionPropertyProblem.wrongType);
      expect(date.foundType, 'checkbox');
      expect(date.rows, 2);
    });

    test('a draft is out of the list and still in the count', () async {
      // What a column holds is a fact about the table, and the reader of the
      // report is the person who configured it: leaving unpublished rows out
      // would make the number move with a filter instead of meaning anything.
      final repository = _repositoryFor(
        _transport(
          rows: [
            _page(
              id: 'a',
              title: '公开的',
              properties: {'Published': _checkbox(true)},
            ),
            _page(
              id: 'b',
              title: '草稿',
              properties: {
                'Published': _checkbox(true),
                'Status': {
                  'id': 'st',
                  'type': 'select',
                  'select': {'id': 'd', 'name': 'Draft'},
                },
              },
            ),
          ],
        ),
      );

      final page = _valueOf(await repository.getAllBlogs(page: 1));

      expect(page.blogs.map((blog) => blog.title), ['公开的']);
      final date = page.mappingFindings.firstWhere((f) => f.field == 'date');
      expect(date.rows, 2);
    });

    test('a row that never became an article contributes nothing', () async {
      // A page with no title is not an article, and the mapper answers null
      // before it reports anything - so the count is over the rows that were
      // read, which is the honest denominator and a known limit of this
      // report rather than a claim about the whole table.
      final untitled = <String, dynamic>{
        'id': 'page-2',
        'object': 'page',
        'created_by': {'id': 'user-1'},
        'last_edited_time': '2026-12-01T00:00:00.000Z',
        'properties': {
          'Name': {'id': 'title', 'type': 'title', 'title': <Object?>[]},
        },
      };
      final repository = _repositoryFor(
        _transport(
          rows: [
            _page(id: 'page-1', properties: {'Published': _checkbox(true)}),
            untitled,
          ],
        ),
      );

      final page = _valueOf(await repository.getAllBlogs(page: 1));

      expect(page.blogs, hasLength(1));
      final date = page.mappingFindings.firstWhere((f) => f.field == 'date');
      expect(date.rows, 1);
    });

    test('reports nothing when every asked-for column reads', () async {
      // The empty case is the one the reminder must never invent: a workspace
      // whose columns are named as mapped gets no notice at all, so the notice
      // stays a signal rather than furniture.
      final row = _page(properties: {'Published': _date('2026-12-01')});
      final repository = _repositoryFor(
        _transport(rows: [row]),
        properties: const NotionPropertyMap(
          date: 'Published',
          tags: '',
          status: '',
          summary: '',
        ),
      );

      final page = _valueOf(await repository.getAllBlogs(page: 1));

      expect(page.blogs, hasLength(1));
      expect(page.mappingFindings, isEmpty);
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
              headers: {'content-type': 'application/json'},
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
              headers: {'content-type': 'application/json'},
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
