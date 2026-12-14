import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/data/notion/notion_write_payload.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:flutter_test/flutter_test.dart';

/// The write account, checked against the layers it composes.
///
/// Two kinds of test live here and they are worth telling apart before reading.
/// Most of them describe the account on its own: which lines it lists, which
/// numbers it gives, which answers stop a write. A few of them deliberately reach
/// through to the payload and the blocks files, because the account's whole claim
/// is that it describes *that* write - a preview that counts blocks the sender
/// would not send is worse than no preview, since the reader approved the wrong
/// thing. Those cross-checks are the reason the file imports the data layer at all.
///
/// The fixtures name real columns. `_cleanTable` is a table this app could write
/// into without complaint, and `_realTable` is the workspace this program was
/// developed against (data source `01331af0-…`, read 2026-12-13), whose gaps are
/// the interesting cases: no author column, a `Published` checkbox where a date
/// column was asked for.
void main() {
  const cleanTable = <String, String>{
    'Page': 'title',
    'Date': 'date',
    'Tags': 'multi_select',
    'Excerpt': 'rich_text',
    'Slug': 'rich_text',
  };
  const cleanOptions = <String, Set<String>>{
    'Tags': {'其他', '诗歌', '小说'},
  };
  const cleanMap = NotionPropertyMap(
    date: 'Date',
    tags: 'Tags',
    summary: 'Excerpt',
    slug: 'Slug',
  );

  const fullContent = NotionWriteContent(
    title: '一首诗',
    slug: 'yi-shou',
    summary: '关于春天',
    tags: ['诗歌'],
    date: null,
  );

  // A date, built outside the const so the account's day handling stays a fact
  // about the account and not about Dart's const evaluator.
  final datedContent = NotionWriteContent(
    title: '一首诗',
    tags: const ['诗歌'],
    date: DateTime.utc(2026, 3, 14),
  );

  // The same workspace's columns. Its tag words were read on 2026-12-13, and a
  // fixture that got them wrong would make every option test below pass for the
  // wrong reason.
  const realTable = <String, String>{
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
  const realOptions = <String, Set<String>>{
    'Tags': {'其他', '诗歌', '小说'},
  };

  ArticleTextBlock paragraph(String text) => ArticleTextBlock(
    id: text,
    kind: ArticleTextKind.paragraph,
    text: text,
    runs: [ArticleInlineRun(text: text)],
  );

  /// [count] distinct paragraphs, so a chunk boundary can be named by content and
  /// not only by index.
  List<ArticleBlock> paragraphs(int count) => [
    for (var i = 0; i < count; i++) paragraph('第 ${i + 1} 段'),
  ];

  NotionWritePlan planOf({
    required NotionWriteContent content,
    Map<String, String> columns = cleanTable,
    Map<String, Set<String>> options = cleanOptions,
    NotionPropertyMap map = cleanMap,
  }) => planNotionArticleWrite(
    content: content,
    columnTypes: columns,
    columnOptions: options,
    map: map,
  );

  NotionWriteAccount accountOf({
    required NotionWriteContent content,
    Map<String, String> columns = cleanTable,
    Map<String, Set<String>> options = cleanOptions,
    NotionPropertyMap map = cleanMap,
    List<ArticleBlock> blocks = const [],
    String? webBaseUrl = 'https://example.test',
    String? imageFileName,
    NotionWriteIntent? intent,
  }) {
    final plan = planOf(
      content: content,
      columns: columns,
      options: options,
      map: map,
    );
    final body = blocks.isEmpty
        ? null
        : notionBlockChildren(blocks: blocks, webBaseUrl: webBaseUrl);
    return NotionWriteAccount.from(
      content: content,
      plan: plan,
      blocks: blocks,
      body: body,
      imageFileName: imageFileName,
      intent: intent,
    );
  }

  /// Every `text.content` in a nested payload, added up.
  ///
  /// Walked rather than trusted to the payload's own arithmetic: the account's
  /// unit count is meant to match what the serializer emits, and the only honest
  /// way to check that is to count the emitted thing independently.
  int unitsOf(Object? node) {
    var total = 0;
    if (node is Map) {
      for (final entry in node.entries) {
        if (entry.key == 'content' && entry.value is String) {
          total += (entry.value! as String).length;
        } else {
          total += unitsOf(entry.value);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        total += unitsOf(item);
      }
    }
    return total;
  }

  group('the row this write addresses', () {
    test('an update is an update, a create is a create', () {
      for (final intent in NotionWriteIntent.values) {
        final account = accountOf(content: fullContent, intent: intent);
        expect(account.intent, intent);
      }
    });

    test('an unstated intent stays unknown instead of defaulting', () {
      // The default matters more than it looks: an unknown intent is the app
      // admitting it cannot tell which row to change, and a screen that received
      // "update" by default would promise a change it might make to the
      // wrong row.
      final account = accountOf(content: fullContent);
      expect(account.intent, NotionWriteIntent.unknown);
      expect(account.asksToConfirm, isTrue);
    });

    test('a table with no title column cannot be addressed at all', () {
      final account = accountOf(
        content: fullContent,
        columns: const {'Excerpt': 'rich_text', 'Date': 'date'},
        map: const NotionPropertyMap(summary: 'Excerpt', date: 'Date'),
        blocks: paragraphs(3),
        intent: NotionWriteIntent.update,
      );

      expect(account.titleColumn, isNull);
      expect(account.canWrite, isFalse);
      final stopper = account.blocked.firstWhere(
        (item) => item.why == NotionAccountWhy.noTitleColumn,
      );
      // Filed under the row and not under a column: nothing in the map is wrong
      // here, the table is.
      expect(stopper.kind, NotionAccountItemKind.row);

      // The columns that *would* have been written are still listed, so the
      // reader can see the map is nearly right, and no request is quoted, so the
      // screen cannot show work the sender refuses to do.
      expect(account.written.any((item) => item.field == 'summary'), isTrue);
      expect(account.requests, isEmpty);
      expect(account.bodyChunks, isEmpty);
      expect(account.blocksSent, 0);
      expect(account.blocksTotal, 3);
    });

    test('an article the table cannot receive says so, and stops', () {
      // The title is the only thing this content carries, and the map points it
      // at a number column - so there is literally nothing left to write.
      final account = accountOf(
        content: const NotionWriteContent(title: '一首诗'),
        columns: realTable,
        map: const NotionPropertyMap(title: 'Rank'),
      );

      expect(account.canWrite, isFalse);
      expect(
        account.blocked.map((item) => item.why),
        contains(NotionAccountWhy.nothingToWrite),
      );
      expect(account.requests, isEmpty);
      expect(
        account.blocked.map((item) => item.why),
        contains(NotionAccountWhy.columnWrongType),
      );
    });
  });

  group('what the write carries', () {
    test('one line per column, and only for slots the article fills', () {
      final account = accountOf(
        content: fullContent,
        intent: NotionWriteIntent.update,
      );

      // In the plan's own field order (title, slug, date, tags, summary), which is
      // how a reader typed the article - not in the order the columns happen to be
      // named in the table.
      expect(account.written.map((item) => item.field), [
        'title',
        'slug',
        'tags',
        'summary',
      ]);
      expect(account.blocked, isEmpty);
      expect(account.degraded, isEmpty);
      // The column name travels with the line, because a reader who is told
      // "摘要会写入" still has to know into what.
      expect(account.written.map((item) => item.name), [
        'Page',
        'Slug',
        'Tags',
        'Excerpt',
      ]);
    });

    test('a slot the article leaves empty is neither written nor refused', () {
      // `authorName` null is not a failure: the reader has no author to write, and
      // a warning about it would teach them to ignore warnings.
      final account = accountOf(
        content: const NotionWriteContent(title: '一首诗', tags: []),
        columns: const {...cleanTable, 'Author': 'rich_text'},
        map: const NotionPropertyMap(author: 'Author'),
      );

      expect(account.itemsFor('author'), isEmpty);
      expect(account.written.map((item) => item.field), ['title']);
    });

    test('a date column is carried, and costs no text', () {
      final account = accountOf(content: datedContent);
      // In the plan's field order, and the date is carried like any other column.
      expect(account.written.map((item) => item.field), [
        'title',
        'date',
        'tags',
      ]);
      final plan = planOf(content: datedContent);
      expect(plan.targets.map((target) => target.field), contains('date'));
      // A date costs no characters, and neither does a `multi_select`: the tag words
      // live in the column's own options rather than in a text item, so the figure
      // the reader is shown counts the title alone. That is the whole point of the
      // quote - it counts what leaves the app, not what the article contains.
      expect(
        plan.targets.firstWhere((target) => target.field == 'tags').type,
        'multi_select',
      );
      expect(account.propertyUnits, '一首诗'.length);
    });

    test('a clean update of every slot needs no confirmation', () {
      // The only case in which asking is noise, and the only one the rule allows:
      // the write carries everything, changes nothing about how, and touches a row
      // the app can name.
      final account = accountOf(
        content: fullContent,
        intent: NotionWriteIntent.update,
      );

      expect(account.canWrite, isTrue);
      expect(account.asksToConfirm, isFalse);
    });

    test('a create always asks, and so does anything missing', () {
      final create = accountOf(
        content: fullContent,
        intent: NotionWriteIntent.create,
      );
      expect(create.asksToConfirm, isTrue);

      final partial = accountOf(
        content: fullContent,
        // No Tags column in the table: the tags have nowhere to go.
        columns: const {'Page': 'title', 'Excerpt': 'rich_text'},
        options: const {},
        map: const NotionPropertyMap(summary: 'Excerpt', tags: 'Tags'),
        intent: NotionWriteIntent.update,
      );
      expect(partial.canWrite, isTrue);
      expect(partial.asksToConfirm, isTrue);
      expect(partial.blocked, isNotEmpty);
    });
  });

  group('what stays out', () {
    test('a word the table does not offer is refused, naming the word', () {
      final account = accountOf(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文']),
      );

      final blocked = account.blocked.single;
      expect(blocked.field, 'tags');
      expect(blocked.why, NotionAccountWhy.optionMissing);
      expect(blocked.name, 'Tags');
      expect(blocked.words, ['散文']);
      expect(blocked.detail, 'multi_select');
    });

    test('a column nobody read is refused, and says something different', () {
      // The case #471's plan deliberately conflated. Same refusal, opposite cure:
      // here retyping the tag changes nothing, and reading the table again fixes
      // everything. A confirmation that could not tell these apart would send a
      // reader to edit an article that was never the problem.
      final neverRead = accountOf(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文']),
        options: const {},
      );
      expect(neverRead.blocked.single.why, NotionAccountWhy.optionsNeverRead);
      expect(neverRead.blocked.single.words, ['散文']);

      final read = accountOf(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文']),
      );
      expect(read.blocked.single.why, isNot(NotionAccountWhy.optionsNeverRead));
      expect(
        neverRead.blocked.single,
        isNot(read.blocked.single),
        reason: 'the two answers must not compare equal',
      );
    });

    test('each plan refusal arrives with its own reason, name and type', () {
      final account = accountOf(
        content: const NotionWriteContent(
          title: '一首诗',
          // A slug, so the read-only column has a value to refuse: a slot the article
          // does not fill is skipped by the plan, and a fixture that means to name
          // every reason has to reach every one of them.
          slug: 'yi-shou',
          tags: ['诗歌'],
          authorName: 'Brain Eno',
          summary: '关于春天',
        ),
        columns: const {
          'Page': 'title',
          'People': 'people',
          'Rank': 'number',
          'Slug': 'formula',
        },
        options: const {},
        map: const NotionPropertyMap(
          author: 'People',
          tags: 'Rank',
          slug: 'Slug',
          summary: 'Page',
        ),
      );

      Map<String, NotionAccountWhy> byField() => {
        for (final item in account.blocked) item.field: item.why,
      };
      expect(byField(), {
        'author': NotionAccountWhy.needsIdentity,
        'tags': NotionAccountWhy.columnWrongType,
        'slug': NotionAccountWhy.columnReadOnly,
        // The summary's column is the title column: writing it would rename the
        // page, which is the one thing a write back must not do quietly.
        'summary': NotionAccountWhy.wouldOverwriteTitle,
      });
      expect(
        account.blocked.firstWhere((i) => i.field == 'slug').detail,
        'formula',
      );
    });

    test(
      'a column of the right type but the wrong name is absent, not wrong',
      () {
        // The real workspace's own tag words, filed under a column name this
        // table does not have: the refusal must land on the name, and the options
        // must not get a chance to look like the reason.
        final account = accountOf(
          content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
          columns: const {'Page': 'title', '类别': 'multi_select'},
          options: realOptions,
          map: const NotionPropertyMap(tags: 'Tags'),
        );

        final blocked = account.blocked.single;
        expect(blocked.why, NotionAccountWhy.columnAbsent);
        // The name the reader configured travels into the line: "there is no
        // column" without "called what" is not an answer they can use.
        expect(blocked.name, 'Tags');
      },
    );
  });

  group('what a write costs', () {
    test('a body that fits in one append is quoted as one request', () {
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(9),
        intent: NotionWriteIntent.update,
      );

      expect(account.requestsTotal, 2);
      expect(account.requests.first.purpose, NotionRequestPurpose.properties);
      expect(account.requests.first.items, 4);
      expect(account.bodyChunks.single.items, 9);
      expect(account.bodyChunks.single.firstBlock, 0);
      expect(account.blocksSent, 9);
    });

    test('the chunk boundary is Notion\'s own, read from the app limits', () {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(limit),
        intent: NotionWriteIntent.update,
      );

      // Exactly at the cap: one append, and the cap is not treated as
      // "one over here". A chunking bug off by one is invisible at nine blocks and
      // costs a whole failed write at a hundred.
      expect(account.bodyChunks, hasLength(1));
      expect(account.bodyChunks.single.items, limit);
    });

    test('one block past the cap is a second request, not a rejected one', () {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(limit + 1),
        intent: NotionWriteIntent.update,
      );

      expect(account.bodyChunks, hasLength(2));
      expect(account.bodyChunks.map((c) => c.items), [limit, 1]);
      expect(account.bodyChunks.map((c) => c.firstBlock), [0, limit]);
      expect(account.requestsTotal, 3);
      expect(account.bodyChunks.every((c) => c.items <= limit), isTrue);
    });

    test('a long body is quoted in whole chunks that add up to the body', () {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(limit * 2 + 50),
        intent: NotionWriteIntent.update,
      );

      final chunks = account.bodyChunks;
      expect(chunks, hasLength(3));
      expect(chunks.fold<int>(0, (sum, c) => sum + c.items), limit * 2 + 50);
      // The resume points are contiguous: every block index appears in exactly one
      // chunk, which is what makes a retry land after the reader rather than over
      // the top of it.
      var expected = 0;
      for (final chunk in chunks) {
        expect(chunk.firstBlock, expected);
        expected += chunk.items;
      }
      expect(expected, limit * 2 + 50);
    });

    test('a body whose blocks all failed to map quotes no append', () {
      // A picture whose address cannot be made absolute leaves no child. The
      // account must not promise an append for an empty children array, and must
      // not silently drop the fact that the body was left out.
      final account = accountOf(
        content: fullContent,
        // No leading slash and no scheme: not resolvable against a site origin.
        blocks: const [
          ArticleImageBlock(id: 'a', src: 'uploads/a.png', alt: '春'),
        ],
        webBaseUrl: 'https://example.test',
        intent: NotionWriteIntent.update,
      );

      expect(account.blocksTotal, 1);
      expect(account.blocksSent, 0);
      expect(account.bodyChunks, isEmpty);
      expect(account.requestsTotal, 1);
      expect(account.degraded.any((item) => item.field == 'body'), isTrue);
      expect(account.written.any((item) => item.field == 'body'), isFalse);
    });

    test('the request list and the answer agree, always', () {
      // The invariant the whole type rests on: `canWrite` is read off the request
      // list, so a screen showing "2 requests" and a sender making 3 cannot both be
      // true. Enumerated across the shapes this file can build.
      final cases = <NotionWriteAccount>[
        accountOf(content: fullContent, blocks: paragraphs(4)),
        accountOf(content: const NotionWriteContent(title: '一首诗')),
        accountOf(
          content: fullContent,
          columns: const {'Excerpt': 'rich_text'},
          options: const {},
          map: const NotionPropertyMap(summary: 'Excerpt'),
        ),
        accountOf(
          content: const NotionWriteContent(title: '一首诗'),
          columns: realTable,
          map: const NotionPropertyMap(title: 'Rank'),
        ),
      ];

      for (final account in cases) {
        expect(
          account.canWrite,
          account.requests.isNotEmpty,
          reason: account.toString(),
        );
        expect(
          account.requests
              .where(
                (request) => request.purpose == NotionRequestPurpose.properties,
              )
              .length,
          lessThanOrEqualTo(1),
        );
        expect(
          account.bodyChunks.every(
            (chunk) =>
                chunk.items > 0 &&
                chunk.items <= AppLimits.notionBlockChildrenPerRequest,
          ),
          isTrue,
        );
      }
    });
  });

  group('the text the write sends', () {
    test('the unit count matches what the serializer emits', () {
      // The cross-check with the payload: the account says "N characters", and the
      // number must be the one that leaves the app. Tags joining into one text
      // item, a title trimmed, a date that costs nothing - all of it has to land in
      // the same total, or the figure shown to a reader is decoration.
      final content = const NotionWriteContent(
        title: '  一首诗  ',
        slug: 'yi-shou',
        summary: '关于春天，也关于别的',
        tags: ['诗歌', '小说'],
      );
      final plan = planOf(content: content);
      final account = NotionWriteAccount.from(
        content: content,
        plan: plan,
        intent: NotionWriteIntent.update,
      );

      expect(
        account.propertyUnits,
        unitsOf(notionWriteProperties(plan: plan, content: content)),
      );
      expect(account.richTextUnits, account.propertyUnits);
    });

    test('text past the item ceiling is counted in items, not only in units', () {
      final long = '春' * (AppLimits.notionRichTextMaxUnits + 500);
      final account = accountOf(
        content: NotionWriteContent(title: '一首诗', summary: long),
        intent: NotionWriteIntent.update,
      );

      expect(account.propertyUnits, '一首诗'.length + long.length);
      // The reader is told the write is not one text item: what Notion returns as
      // a 400 without this being said is the same write, later and further away.
      expect(account.richTextItemsEstimate, 2);
    });

    test('an article that carries only a title counts only it', () {
      // A date costs no text, an empty tag list costs none, and the estimate has to
      // be 1 and not 0 - a write that sends nothing is a different account from one
      // that sends a name.
      final account = accountOf(
        content: const NotionWriteContent(title: '一首诗'),
        columns: const {'Page': 'title', 'Date': 'date'},
        map: const NotionPropertyMap(),
      );

      expect(account.propertyUnits, '一首诗'.length);
      expect(account.richTextUnits, '一首诗'.length);
      expect(account.richTextItemsEstimate, 1);
      expect(account.written.map((item) => item.field), ['title']);
    });

    test('body text is counted from the blocks that will be appended', () {
      final blocks = [
        paragraph('第一段'),
        const ArticleTextBlock(
          id: 'q',
          kind: ArticleTextKind.quote,
          text: '引文',
          runs: [ArticleInlineRun(text: '引文')],
        ),
      ];
      final account = accountOf(
        content: fullContent,
        blocks: blocks,
        intent: NotionWriteIntent.update,
      );

      expect(
        account.bodyUnits,
        unitsOf(notionBlockChildren(blocks: blocks).children),
      );
      expect(account.richTextUnits, account.propertyUnits + account.bodyUnits);
    });
  });

  group('the picture', () {
    test('pictures that arrive as links still leave the cover column empty', () {
      final account = accountOf(
        content: fullContent,
        blocks: [
          paragraph('第一段'),
          const ArticleImageBlock(
            id: 'a',
            src: 'https://example.test/uploads/a.png',
            alt: '春',
          ),
        ],
        intent: NotionWriteIntent.update,
      );

      final image = account.itemsFor('image').single;
      expect(image.why, NotionAccountWhy.imageNotWritable);
      // Degraded and not blocked: the picture does reach the page, only not as the
      // row's cover.
      expect(image.state, NotionAccountItemState.degraded);
      expect(image.count, 1);
      // Two requests - the columns and the one append - and not a third for the
      // picture. An app with no file transport has no business quoting one: the
      // number on the screen would be a promise the sender cannot keep.
      expect(account.requestsTotal, 2);
    });

    test('a file the app is holding is refused, and named', () {
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(2),
        imageFileName: '春.jpg',
        intent: NotionWriteIntent.update,
      );

      final image = account.itemsFor('image').single;
      expect(image.state, NotionAccountItemState.blocked);
      expect(image.detail, '春.jpg');
      expect(
        account.items.where((item) => item.kind == NotionAccountItemKind.image),
        hasLength(1),
      );
      // The refusal costs nothing to send, and it does not stop the rest.
      expect(account.canWrite, isTrue);
    });

    test('an article with no picture says nothing about one', () {
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(2),
        intent: NotionWriteIntent.update,
      );

      expect(
        account.items.where((item) => item.kind == NotionAccountItemKind.image),
        isEmpty,
      );
    });

    test('a picture that cannot be written at all is a refusal', () {
      // No absolute address, so no child: the article's picture neither becomes a
      // cover nor reaches the page. That is a different sentence from the case
      // where the body carries it, and the state says which.
      final account = accountOf(
        content: fullContent,
        blocks: const [
          ArticleImageBlock(id: 'a', src: 'uploads/a.png', alt: '春'),
        ],
        webBaseUrl: 'https://example.test',
        intent: NotionWriteIntent.update,
      );

      final image = account.itemsFor('image').single;
      expect(image.state, NotionAccountItemState.blocked);
      expect(image.count, 0);
    });
  });

  group('the body\'s losses', () {
    test('repeated losses of one kind are one line with a count', () {
      final blocks = [
        const ArticleTextBlock(
          id: 'q1',
          kind: ArticleTextKind.quote,
          text: '引文一',
          runs: [ArticleInlineRun(text: '引文一')],
          attribution: '某处',
        ),
        const ArticleTextBlock(
          id: 'q2',
          kind: ArticleTextKind.quote,
          text: '引文二',
          runs: [ArticleInlineRun(text: '引文二')],
          attribution: '某处',
        ),
        const ArticleImageBlock(
          id: 'a',
          src: 'https://example.test/a.png',
          alt: '春',
        ),
      ];
      final account = accountOf(
        content: fullContent,
        blocks: blocks,
        intent: NotionWriteIntent.update,
      );

      final attribution = account.degraded.firstWhere(
        (item) => item.why == NotionAccountWhy.attributionNotWritten,
      );
      expect(attribution.count, 2);
      expect(
        account.degraded.where(
          (item) => item.why == NotionAccountWhy.attributionNotWritten,
        ),
        hasLength(1),
      );
      expect(
        account.degraded.any(
          (item) => item.why == NotionAccountWhy.imageAltNotWritten,
        ),
        isTrue,
      );
    });

    test('a clamped heading is reported as the body arriving changed', () {
      final account = accountOf(
        content: fullContent,
        blocks: const [
          ArticleTextBlock(
            id: 'h',
            kind: ArticleTextKind.heading,
            text: '章',
            runs: [ArticleInlineRun(text: '章')],
            level: 4,
          ),
        ],
        intent: NotionWriteIntent.update,
      );

      final clamp = account.degraded.single;
      expect(clamp.why, NotionAccountWhy.headingLevelClamped);
      expect(clamp.kind, NotionAccountItemKind.body);
      expect(clamp.count, 1);
      // Written, not refused: the heading does arrive, one level up.
      expect(clamp.state, NotionAccountItemState.degraded);
    });
  });

  group('sending in order, resuming at a boundary', () {
    test('all requests come back when nothing was sent', () {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(limit + 5),
        intent: NotionWriteIntent.update,
      );

      expect(account.remainingAfter(0), account.requests);
      expect(account.remainingAfter(account.requests.length), isEmpty);
    });

    test('a retry starts at a whole chunk and never inside one', () {
      final limit = AppLimits.notionBlockChildrenPerRequest;
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(limit * 2 + 5),
        intent: NotionWriteIntent.update,
      );

      // Two requests are already out: the properties, and the first append.
      final remaining = account.remainingAfter(2);
      expect(remaining.first.purpose, NotionRequestPurpose.bodyChunk);
      // Block 100, not block 37: Notion gives an append no idempotency key, so a
      // part-sent chunk re-sent is the same blocks twice in the author's page.
      expect(remaining.first.firstBlock, limit);
      expect(remaining.map((request) => request.purpose), [
        NotionRequestPurpose.bodyChunk,
        NotionRequestPurpose.bodyChunk,
      ]);
      expect(remaining.fold<int>(0, (sum, r) => sum + r.items), limit + 5);
    });

    test('a resume count from a different write is refused', () {
      final account = accountOf(
        content: fullContent,
        blocks: paragraphs(3),
        intent: NotionWriteIntent.update,
      );

      expect(
        () => account.remainingAfter(3),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message,
            'message',
            contains('2 requests'),
          ),
        ),
      );
      expect(() => account.remainingAfter(-1), throwsArgumentError);
    });
  });

  group('the value of a line', () {
    test('two accounts built from the same parts say the same thing', () {
      final first = accountOf(
        content: fullContent,
        blocks: paragraphs(2),
        intent: NotionWriteIntent.update,
      );
      final again = accountOf(
        content: fullContent,
        blocks: paragraphs(2),
        intent: NotionWriteIntent.update,
      );

      // A screen that recomputes on every keystroke must not see a change where
      // there is none, or a confirmation dialog flickers and a test cannot pin an
      // account by its content.
      expect(first.items, again.items);
      expect(first.requests, again.requests);
      expect(first.toString(), again.toString());
      expect(
        first.items.first,
        isNot(
          const NotionAccountItem(
            kind: NotionAccountItemKind.property,
            field: 'title',
            state: NotionAccountItemState.written,
            why: NotionAccountWhy.columnWritten,
            name: 'Excerpt',
          ),
        ),
      );
    });

    test('lines can be fetched per slot, in the order they were listed', () {
      final account = accountOf(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文', '诗歌']),
        options: const {},
      );

      expect(account.itemsFor('tags'), hasLength(1));
      expect(account.itemsFor('nope'), isEmpty);
      expect(
        account.items.where((item) => item.field == 'tags'),
        account.itemsFor('tags'),
      );
    });

    test('the two inputs that contradict each other are refused', () {
      expect(
        () => NotionWriteAccount.from(
          content: fullContent,
          plan: planOf(content: fullContent),
          blocks: paragraphs(2),
        ),
        throwsArgumentError,
      );
      expect(
        () => NotionWriteAccount.from(
          content: fullContent,
          plan: planOf(content: fullContent),
          body: notionBlockChildren(blocks: paragraphs(2)),
        ),
        throwsArgumentError,
      );
    });

    test('a line says what it is, in a form a log can carry', () {
      const line = NotionAccountItem(
        kind: NotionAccountItemKind.property,
        field: 'tags',
        state: NotionAccountItemState.blocked,
        why: NotionAccountWhy.optionMissing,
        name: 'Tags',
        detail: 'multi_select',
        words: ['散文'],
        count: 2,
      );

      expect(
        line.toString(),
        'tags blocked by NotionAccountWhy.optionMissing(Tags) x2',
      );
      expect(
        const NotionRequestPlan(
          purpose: NotionRequestPurpose.bodyChunk,
          items: 100,
          firstBlock: 100,
        ).toString(),
        'bodyChunk(100,#100)',
      );
      expect(
        const NotionRequestPlan(
          purpose: NotionRequestPurpose.properties,
          items: 4,
        ).blockCount,
        0,
      );
      expect(
        const NotionRequestPlan(
          purpose: NotionRequestPurpose.bodyChunk,
          items: 7,
          firstBlock: 0,
        ).blockCount,
        7,
      );
    });
  });
}
