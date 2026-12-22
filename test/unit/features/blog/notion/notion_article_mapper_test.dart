import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

/// A page as Notion writes it: an id, a title property and whatever else the
/// workspace put in the table.
Map<String, dynamic> _page({
  String id = 'page-1',
  String title = '一篇文章',
  Map<String, dynamic> properties = const {},
  String? lastEdited = '2026-12-01T00:00:00.000Z',
}) {
  return <String, dynamic>{
    'id': id,
    'object': 'page',
    'created_by': {'id': 'user-1'},
    'last_edited_time': lastEdited,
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
}

/// A date property.
Map<String, dynamic> _date(String value) => {
  'id': 'published',
  'type': 'date',
  'date': {'start': value, 'end': null},
};

/// A multi-select property.
Map<String, dynamic> _multiSelect(List<String> names) => {
  'id': 'tags',
  'type': 'multi_select',
  'multi_select': [
    for (final name in names) {'id': name, 'name': name, 'color': 'default'},
  ],
};

/// A text property.
Map<String, dynamic> _richText(String value) => {
  'id': 'x',
  'type': 'rich_text',
  'rich_text': [
    {'plain_text': value, 'href': null},
  ],
};

/// A checkbox property - what a real workspace uses for its publish flag.
Map<String, dynamic> _checkbox(bool value) => {
  'id': 'chk',
  'type': 'checkbox',
  'checkbox': value,
};

/// A property payload with no `type`, which is Notion being odd rather than the
/// author being wrong.
Map<String, dynamic> _untyped(Object? value) => {'id': 'weird', 'date': value};

void main() {
  group('the title', () {
    test('comes from the property Notion marks as the title', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page(title: '标题'));

      expect(mapped, isNotNull);
      expect(mapped!.article.title, '标题');
    });

    test('is the configured property when the workspace has one', () {
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(title: '文章标题'),
      );
      final mapped = mapper.map(
        page: _page(
          properties: {
            '文章标题': {
              'id': 't',
              'type': 'title',
              'title': [
                {'plain_text': '从配置来的标题'},
              ],
            },
          },
        ),
      );

      expect(mapped!.article.title, '从配置来的标题');
      expect(mapped.unmappedProperties, isNot(contains('文章标题')));
    });

    test('says so when the configured property is not there', () {
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(title: '不存在的列'),
      );
      final mapped = mapper.map(page: _page(title: '真正的标题'));

      expect(mapped!.unmappedProperties, contains('不存在的列'));
      expect(
        mapped.article.title,
        '真正的标题',
        reason: '读不到配置的那一列时，仍然该读 Notion 标出来的那一列',
      );
    });

    test('a page with no title is not an article', () {
      const mapper = NotionArticleMapper();
      final page = _page();
      (page['properties'] as Map<String, dynamic>).remove('Name');

      expect(mapper.map(page: page), isNull);
    });
  });

  group('the date', () {
    test('comes from the configured property', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(properties: {'Published': _date('2026-05-04')}),
      );

      expect(mapped!.article.updatedAt, DateTime.utc(2026, 5, 4));
      expect(mapped.authoredAt, DateTime.utc(2026, 5, 4));
      expect(mapped.article.authoredAt, DateTime.utc(2026, 5, 4));
      expect(mapped.unmappedProperties, isNot(contains('Published')));
    });

    test('preserves explicit timezone offsets in UTC', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {'Published': _date('2026-05-04T01:30:00+08:00')},
        ),
      );

      expect(mapped!.authoredAt, DateTime.utc(2026, 5, 3, 17, 30));
      expect(mapped.article.authoredAt, DateTime.utc(2026, 5, 3, 17, 30));
      expect(mapped.article.updatedAt, DateTime.utc(2026, 5, 3, 17, 30));
    });

    test('falls back to the last edit when the property is missing', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page());

      expect(mapped!.article.updatedAt, DateTime.utc(2026, 12, 1));
      expect(
        mapped.authoredAt,
        isNull,
        reason: '缺少日期栏时绝不能把 last_edited_time 当成作者日期',
      );
      expect(mapped.article.authoredAt, isNull);
      expect(
        mapped.unmappedProperties,
        contains('Published'),
        reason: '配了却没有的列要说出来，而不是悄悄用别的值',
      );
    });

    test('leaves authoredAt null when the date cell is empty', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Published': {'id': 'published', 'type': 'date', 'date': null},
          },
        ),
      );

      expect(mapped!.article.updatedAt, DateTime.utc(2026, 12, 1));
      expect(mapped.authoredAt, isNull);
      expect(mapped.article.authoredAt, isNull);
      expect(mapped.unmappedProperties, isNot(contains('Published')));
    });

    test('is not made up from the title', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page(title: '2026年5月4日的一篇'));

      expect(mapped!.article.updatedAt, DateTime.utc(2026, 12, 1));
      expect(mapped.authoredAt, isNull);
      expect(mapped.article.authoredAt, isNull);
    });
  });

  group('the tags', () {
    test('come from a multi-select property', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Tags': _multiSelect(['Flutter', 'Dart']),
          },
        ),
      );

      expect(mapped!.article.tags, ['Flutter', 'Dart']);
    });

    test('come from a select property too', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Tags': {
              'id': 'tags',
              'type': 'select',
              'select': {'id': 'flutter', 'name': 'Flutter'},
            },
          },
        ),
      );

      expect(mapped!.article.tags, ['Flutter']);
    });

    test('come from a text property the workspace wrote by hand', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(properties: {'Tags': _richText('Flutter, Dart , ')}),
      );

      expect(mapped!.article.tags, ['Flutter', 'Dart']);
    });

    test('are empty when the property is not there', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page());

      expect(mapped!.article.tags, isEmpty);
      expect(mapped.unmappedProperties, contains('Tags'));
    });
  });

  group('the summary', () {
    test('comes from the configured property', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(properties: {'Summary': _richText('一段摘要')}),
      );

      expect(mapped!.article.summary, '一段摘要');
    });

    test('is empty when the property is not there', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page());

      expect(mapped!.article.summary, isEmpty);
      expect(mapped.unmappedProperties, contains('Summary'));
    });
  });

  group('the slug', () {
    test("is the workspace's own slug when it has one", () {
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(slug: 'Slug'),
      );
      final mapped = mapper.map(
        page: _page(properties: {'Slug': _richText('my-slug')}),
      );

      expect(mapped!.slug, 'my-slug');
    });

    test('is never made up from the title', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page(title: '我的文章标题'));

      expect(mapped!.slug, isNull);
      expect(mapped.article.id, 'page-1', reason: '身份是 page id，不是从标题造出来的');
    });
  });

  group('the article it becomes', () {
    test('belongs to the Notion source', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page());

      expect(mapped!.article.source, ContentSourceId.notion);
      expect(mapped.article.ref.source, ContentSourceId.notion);
      expect(mapped.article.ref.id, 'page-1');
    });

    test('has no cover, because the Notion link expires', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page());

      expect(mapped!.article.imageUrl, isEmpty);
    });

    test('is a draft when the status says so', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Status': {
              'id': 'status',
              'type': 'select',
              'select': {'id': 'draft', 'name': 'Draft'},
            },
          },
        ),
      );

      expect(mapped!.article.isDraft, isTrue);
    });

    test('is not a draft when the status says published', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Status': {
              'id': 'status',
              'type': 'select',
              'select': {'id': 'published', 'name': 'Published'},
            },
          },
        ),
      );

      expect(mapped!.article.isDraft, isFalse);
    });

    test('names the editor it can prove', () {
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(page: _page());

      expect(mapped!.article.posterId, 'user-1');
    });
  });

  group('a column of the wrong kind', () {
    test('a date field pointed at a checkbox says so', () {
      // The real case: a blog database whose publish flag is a checkbox called
      // `Published`, which is exactly the name the default map looks for. The
      // column is there, so "找不到 Published" would be a lie; the date is not
      // there, so silence would leave the author staring at a modification time
      // presented as a publication date.
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(properties: {'Published': _checkbox(true)}),
      );

      expect(
        mapped!.article.updatedAt,
        DateTime.parse('2026-12-01T00:00:00.000Z'),
      );
      expect(mapped.unmappedProperties, isNot(contains('Published')));
      expect(mapped.propertyIssues, [
        const NotionPropertyIssue(
          field: 'date',
          name: 'Published',
          problem: NotionPropertyProblem.wrongType,
          foundType: 'checkbox',
        ),
      ]);
    });

    test(
      'pointing the same field at a real date column clears the problem',
      () {
        const mapper = NotionArticleMapper(
          properties: NotionPropertyMap(date: 'Date'),
        );
        final mapped = mapper.map(
          page: _page(
            properties: {
              'Published': _checkbox(true),
              'Date': _date('2026-03-04'),
            },
          ),
        );

        expect(mapped!.propertyIssues, isEmpty);
        expect(mapped.article.updatedAt, DateTime.utc(2026, 3, 4));
      },
    );

    test('a status column that is a checkbox is not given a polarity', () {
      // `Published: true` almost certainly means live and `Draft: true` almost
      // certainly means the opposite, and the only evidence is the column's
      // name. Guessing wrong publishes pages that were meant to stay home, so
      // the checkbox is reported instead of read.
      const mapper = NotionArticleMapper(
        // Date is switched off rather than left on its default, which is this same
        // column's name: the complaint under test is the status slot's.
        properties: NotionPropertyMap(date: '', status: 'Published'),
      );
      final mapped = mapper.map(
        page: _page(properties: {'Published': _checkbox(false)}),
      );

      expect(mapped!.article.isDraft, isFalse);
      expect(mapped.propertyIssues.single.field, 'status');
      expect(mapped.propertyIssues.single.foundType, 'checkbox');
    });

    test('a tags column that is a number leaves the tags empty', () {
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(tags: 'Rank'),
      );
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Rank': {'id': 'r', 'type': 'number', 'number': 7},
          },
        ),
      );

      expect(mapped!.article.tags, isEmpty);
      expect(
        mapped.propertyIssues.single.problem,
        NotionPropertyProblem.wrongType,
      );
      expect(mapped.propertyIssues.single.foundType, 'number');
    });

    test('a title column that is a text column keeps the marked title', () {
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(title: 'Excerpt'),
      );
      final mapped = mapper.map(
        page: _page(properties: {'Excerpt': _richText('一段摘要')}, title: '真标题'),
      );

      expect(mapped!.article.title, '真标题');
      expect(mapped.propertyIssues.single.field, 'title');
      // Not also reported as absent: the column exists, and that is the whole
      // content of the complaint. (The other fields do land in `unmapped` here -
      // this page has none of the default columns.)
      expect(mapped.unmappedProperties, isNot(contains('Excerpt')));
    });

    test('several wrong columns are reported in the order they are read', () {
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(
          date: 'Rank',
          tags: 'FeaturedImage',
          summary: 'Date',
        ),
      );
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Rank': {'id': 'r', 'type': 'number', 'number': 3},
            'FeaturedImage': {
              'id': 'f',
              'type': 'files',
              'files': [
                {
                  'name': 'a.png',
                  'type': 'file',
                  'file': {'url': 'x'},
                },
              ],
            },
            'Date': _date('2026-01-02'),
          },
        ),
      );

      expect(
        mapped!.propertyIssues.map((issue) => issue.field).toList(),
        <String>['date', 'tags', 'summary'],
      );
      // The summary slot got a date column, so it stays empty rather than
      // formatting a date as prose.
      expect(mapped.article.summary, isEmpty);
    });

    test('a payload that names no type is read as it always was', () {
      // Notion's oddity is not the author's misconfiguration, and a guard that
      // blames the reader for a payload it cannot classify is a guard that gets
      // switched off.
      const mapper = NotionArticleMapper();
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Published': _untyped({'start': '2026-05-06'}),
          },
        ),
      );

      expect(mapped!.propertyIssues, isEmpty);
      expect(mapped.article.updatedAt, DateTime.utc(2026, 5, 6));
    });

    test('a summary held by a title column is read as one', () {
      // The type table lets `summary` be a title, and the reader has to agree
      // or the check passes while the article shows nothing - the same silence
      // this round set out to end, arriving from the other direction.
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(summary: 'Headline'),
      );
      final mapped = mapper.map(
        page: _page(
          properties: {
            'Headline': {
              'id': 'h',
              'type': 'title',
              'title': [
                {'plain_text': '一句摘要', 'href': null},
              ],
            },
          },
        ),
      );

      expect(mapped!.article.summary, '一句摘要');
      expect(mapped.propertyIssues, isEmpty);
    });

    test('a field turned off is neither read nor complained about', () {
      // Off means the app stops looking, so it must not report the column it is no
      // longer asking for. An unset field is a different case - it keeps the
      // default name - and it is covered by the checks above.
      const mapper = NotionArticleMapper(
        properties: NotionPropertyMap(
          date: '',
          tags: '',
          status: '',
          summary: '',
          slug: '',
        ),
      );
      final mapped = mapper.map(page: _page());

      expect(mapped!.propertyIssues, isEmpty);
      expect(mapped.unmappedProperties, isEmpty);
      expect(mapped.article.updatedAt, isNotNull);
    });
  });
}
