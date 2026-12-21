import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/blog/data/notion/notion_write_payload.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:flutter_test/flutter_test.dart';

/// The workspace this app reads, as a write plan sees it. Names and types only
/// (the schema was read on 2026-12-13); the point of these tests is what a
/// write body would carry, which is a question about the table's shape.
const _realTable = <String, String>{
  'Excerpt': 'rich_text',
  'Date': 'date',
  'Published': 'checkbox',
  'FeaturedImage': 'files',
  'Slug': 'rich_text',
  'Rank': 'number',
  'Tags': 'multi_select',
  'Page': 'title',
};

const _realTagOptions = <String, Set<String>>{
  'Tags': {'其他', '诗歌', '小说'},
};

/// The map that names the columns this table actually has.
const _fixedMap = NotionPropertyMap(
  date: 'Date',
  summary: 'Excerpt',
  slug: 'Slug',
);

const _content = NotionWriteContent(
  title: '一首诗',
  slug: 'yi-pian',
  summary: '一句导语',
  tags: ['诗歌', '小说'],
  authorName: 'Brain Eno',
  date: null,
);

NotionWritePlan _plan({
  NotionWriteContent content = _content,
  Map<String, String> columnTypes = _realTable,
  Map<String, Set<String>> columnOptions = _realTagOptions,
  NotionPropertyMap map = _fixedMap,
}) => planNotionArticleWrite(
  content: content,
  columnTypes: columnTypes,
  columnOptions: columnOptions,
  map: map,
);

/// The text of one rich text item, as this file wrote it.
String _textOf(Object? items) {
  if (items is! List) return '';
  return [
    for (final item in items)
      if (item is Map && item['text'] is Map)
        (item['text'] as Map)['content'] as String,
  ].join();
}

