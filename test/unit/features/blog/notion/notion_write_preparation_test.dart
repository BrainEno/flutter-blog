import 'package:belog/features/blog/data/notion/notion_write_preparation.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:flutter_test/flutter_test.dart';

/// The fixtures name real columns, as in `notion_write_account_test.dart`: a table
/// this app can write into without complaint, and the property map that names it.
void main() {
  const table = <String, String>{
    'Page': 'title',
    'Date': 'date',
    'Tags': 'multi_select',
    'Excerpt': 'rich_text',
    'Slug': 'rich_text',
  };
  const options = <String, Set<String>>{
    'Tags': {'其他', '诗歌', '小说'},
  };
  const map = NotionPropertyMap(
    date: 'Date',
    tags: 'Tags',
    summary: 'Excerpt',
    slug: 'Slug',
  );

  Blog article({String content = '第一段\n\n第二段'}) => Blog(
    id: 'page-1',
    title: '一首诗',
    content: content,
    posterId: 'author-1',
    posterName: 'Brain Eno',
    imageUrl: '',
    tags: const ['诗歌'],
    summary: '开头被截出来的一段',
    // Deliberately far from any date the author wrote: the write must not carry
    // this value into the date column (see the authored-date test below).
    updatedAt: DateTime.utc(2026, 12, 14),
  );

  NotionWritePreparation prepare(
    Blog blog, {
    Map<String, String> columns = table,
    DateTime? authoredDate,
  }) => prepareNotionArticleWrite(
    blog: blog,
    columnTypes: columns,
    columnOptions: options,
    map: map,
    authoredDate: authoredDate,
  );

  group('the intent', () {
    test('is always an update, because this app creates no pages', () {
      expect(prepare(article()).account.intent, NotionWriteIntent.update);
    });
  });

  group('the date column', () {
    test('is not written from the edit time without an authored date', () {
      final prepared = prepare(article());

      expect(prepared.content.date, isNull);
      expect(
        prepared.account.written.where((item) => item.field == 'date'),
        isEmpty,
        reason: 'last_edited_time must never become the author date',
      );
    });

    test('is written when the caller supplies the authored date', () {
      final prepared = prepare(
        article(),
        authoredDate: DateTime.utc(2026, 12, 1),
      );

      expect(prepared.content.date, DateTime.utc(2026, 12, 1));
      expect(
        prepared.account.written.map((item) => item.field),
        contains('date'),
      );
    });
  });

  group('the plan is rebuilt from the live schema', () {
    test('a column the table no longer has is blocked on the next build', () {
      final before = prepare(article());
      expect(
        before.account.written.map((item) => item.field),
        contains('tags'),
      );

      // The same article, after someone deleted the Tags column in Notion.
      final schemaWithoutTags = Map<String, String>.of(table)..remove('Tags');
      final after = prepare(article(), columns: schemaWithoutTags);

      expect(
        after.account.blocked.any(
          (item) =>
              item.field == 'tags' &&
              item.why == NotionAccountWhy.columnAbsent,
        ),
        isTrue,
        reason: 'a stale plan would still say the tags are written',
      );
      expect(
        after.account.written.map((item) => item.field),
        isNot(contains('tags')),
      );
    });
  });

  group('the body', () {
    test('is parsed from the article and mapped to the blocks it sends', () {
      final prepared = prepare(article());

      expect(prepared.blocks, hasLength(2));
      expect(prepared.body, isNotNull);
      expect(prepared.account.bodyChunks, isNotEmpty);
    });

    test('is absent for an article with no body', () {
      final prepared = prepare(article(content: ''));

      expect(prepared.blocks, isEmpty);
      expect(prepared.body, isNull);
    });
  });
}
