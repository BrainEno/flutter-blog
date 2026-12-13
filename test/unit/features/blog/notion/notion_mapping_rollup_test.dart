import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_mapping_rollup.dart';
import 'package:flutter_test/flutter_test.dart';

/// A page as Notion writes it, with whatever columns the table has.
Map<String, dynamic> _page({
  String id = 'page-1',
  String title = '一篇文章',
  Map<String, dynamic> properties = const {},
}) {
  return <String, dynamic>{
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
}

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

/// A multi-select column.
Map<String, dynamic> _multiSelect(List<String> names) => {
  'id': 'ms',
  'type': 'multi_select',
  'multi_select': [
    for (final (index, name) in names.indexed) {'id': 'o$index', 'name': name},
  ],
};

/// A status column Notion would answer with, as a number: unreadable here.
Map<String, dynamic> _number(num value) => {
  'id': 'nb',
  'type': 'number',
  'number': value,
};

/// Maps rows with [readWith] and counts what they reported with [rollUpWith].
///
/// The two are the same map in the app - the repository rolls up with the map
/// its mapper read - and different here, because one rule of this file (a name
/// no slot claims is dropped) can only be shown by disagreeing maps.
List<NotionMappingFinding> _rollUp(
  List<Map<String, dynamic>> pages, {
  NotionPropertyMap readWith = const NotionPropertyMap(),
  NotionPropertyMap? rollUpWith,
}) {
  final articles = <NotionMappedArticle>[];
  for (final page in pages) {
    final mapped = NotionArticleMapper(properties: readWith).map(page: page);
    if (mapped != null) articles.add(mapped);
  }
  expect(articles.length, pages.length);
  return rollUpNotionMappingIssues(
    articles,
    properties: rollUpWith ?? readWith,
  );
}

NotionMappingFinding _finding(
  String field,
  String name,
  NotionPropertyProblem problem, {
  int rows = 1,
  String? foundType,
}) {
  return NotionMappingFinding(
    issue: NotionPropertyIssue(
      field: field,
      name: name,
      problem: problem,
      foundType: foundType,
    ),
    rows: rows,
  );
}

void main() {
  group('rolling rows up', () {
    test('says one column once, with how many rows said it', () {
      // The real workspace: `Published` is a checkbox and the app was told to
      // read the publication date from it. Every row says the same thing, so
      // the report is one line that carries a number rather than one line per
      // article - which is the reason this rollup exists (ADR 0016).
      final findings = _rollUp([
        _page(id: 'a', properties: {'Published': _checkbox(true)}),
        _page(id: 'b', properties: {'Published': _checkbox(false)}),
        _page(id: 'c', properties: {'Published': _checkbox(true)}),
      ]);

      final date = findings.firstWhere((f) => f.field == 'date');
      expect(date.name, 'Published');
      expect(date.problem, NotionPropertyProblem.wrongType);
      expect(date.foundType, 'checkbox');
      expect(date.rows, 3);
      // The default map also asks for Tags, Status and Summary, and this table
      // has none of them by those names: four columns, four lines, three rows
      // each. Nothing here is counted twice because a row is long.
      expect(findings, hasLength(4));
      expect(findings.every((f) => f.rows == 3), isTrue);
    });

    test('is empty when every column the map asks for reads', () {
      final findings = _rollUp(
        [
          _page(
            properties: {
              'Published': _date('2026-12-01'),
              'Tags': _multiSelect(['标签']),
            },
          ),
        ],
        readWith: const NotionPropertyMap(
          date: 'Published',
          tags: 'Tags',
          status: '',
          summary: '',
        ),
      );

      expect(findings, isEmpty);
    });

    test('gives an absent column back the slot that asked for it', () {
      // A page reports a missing column by name alone, and a name is not
      // something a reader can act on without the slot behind it.
      final findings = _rollUp(
        [_page()],
        readWith: const NotionPropertyMap(date: '', tags: '', summary: ''),
      );

      expect(findings, hasLength(1));
      expect(findings.single.field, 'status');
      expect(findings.single.name, 'Status');
      expect(findings.single.problem, NotionPropertyProblem.absent);
      expect(findings.single.rows, 1);
    });

    test('keeps a missing column and an unreadable one as two lines', () {
      final findings = _rollUp(
        [_page(properties: {'Published': _checkbox(true)})],
        readWith: const NotionPropertyMap(
          date: 'Published',
          tags: 'Tags',
          status: 'Status',
          summary: '',
        ),
      );

      expect(findings.map((f) => f.problem).toSet(), {
        NotionPropertyProblem.wrongType,
        NotionPropertyProblem.absent,
      });
      expect(
        findings.firstWhere((f) => f.name == 'Published').problem,
        NotionPropertyProblem.wrongType,
      );
      expect(
        findings.firstWhere((f) => f.name == 'Status').problem,
        NotionPropertyProblem.absent,
      );
    });

    test('counts one row once per slot when two slots share a name', () {
      // `unmappedProperties` appends per slot, so one row missing a column two
      // slots asked for carries the same name twice. That is one row each, not
      // two rows of one problem.
      final findings = _rollUp(
        [_page()],
        readWith: const NotionPropertyMap(
          date: '',
          status: '',
          tags: 'Status',
          summary: 'Status',
        ),
      );

      expect(findings, hasLength(2));
      expect(findings.map((f) => f.field).toList(), ['tags', 'summary']);
      expect(findings.every((f) => f.rows == 1), isTrue);
    });

    test('drops a name no slot of the map claims', () {
      // Naming a slot for an unclaimed name would point a reader at a setting
      // they never made. The other names of the same row are still reported.
      final findings = _rollUp(
        [_page()],
        rollUpWith: const NotionPropertyMap(status: 'State'),
      );

      expect(findings.any((f) => f.name == 'Status'), isFalse);
      expect(
        findings.map((f) => f.field),
        containsAll(['date', 'tags', 'summary']),
      );
    });

    test('orders by the slot order the app declares', () {
      final findings = _rollUp(
        [
          _page(
            properties: {
              'Status': _number(3),
              'Published': _checkbox(true),
            },
          ),
        ],
        readWith: const NotionPropertyMap(
          date: 'Published',
          tags: '',
          status: 'Status',
          summary: '',
        ),
      );

      expect(findings.map((f) => f.field).toList(), ['date', 'status']);
    });
  });

  group('merging pages', () {
    test('adds a new page’s rows to the same line', () {
      final first = _rollUp([
        _page(id: 'a', properties: {'Published': _checkbox(true)}),
      ]);
      final second = _rollUp([
        _page(id: 'b', properties: {'Published': _checkbox(true)}),
        _page(id: 'c', properties: {'Published': _checkbox(false)}),
      ]);

      final merged = mergeNotionMappingFindings(first, second);

      final date = merged.firstWhere((f) => f.field == 'date');
      expect(date.rows, 3);
      // Merging does not invent a line: the same four columns of the default
      // map, counted over five rows now.
      expect(merged, hasLength(4));
      expect(merged.every((f) => f.rows == 3), isTrue);
    });

    test('keeps counting a column the later page reads fine', () {
      // The count is over the rows the reader is looking at. A page whose rows
      // read correctly adds nothing to the line; it does not subtract either.
      final first = _rollUp([
        _page(id: 'a', properties: {'Published': _checkbox(true)}),
      ]);
      final second = _rollUp(
        [_page(id: 'b', properties: {'Published': _date('2026-01-01')})],
        readWith: const NotionPropertyMap(status: '', tags: '', summary: ''),
      );

      final merged = mergeNotionMappingFindings(first, second);

      expect(merged.firstWhere((f) => f.field == 'date').rows, 1);
    });

    test('answers the other side when one side is empty', () {
      final findings = _rollUp([_page()]);

      expect(mergeNotionMappingFindings(const [], findings), findings);
      expect(mergeNotionMappingFindings(findings, const []), findings);
    });

    test('sorts a slot that changed its mind', () {
      // Reachable the way a configuration changes: an earlier page was read
      // with one column name and a later page with another, so the same slot
      // now has two lines, and their order must not depend on which page came
      // first.
      final absent = [
        _finding('date', 'Excerpt', NotionPropertyProblem.absent),
      ];
      final wrongType = [
        _finding(
          'date',
          'Published',
          NotionPropertyProblem.wrongType,
          foundType: 'checkbox',
        ),
      ];

      final merged = mergeNotionMappingFindings(absent, wrongType);

      expect(merged.map((f) => f.name).toList(), ['Excerpt', 'Published']);
      final reversed = mergeNotionMappingFindings(wrongType, absent);
      expect(reversed.map((f) => f.name).toList(), ['Excerpt', 'Published']);
    });
  });

  group('a finding', () {
    test('carries its issue and reads through it', () {
      const issue = NotionPropertyIssue(
        field: 'tags',
        name: 'Tags',
        problem: NotionPropertyProblem.absent,
      );
      const finding = NotionMappingFinding(issue: issue, rows: 4);

      expect(finding.field, 'tags');
      expect(finding.name, 'Tags');
      expect(finding.problem, NotionPropertyProblem.absent);
      expect(finding.foundType, isNull);
      const same = NotionMappingFinding(issue: issue, rows: 4);
      const other = NotionMappingFinding(issue: issue, rows: 5);
      expect(finding, same);
      expect(finding, isNot(other));
    });
  });
}