void main() {
  group('only what the plan allowed is sent', () {
    test('a blocked column never appears in the body', () {
      // The default map points the date at `Published`, a checkbox, and the
      // summary at `Summary`, a column this table does not have. Neither may
      // show up in the body: a payload that wrote them anyway would be a plan
      // with no authority - which is what this test is checking, so both slots
      // have to be asked for.
      final content = NotionWriteContent(
        title: '一首诗',
        summary: '一句导语',
        tags: const ['诗歌'],
        date: DateTime.utc(2026, 12, 1),
      );
      final plan = _plan(map: const NotionPropertyMap(), content: content);

      expect(
        plan.blocked.map((b) => b.field),
        containsAll(<String>['date', 'summary']),
      );

      final properties = notionWriteProperties(plan: plan, content: content);

      expect(properties.keys, containsAll(<String>['Page', 'Tags']));
      expect(properties.containsKey('Published'), isFalse);
      expect(properties.containsKey('Summary'), isFalse);
    });

    test('an empty plan is an empty body, and says so through canWrite', () {
      final plan = planNotionArticleWrite(
        content: _content,
        columnTypes: const <String, String>{'Rank': 'number'},
      );

      expect(notionWriteProperties(plan: plan, content: _content), isEmpty);
      expect(plan.canWrite, isFalse);
    });

    test('columns are keyed by name, not by property id', () {
      // Notion's schema answers carry an `id` per column (`%3DOJQ`, `Cdlk`),
      // and a write body names nothing by it: a payload keyed by ids would tie
      // this app to one workspace's editing history.
      final properties = notionWriteProperties(
        plan: _plan(),
        content: _content,
      );

      expect(properties.keys, contains('Slug'));
      expect(properties.keys.any((key) => key.startsWith('%')), isFalse);
    });
  });

  group('the payload key is the column type', () {
    test('each slot is nested under the key its own type uses', () {
      final properties = notionWriteProperties(
        plan: _plan(),
        content: _content,
      );

      expect(properties['Page'], isA<Map<String, dynamic>>());
      expect((properties['Page'] as Map).keys.single, 'title');
      expect((properties['Slug'] as Map).keys.single, 'rich_text');
      expect((properties['Excerpt'] as Map).keys.single, 'rich_text');
      expect((properties['Tags'] as Map).keys.single, 'multi_select');
    });

    test('a date is written as the day, not the instant', () {
      // Notion takes `YYYY-MM-DD` for a day and a full timestamp for a moment.
      // The app has a day: `LocalArticle.authoredAt` is the instant a front
      // matter `date:` named, and a time written back would be an accuracy the
      // workspace never gave.
      final content = NotionWriteContent(
        title: '一首诗',
        date: DateTime.utc(2026, 12, 1, 23, 30),
      );
      final properties = notionWriteProperties(
        plan: _plan(content: content),
        content: content,
      );

      expect(properties['Date'], {
        'date': {'start': '2026-12-01'},
      });
    });

    test('a single-digit month and day are still four-two-two', () {
      final content = NotionWriteContent(
        title: '一篇',
        date: DateTime.utc(2026, 1, 2, 0, 0),
      );

      final properties = notionWriteProperties(
        plan: _plan(content: content),
        content: content,
      );

      expect((properties['Date'] as Map)['date'], {'start': '2026-01-02'});
    });

    test('the day is the UTC one, not the device calendar', () {
      // 作者写 `date: 2024-03-01`，Dart 读成 UTC 零点，库存的也是 UTC 那一刻。
      // 取本地字段的话，同一行在 UTC+8 的机器上还是 3 月 1 日、在 UTC-5 上就变成
      // 2 月 29 日——发布日期不该跟着作者当时站在哪个时区走。
      // 23:59Z 与次日 00:01Z 是这条线上最近的一对：它们必须分属两天。
      final late = NotionWriteContent(
        title: '一天的尾巴',
        date: DateTime.utc(2024, 3, 1, 23, 59),
      );
      final early = NotionWriteContent(
        title: '一天的开头',
        date: DateTime.utc(2024, 3, 2, 0, 1),
      );

      final lateDay = notionWriteProperties(
        plan: _plan(content: late),
        content: late,
      );
      final earlyDay = notionWriteProperties(
        plan: _plan(content: early),
        content: early,
      );

      expect(lateDay['Date'], {
        'date': {'start': '2024-03-01'},
      });
      expect(earlyDay['Date'], {
        'date': {'start': '2024-03-02'},
      });
    });

    test('a select tag column takes one object, not a list', () {
      // Reachable only when the article has one tag: the plan blocks a `select`
      // column that would have to drop the rest, so this shape is never asked
      // to silently keep the first of several.
      final content = const NotionWriteContent(title: '一篇', tags: ['诗歌']);
      final plan = _plan(
        content: content,
        columnTypes: const <String, String>{
          'Page': 'title',
          'Labels': 'select',
        },
        columnOptions: const <String, Set<String>>{
          'Labels': {'诗歌', '小说'},
        },
        map: const NotionPropertyMap(tags: 'Labels'),
      );

      expect(notionWriteProperties(plan: plan, content: content), {
        'Page': {
          'title': [
            {
              'type': 'text',
              'text': {'content': '一篇'},
            },
          ],
        },
        'Labels': {
          'select': {'name': '诗歌'},
        },
      });
    });

    test('a text tag column is written the way the reader splits it', () {
      final content = const NotionWriteContent(title: '一篇', tags: ['诗歌', '小说']);
      final plan = _plan(
        content: content,
        columnTypes: const <String, String>{
          'Page': 'title',
          'Topics': 'rich_text',
        },
        map: const NotionPropertyMap(tags: 'Topics'),
      );

      final topics = notionWriteProperties(
        plan: plan,
        content: content,
      )['Topics'];

      expect(_textOf((topics! as Map)['rich_text']), '诗歌, 小说');
    });
  });

  group('a long text is split, never cut short', () {
    test('an item past the limit becomes two items', () {
      final lede = '诗' * 2500;
      final items = notionRichTextItems(lede);

      expect(items, hasLength(2));
      expect(_textOf(items), lede);
      expect((items.first['text'] as Map)['content'], hasLength(2000));
    });

    test(
      'a marked run longer than one item keeps its marks in every piece',
      () {
        // The cut is Notion's, so the emphasis has to survive it: a bold
        // sentence that comes back half bold is a sentence rewritten.
        final long = 'x' * (AppLimits.notionRichTextMaxUnits + 3);
        final items = notionRichTextItemsForRuns([
          ArticleInlineRun(text: long, marks: const {ArticleInlineMark.bold}),
        ]);
        expect(items, hasLength(2));
        for (final item in items) {
          expect(
            (item['annotations']! as Map<String, dynamic>)['bold'],
            isTrue,
            reason: 'a piece lost its mark',
          );
        }
        final joined = items
            .map(
              (item) =>
                  (item['text']! as Map<String, dynamic>)['content']! as String,
            )
            .join();
        expect(joined, long);
      },
    );

    test('a link on a long run is carried by every piece', () {
      final long = 'y' * (AppLimits.notionRichTextMaxUnits + 3);
      final items = notionRichTextItemsForRuns([
        ArticleInlineRun(text: long, href: 'https://example.com/a'),
      ]);
      expect(items, hasLength(2));
      for (final item in items) {
        final link = (item['text']! as Map<String, dynamic>)['link'];
        expect((link! as Map<String, dynamic>)['url'], 'https://example.com/a');
      }
    });

    test('a run with no text sends nothing', () {
      expect(
        notionRichTextItemsForRuns(const [ArticleInlineRun(text: '')]),
        isEmpty,
      );
    });

    test('text at the limit stays one item', () {
      expect(
        notionRichTextItems('a' * AppLimits.notionRichTextMaxUnits),
        hasLength(1),
      );
      expect(
        notionRichTextItems('a' * (AppLimits.notionRichTextMaxUnits + 1)),
        hasLength(2),
      );
    });

    test('a surrogate pair is never split between two items', () {
      // Notion counts an emoji as 2 units, which is exactly what Dart's
      // `String.length` counts. A cut that landed between the two halves would
      // hand the API half a character.
      final text = '${'x' * 1999}😀${'y' * 3}';
      final items = notionRichTextItems(text);

      expect(items, hasLength(2));
      expect((items.first['text'] as Map)['content'], 'x' * 1999);
      expect((items.last['text'] as Map)['content'], startsWith('😀'));
      expect(_textOf(items), text);
    });

    test('an emoji that fits exactly at the boundary is whole', () {
      final text = '${'x' * 2000}😀';
      final items = notionRichTextItems(text);

      expect(items, hasLength(2));
      expect((items.first['text'] as Map)['content'], 'x' * 2000);
      expect((items.last['text'] as Map)['content'], '😀');
    });

    test('nothing is invented for empty text', () {
      expect(notionRichTextItems(''), isEmpty);
    });
  });

  group('a body that would lose words is refused', () {
    test('an article with no title has nothing to write', () {
      final content = const NotionWriteContent(title: '   ');
      final plan = _plan(content: content);

      expect(
        () => notionWriteProperties(plan: plan, content: content),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('a slot the plan allowed but the content lacks is an error', () {
      // The plan and the content are built from the same `carries`, so this
      // pairing should be unreachable. Reaching it means the two have drifted,
      // and quietly dropping the column from the body would hide that.
      final plan = _plan();
      final thin = const NotionWriteContent(title: '一首诗', tags: ['诗歌']);

      expect(
        () => notionWriteProperties(plan: plan, content: thin),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('what the writer sends, the reader reads back', () {
    test('one body round-trips through the article mapper', () {
      // The claim this test exists for, and the one ADR 0016 is about: the
      // write shape and the read shape are the same fact seen from two sides.
      // Notion's answer adds a `type` per property and a `plain_text` per rich
      // text item, which a write body does not carry - so the helper below
      // reproduces that enrichment by hand. It is a fixture for the reader's
      // input, not a claim about the API: the shapes it mirrors were read from
      // the live workspace on 2026-12-13.
      final properties = notionWriteProperties(
        plan: _plan(),
        content: _content,
      );

      final page = <String, dynamic>{
        'id': 'page-1',
        'properties': _asNotionWouldAnswer(properties),
      };
      final mapped = const NotionArticleMapper(
        properties: _fixedMap,
      ).map(page: page);

      expect(mapped, isNotNull);
      expect(mapped!.article.title, '一首诗');
      expect(mapped.article.tags, ['诗歌', '小说']);
      expect(mapped.article.summary, '一句导语');
      expect(mapped.slug, 'yi-pian');
      // A body this file wrote cannot itself be the source of a type complaint.
      expect(mapped.propertyIssues, isEmpty);
    });

    test('and the text tags column reads back as the same list', () {
      final content = const NotionWriteContent(title: '一篇', tags: ['诗歌', '小说']);
      final properties = notionWriteProperties(
        plan: _plan(
          content: content,
          columnTypes: const <String, String>{
            'Page': 'title',
            'Topics': 'rich_text',
          },
          map: const NotionPropertyMap(tags: 'Topics'),
        ),
        content: content,
      );

      final page = <String, dynamic>{
        'id': 'page-1',
        'properties': _asNotionWouldAnswer(properties),
      };
      final mapped = const NotionArticleMapper(
        properties: NotionPropertyMap(tags: 'Topics'),
      ).map(page: page);

      expect(mapped!.article.tags, ['诗歌', '小说']);
    });
  });
}

/// Notion's read shape, from the write shape this file produces.
///
/// Every property gains the `type` it was written as, and every rich text item
/// gains the `plain_text` Notion fills in. Nothing else changes: if this helper
/// needed to reorder or invent a value, the shapes would not be isomorphic,
/// which is the thing the test above is asserting.
Map<String, dynamic> _asNotionWouldAnswer(Map<String, dynamic> properties) {
  final answer = <String, dynamic>{};
  for (final entry in properties.entries) {
    final value = entry.value;
    if (value is! Map<String, dynamic>) {
      throw StateError('the serializer wrote a property that is not an object');
    }
    final type = value.keys.single;
    final body = value[type];
    answer[entry.key] = <String, dynamic>{
      'type': type,
      type: body is List
          ? [
              for (final item in body)
                if (item is Map<String, dynamic>) _withPlainText(item),
            ]
          : body,
    };
  }
  return answer;
}

Map<String, dynamic> _withPlainText(Map<String, dynamic> item) {
  final text = item['text'];
  if (text is! Map) return item;
  final content = text['content'];
  if (content is! String) return item;
  return <String, dynamic>{...item, 'plain_text': content};
}
