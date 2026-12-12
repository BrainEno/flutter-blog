import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_property_mapping.dart';
import 'package:flutter_test/flutter_test.dart';

/// The table-de half of the mapping: what a column is allowed to be, and what a
/// real table actually declares.
///
/// The schema below is the shape one real workspace was found to have (its
/// column names and types; none of its content). It is worth pinning because it
/// disagrees with the defaults in one place that matters: the column named
/// `Published` is a checkbox, and `Published` is exactly the name the default
/// map reads the article's date from.
void main() {
  const realTable = <String, String>{
    'Page': 'title',
    'Rank': 'number',
    'Date': 'date',
    'Published': 'checkbox',
    'Tags': 'multi_select',
    'Excerpt': 'rich_text',
    'Slug': 'rich_text',
    'FeaturedImage': 'files',
    'English': 'relation',
    'Sub-item': 'relation',
    'Parent item': 'relation',
  };

  group('the types a field can be read from', () {
    test('each field names the shapes its reader understands', () {
      expect(notionPropertyTypesFor('date'), <String>{'date'});
      expect(notionPropertyTypesFor('tags'), <String>{
        'multi_select',
        'select',
        'rich_text',
      });
      expect(notionPropertyTypesFor('status'), <String>{'select', 'status'});
      expect(notionPropertyTypesFor('author'), <String>{'rich_text', 'people'});
      expect(notionPropertyTypesFor('summary'), <String>{'rich_text', 'title'});
      expect(notionPropertyTypesFor('slug'), <String>{
        'rich_text',
        'select',
        'formula',
      });
      expect(notionPropertyTypesFor('title'), <String>{'title'});
    });

    test('a checkbox is not a status, on purpose', () {
      // Polarity has to come from somewhere, and the only candidate is the
      // column's name. See `NotionArticleMapper._isDraft`.
      expect(notionPropertyTypesFor('status'), isNot(contains('checkbox')));
    });

    test('an unknown field accepts nothing', () {
      // A typo in a caller's field name has to fail closed. An empty set means
      // every column of that field is reported, which is loud; a null would
      // mean every column passes, which is silent.
      expect(notionPropertyTypesFor('posted_at'), isEmpty);
      expect(notionPropertyTypesFor(''), isEmpty);
    });

    test('the field list is the order a settings screen shows', () {
      expect(notionPropertyFields, [
        'title',
        'slug',
        'date',
        'tags',
        'status',
        'summary',
        'author',
      ]);
    });
  });

  group('checking a map against the table', () {
    test(
      'the defaults against a real table report the checkbox and two gaps',
      () {
        final issues = checkNotionPropertyMap(columnTypes: realTable);

        expect(issues, [
          // Asked for by name, and the name is taken by something unreadable.
          const NotionPropertyIssue(
            field: 'date',
            name: 'Published',
            problem: NotionPropertyProblem.wrongType,
            foundType: 'checkbox',
          ),
          // Asked for, and this table never had them.
          const NotionPropertyIssue(
            field: 'status',
            name: 'Status',
            problem: NotionPropertyProblem.absent,
          ),
          const NotionPropertyIssue(
            field: 'summary',
            name: 'Summary',
            problem: NotionPropertyProblem.absent,
          ),
        ]);
      },
    );

    test('the same table reads clean once the names are fixed', () {
      const map = NotionPropertyMap(
        date: 'Date',
        summary: 'Excerpt',
        status: '',
        slug: 'Slug',
      );

      expect(checkNotionPropertyMap(columnTypes: realTable, map: map), isEmpty);
    });

    test('a field that was never configured is not a problem', () {
      // The app may not know this workspace's title column, and it may not care
      // who wrote the page. Complaining about a name nobody typed would teach
      // the reader to ignore the check.
      const map = NotionPropertyMap(title: null, author: null, summary: null);

      final issues = checkNotionPropertyMap(columnTypes: realTable, map: map);

      expect(issues.map((issue) => issue.field), isNot(contains('title')));
      expect(issues.map((issue) => issue.field), isNot(contains('author')));
    });

    test('a field turned off is not a problem either', () {
      expect(
        checkNotionPropertyMap(
          columnTypes: realTable,
          map: const NotionPropertyMap(
            date: '',
            tags: '',
            status: '',
            summary: '',
          ),
        ),
        isEmpty,
      );
    });

    test('an empty table says every named column is missing', () {
      final issues = checkNotionPropertyMap(columnTypes: const {});

      expect(issues.length, 4);
      expect(
        issues.every((issue) => issue.problem == NotionPropertyProblem.absent),
        isTrue,
      );
    });

    test('a relation column cannot be a date, however much one wishes', () {
      expect(
        checkNotionPropertyMap(
          columnTypes: const {'Date': 'relation'},
          map: const NotionPropertyMap(
            date: 'Date',
            tags: '',
            status: '',
            summary: '',
          ),
        ).single.problem,
        NotionPropertyProblem.wrongType,
      );
    });
  });

  group('the stored form of a map', () {
    test('a field the device never wrote keeps its default name', () {
      final map = notionPropertyMapFromFields(const {'tags': '分类'});

      expect(map.tags, '分类');
      expect(map.date, 'Published');
      expect(map.summary, 'Summary');
      expect(map.status, 'Status');
    });

    test('a field written as empty is turned off, not defaulted', () {
      // The distinction a settings screen needs: clearing Summary has to mean
      // "stop looking", or the field comes back on its own the next launch.
      final map = notionPropertyMapFromFields(const {'summary': ''});

      expect(map.summary, '');
      expect(
        checkNotionPropertyMap(
          columnTypes: const {'Page': 'title'},
          map: map,
        ).where((issue) => issue.field == 'summary'),
        isEmpty,
      );
    });

    test('whitespace is not a column name', () {
      final map = notionPropertyMapFromFields(const {'date': '   '});

      expect(map.date, '');
    });

    test('only what differs from the defaults is written back', () {
      final fields = notionPropertyMapToFields(
        const NotionPropertyMap(date: 'Date', tags: 'Tags'),
      );

      expect(fields, {'date': 'Date'});
    });

    test('a name that happens to equal the default is not stored', () {
      // Storing it would freeze the default: a later change to the default
      // would never reach this device, and the device would say it had been
      // configured when nobody configured it.
      final fields = notionPropertyMapToFields(const NotionPropertyMap());

      expect(fields, isEmpty);
    });

    test('a round trip through storage keeps the decisions', () {
      const map = NotionPropertyMap(
        date: 'Date',
        tags: '',
        status: 'State',
        summary: 'Excerpt',
        slug: 'Slug',
      );

      final back = notionPropertyMapFromFields(notionPropertyMapToFields(map));

      expect(back.date, 'Date');
      expect(back.tags, '');
      expect(back.status, 'State');
      expect(back.summary, 'Excerpt');
      expect(back.slug, 'Slug');
      expect(back.title, isNull);
      expect(back.author, isNull);
    });
  });
}
