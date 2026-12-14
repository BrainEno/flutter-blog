import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:flutter_test/flutter_test.dart';

/// The columns of the workspace this app reads, copied from the schema a
/// read-only check returned on 2026-12-13 (data source `01331af0-…`, title
/// "Bottom Think"). Names and types only, no rows: whether a write fits is a
/// question about a table's schema, and that is the half worth pinning.
const _realTable = <String, String>{
  'English': 'relation',
  'Excerpt': 'rich_text',
  'Date': 'date',
  'Published': 'checkbox',
  'FeaturedImage': 'files',
  'Slug': 'rich_text',
  'Sub-item': 'relation',
  'Parent item': 'relation',
  'Rank': 'number',
  'Tags': 'multi_select',
  'Page': 'title',
};

/// The same table's own words for its tag column, from the same read.
const _realTagOptions = <String, Set<String>>{
  'Tags': {'其他', '诗歌', '小说'},
};

const _article = NotionWriteContent(
  title: '一首诗',
  tags: ['诗歌'],
  authorName: 'Brain Eno',
);

void main() {
  group('the title goes where the table marks it', () {
    test('is found by its mark, whatever it is called', () {
      // The real workspace titles its column "Page". A write that looked for
      // "Title" would name a column that does not exist and lose the page.
      final plan = planNotionArticleWrite(
        content: _article,
        columnTypes: _realTable,
      );

      expect(plan.titleColumn, 'Page');
      final title = plan.targets.firstWhere((t) => t.field == 'title');
      expect(title.name, 'Page');
      expect(title.type, 'title');
    });

    test('refuses a configured name that is not the marked column', () {
      final plan = planNotionArticleWrite(
        content: _article,
        columnTypes: _realTable,
        map: const NotionPropertyMap(title: 'Rank'),
      );

      final blocked = plan.blocked.firstWhere((b) => b.field == 'title');
      expect(blocked.reason, NotionWriteBlockReason.columnWrongType);
      expect(blocked.foundType, 'number');
      // The marked column is still reported: the fix is a name, and a reader
      // needs to be told which one to type.
      expect(plan.titleColumn, 'Page');
      expect(
        plan.targets.any((t) => t.field == 'title' && t.name == 'Page'),
        isFalse,
      );
    });

    test('a table with no title column cannot receive an article', () {
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇'),
        columnTypes: const <String, String>{'Slug': 'rich_text'},
      );

      expect(plan.canWrite, isFalse);
      expect(plan.blocked.single.reason, NotionWriteBlockReason.columnAbsent);
    });
  });

  group('a column has to be able to hold the value', () {
    test('a checkbox holds no date', () {
      // The default map and the real workspace disagree here, which is the
      // finding ADR 0016 was written from - and the write side has to refuse it
      // for the same reason the read side does, not a softer one.
      final plan = planNotionArticleWrite(
        content: NotionWriteContent(
          title: '一篇',
          date: DateTime.utc(2026, 12, 1),
        ),
        columnTypes: _realTable,
      );

      final date = plan.blocked.firstWhere((b) => b.field == 'date');
      expect(date.name, 'Published');
      expect(date.reason, NotionWriteBlockReason.columnWrongType);
      expect(date.foundType, 'checkbox');
    });

    test('a date column is the place a date goes', () {
      final plan = planNotionArticleWrite(
        content: NotionWriteContent(
          title: '一篇',
          date: DateTime.utc(2026, 12, 1),
        ),
        columnTypes: _realTable,
        map: const NotionPropertyMap(date: 'Date'),
      );

      final date = plan.targets.firstWhere((t) => t.field == 'date');
      expect(date.name, 'Date');
      expect(date.type, 'date');
    });

    test('a summary is never written into the title column', () {
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', summary: '一句'),
        columnTypes: _realTable,
        map: const NotionPropertyMap(summary: 'Page'),
      );

      final summary = plan.blocked.firstWhere((b) => b.field == 'summary');
      expect(summary.reason, NotionWriteBlockReason.wouldOverwriteTitle);
      // The reader does accept a title column as a summary, so the difference
      // between the two tables is a decision and not an oversight.
      expect(notionPropertyTypesFor('summary').contains('title'), isTrue);
      expect(notionWritableTypesFor('summary').contains('title'), isFalse);
    });

    test('a rich_text column is the place a summary goes', () {
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', summary: '一句'),
        columnTypes: _realTable,
        map: const NotionPropertyMap(summary: 'Excerpt'),
      );

      final summary = plan.targets.firstWhere((t) => t.field == 'summary');
      expect(summary.name, 'Excerpt');
    });

    test('a select column carries one tag and no more', () {
      const types = <String, String>{'Labels': 'select'};
      const options = <String, Set<String>>{
        'Labels': {'诗歌', '小说'},
      };
      const map = NotionPropertyMap(tags: 'Labels');

      final one = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', tags: ['诗歌']),
        columnTypes: types,
        columnOptions: options,
        map: map,
      );
      expect(one.targets.any((t) => t.field == 'tags'), isTrue);

      final two = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', tags: ['诗歌', '小说']),
        columnTypes: types,
        columnOptions: options,
        map: map,
      );
      final blocked = two.blocked.firstWhere((b) => b.field == 'tags');
      expect(blocked.reason, NotionWriteBlockReason.columnWrongType);
      // Both words are at stake, so both belong to the answer.
      expect(blocked.words, ['诗歌', '小说']);
    });
  });

  group('a selecting column only accepts its own words', () {
    test('a tag the table never offered is blocked, and named', () {
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', tags: ['诗歌', '散文']),
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
      );

      final tags = plan.blocked.firstWhere((b) => b.field == 'tags');
      expect(tags.reason, NotionWriteBlockReason.optionMissing);
      expect(tags.foundType, 'multi_select');
      // The word is the problem, not the column: a reader has to see which one
      // to give up on or add to the table.
      expect(tags.words, ['散文']);
    });

    test('words the table offers mean the write goes through', () {
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', tags: ['诗歌', '小说']),
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
      );

      expect(plan.targets.any((t) => t.field == 'tags'), isTrue);
      expect(plan.blocked.where((b) => b.field == 'tags'), isEmpty);
    });

    test('options the app never read block the write', () {
      // Not "the tag is wrong" but "we cannot promise it": a caller that
      // has not read the schema does not get to pretend it has.
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', tags: ['诗歌']),
        columnTypes: _realTable,
      );

      final tags = plan.blocked.firstWhere((b) => b.field == 'tags');
      // The reason used to be `optionMissing`, which said "the table has no such
      // word" about a table nobody had asked. The confirmation copy needs the two
      // apart - retyping the tag cures one and nothing the other - so the value
      // split, and this test now pins which half the never-read case is.
      expect(tags.reason, NotionWriteBlockReason.optionsNeverRead);
      expect(tags.words, ['诗歌']);
      // And the other half is still reachable: a word the options did arrive for.
      final rejected = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', tags: ['散文']),
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
      );
      expect(
        rejected.blocked.firstWhere((b) => b.field == 'tags').reason,
        NotionWriteBlockReason.optionMissing,
      );
    });
  });

  group('some columns are not the app to write', () {
    test('a formula slug is read and not written', () {
      // The asymmetry in one test: the reader has to accept a computed
      // slug, and the writer has to refuse it. Both read the same list.
      expect(notionPropertyTypesFor('slug').contains('formula'), isTrue);
      expect(notionReadOnlyPropertyTypes.contains('formula'), isTrue);

      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇', slug: 'yi-pian'),
        columnTypes: const <String, String>{'Page': 'title', 'Slug': 'formula'},
        map: const NotionPropertyMap(slug: 'Slug'),
      );

      final slug = plan.blocked.firstWhere((b) => b.field == 'slug');
      expect(slug.reason, NotionWriteBlockReason.columnReadOnly);
      expect(slug.foundType, 'formula');
    });

    test('a people column wants an identity, not a name', () {
      final plan = planNotionArticleWrite(
        content: _article,
        columnTypes: const <String, String>{
          'Page': 'title',
          'Author': 'people',
        },
        map: const NotionPropertyMap(author: 'Author'),
      );

      final author = plan.blocked.firstWhere((b) => b.field == 'author');
      expect(author.reason, NotionWriteBlockReason.needsIdentity);
      expect(author.foundType, 'people');
    });

    test('a rich_text author column takes the name', () {
      final plan = planNotionArticleWrite(
        content: _article,
        columnTypes: _realTable,
        map: const NotionPropertyMap(author: 'Excerpt'),
      );

      expect(plan.targets.any((t) => t.field == 'author'), isTrue);
    });
  });

  group('nothing to write is not a complaint', () {
    test('a slot with no value leaves the plan silent', () {
      // `Status` is not in the real table, and the content carries no status:
      // the answer is nothing at all, not a missing column the reader never
      // asked about. Same rule as the map check's unconfigured name.
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇'),
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
      );

      expect(plan.blocked, isEmpty);
      expect(plan.targets.map((t) => t.field).toList(), ['title']);
    });

    test('a column named for a slot nobody filled is not reported absent', () {
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一篇'),
        columnTypes: _realTable,
        map: const NotionPropertyMap(slug: 'Nonexistent'),
      );

      expect(plan.blocked, isEmpty);
    });
  });

  group("the order is the app's, not the table's", () {
    test('targets follow the field list whatever the schema order is', () {
      // The schema above lists columns in the workspace's order, which is not
      // the app's; a report that shuffled between two tables would be useless.
      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(
          title: '一篇',
          slug: 'yi-pian',
          date: null,
          tags: ['诗歌'],
        ),
        columnTypes: const <String, String>{
          'Tags': 'multi_select',
          'Slug': 'rich_text',
          'Page': 'title',
        },
        columnOptions: _realTagOptions,
        map: const NotionPropertyMap(slug: 'Slug'),
      );

      expect(plan.targets.map((t) => t.field).toList(), [
        'title',
        'slug',
        'tags',
      ]);
    });
  });

  group('what the real table would take', () {
    test('the default map can write a title and the tags it already has', () {
      // The shipped defaults point the date at Published, name Summary for a
      // column this table does not have, and leave the author unconfigured.
      // Over the real schema the honest answer is a title and the tags the
      // table already offers - and an unconfigured slot is not a complaint at
      // all, which is why author appears in neither list below.
      final plan = planNotionArticleWrite(
        content: NotionWriteContent(
          title: '一首诗',
          summary: '一句',
          tags: const ['诗歌'],
          authorName: 'Brain Eno',
          date: DateTime.utc(2026, 12, 1),
        ),
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
      );

      expect(plan.targets.map((t) => t.field).toList(), ['title', 'tags']);
      expect(plan.blocked.map((b) => '${b.field}:${b.reason}').toList(), [
        'date:${NotionWriteBlockReason.columnWrongType}',
        'summary:${NotionWriteBlockReason.columnAbsent}',
      ]);
    });

    test('naming the columns that exist makes the table writable', () {
      // The same content, the same table, and the map a reader can type in the
      // settings page: this is what the diagnosis is for.
      final plan = planNotionArticleWrite(
        content: NotionWriteContent(
          title: '一首诗',
          summary: '一句',
          slug: 'yi-pian',
          tags: const ['诗歌'],
          date: DateTime.utc(2026, 12, 1),
        ),
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
        map: const NotionPropertyMap(
          date: 'Date',
          summary: 'Excerpt',
          slug: 'Slug',
        ),
      );

      expect(plan.targets.map((t) => t.field).toList(), [
        'title',
        'slug',
        'date',
        'tags',
        'summary',
      ]);
      expect(plan.blocked, isEmpty);
      expect(plan.canWrite, isTrue);
    });

    test('a cover cannot be written, and the table says why', () {
      // `FeaturedImage` is a `files` column: it accepts upload references, not
      // a URL string, so no field of this plan can be satisfied by it. Nothing
      // names it in the map, so nothing is reported - which is the honest
      // answer: the app has no cover to offer either (`imageUrl: ''`).
      final plan = planNotionArticleWrite(
        content: _article,
        columnTypes: _realTable,
        columnOptions: _realTagOptions,
        map: const NotionPropertyMap(tags: 'FeaturedImage'),
      );

      final tags = plan.blocked.firstWhere((b) => b.field == 'tags');
      expect(tags.reason, NotionWriteBlockReason.columnWrongType);
      expect(tags.foundType, 'files');
    });
  });

  group('content from an article the app already holds', () {
    test('carries what the row says and launders nothing', () {
      final blog = Blog(
        id: 'page-1',
        title: '一首诗',
        content: '正文',
        posterId: 'author-1',
        posterName: 'Brain Eno',
        imageUrl: '',
        tags: const ['诗歌'],
        summary: '开头被截出来的一段',
        updatedAt: DateTime.utc(2026, 12, 1),
      );

      final content = NotionWriteContent.fromBlog(blog);

      expect(content.title, '一首诗');
      expect(content.tags, ['诗歌']);
      expect(content.authorName, 'Brain Eno');
      expect(content.date, DateTime.utc(2026, 12, 1));
      // The two values the entity cannot vouch for: a summary that may have
      // been cut by the app, and an id that is a page id on this source.
      expect(content.summary, isNull);
      expect(content.slug, isNull);
      expect(content.carries('summary'), isFalse);
      expect(content.carries('slug'), isFalse);
      // A publish flag is not a field of this type at all: the word for it
      // belongs to the workspace and cannot be added through the API.
      expect(content.carries('status'), isFalse);
    });

    test('a block says what it blocks, and compares by what it says', () {
      const reason = NotionWriteBlockReason.optionMissing;
      final words = ['散文'];
      final block = NotionWriteBlock(
        field: 'tags',
        name: 'Tags',
        reason: reason,
        foundType: 'multi_select',
        words: words,
      );
      final another = NotionWriteBlock(
        field: 'tags',
        name: 'Tags',
        reason: reason,
        foundType: 'multi_select',
        words: List<String>.of(words),
      );

      expect(block, another);
      expect(block.hashCode, another.hashCode);
      // A different word is a different block: the list is the reader's answer
      // and not a detail of it.
      expect(
        block,
        isNot(
          const NotionWriteBlock(
            field: 'tags',
            name: 'Tags',
            reason: reason,
            foundType: 'multi_select',
            words: ['小说'],
          ),
        ),
      );
      expect(
        block.toString(),
        'tags blocked by NotionWriteBlockReason.optionMissing(multi_select)',
      );
    });
  });
  group('fed by one read of the table', () {
    // The point of bringing the options along with the columns: until now the
    // only caller that could clear the option gate was one willing to invent
    // the words, which is the guessing ADR 0016 refuses. These plans are built
    // from the value one schema read returns.
    test('a word the table offers is promised, not refused', () {
      const columns = <String, NotionPropertyColumn>{
        'Page': NotionPropertyColumn(type: 'title'),
        'Tags': NotionPropertyColumn(
          type: 'multi_select',
          options: ['其他', '诗歌', '小说'],
        ),
      };
      final schema = NotionPropertySchema(columns);

      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
        columnTypes: schema.types,
        columnOptions: schema.optionWords,
      );

      expect(plan.targets.last.field, 'tags');
      expect(plan.blocked, isEmpty);
    });

    test('a word the table does not offer is still refused, and named', () {
      const columns = <String, NotionPropertyColumn>{
        'Page': NotionPropertyColumn(type: 'title'),
        'Tags': NotionPropertyColumn(type: 'multi_select', options: ['诗歌']),
      };
      final schema = NotionPropertySchema(columns);

      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一首诗', tags: ['诗歌', '散文']),
        columnTypes: schema.types,
        columnOptions: schema.optionWords,
      );

      final tags = plan.blocked.single;
      expect(tags.reason, NotionWriteBlockReason.optionMissing);
      expect(tags.words, ['散文']);
    });

    test('a column that offers nothing refuses every word', () {
      // An empty list is an answer the table gave, and it says: nothing fits.
      const columns = <String, NotionPropertyColumn>{
        'Page': NotionPropertyColumn(type: 'title'),
        'Tags': NotionPropertyColumn(type: 'multi_select', options: []),
      };
      final schema = NotionPropertySchema(columns);

      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
        columnTypes: schema.types,
        columnOptions: schema.optionWords,
      );

      expect(plan.blocked.single.reason, NotionWriteBlockReason.optionMissing);
      expect(plan.blocked.single.words, ['诗歌']);
    });

    test('a column whose settings never arrived is not vouched for', () {
      // The same refusal from the other direction: no option list at all, so
      // the app has not been told anything, and `optionWords` skips it.
      const columns = <String, NotionPropertyColumn>{
        'Page': NotionPropertyColumn(type: 'title'),
        'Tags': NotionPropertyColumn(type: 'multi_select'),
      };
      final schema = NotionPropertySchema(columns);

      expect(schema.optionWords, isEmpty);

      final plan = planNotionArticleWrite(
        content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
        columnTypes: schema.types,
        columnOptions: schema.optionWords,
      );

      // The same refusal from the never-read side, not the rejected-word side:
      // nothing arrived, so nothing is promised, and the fix is to read the table.
      expect(
        plan.blocked.single.reason,
        NotionWriteBlockReason.optionsNeverRead,
      );
    });
  });
}
