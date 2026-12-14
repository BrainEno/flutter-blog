import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/domain/notion/notion_write_outcome.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_block.dart';
import 'package:belog/features/blog/domain/notion/notion_block_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

/// The body write, checked against the body read.
///
/// Shape tests here build the blocks they need rather than typing Markdown for
/// them: this file's job is the block mapping, and a test that reaches its
/// answer through the Markdown parser fails on the parser's rules instead of on
/// the payload's. The last group does use the parser, in both directions,
/// because that pair is the round trip worth keeping honest.
void main() {
  Map<String, dynamic> bodyOf(Map<String, dynamic> child) {
    final type = child['type']! as String;
    return child[type]! as Map<String, dynamic>;
  }

  List<Map<String, dynamic>> itemsOf(Map<String, dynamic> child) =>
      (bodyOf(child)['rich_text']! as List<Object?>)
          .cast<Map<String, dynamic>>()
          .toList();

  String textOf(Map<String, dynamic> child) => itemsOf(child)
      .map(
        (item) => (item['text']! as Map<String, dynamic>)['content']! as String,
      )
      .join();

  ArticleTextBlock paragraph(String text, {List<ArticleInlineRun>? runs}) =>
      ArticleTextBlock(
        id: '',
        kind: ArticleTextKind.paragraph,
        text: text,
        runs: runs ?? [ArticleInlineRun(text: text)],
      );

  group('the body into Notion child blocks', () {
    test('a paragraph becomes a paragraph block', () {
      final write = notionBlockChildren(blocks: [paragraph('第一段话。')]);
      expect(write.children, hasLength(1));
      expect(write.children.single['type'], 'paragraph');
      expect(textOf(write.children.single), '第一段话。');
      expect(write.isClean, isTrue);
    });

    test('a body read from Markdown becomes the blocks the editor kept', () {
      final write = notionBlockChildrenFromMarkdown(markdown: '第一段话。\n\n第二段。');
      expect(write.children.map((child) => child['type']).toList(), <String>[
        'paragraph',
        'paragraph',
      ]);
    });

    test('the two levels the app reads back are written as they are', () {
      // Notion has a heading_1 this app never produces and no heading_4 at
      // all, and `heading_2`/`heading_3` are the types that come back with the
      // number they went out with. That is the reason for the table, not a
      // taste about how large a section title should look.
      final write = notionBlockChildren(
        blocks: [
          ArticleTextBlock(
            id: '',
            kind: ArticleTextKind.heading,
            text: '小节',
            runs: const [ArticleInlineRun(text: '小节')],
            level: 2,
          ),
          ArticleTextBlock(
            id: '',
            kind: ArticleTextKind.heading,
            text: '子节',
            runs: const [ArticleInlineRun(text: '子节')],
            level: 3,
          ),
        ],
      );
      expect(write.children.map((child) => child['type']).toList(), <String>[
        'heading_2',
        'heading_3',
      ]);
      expect(write.isClean, isTrue);
    });

    test('a fourth-level heading is written as a third, and said so', () {
      final write = notionBlockChildren(
        blocks: [
          ArticleTextBlock(
            id: '',
            kind: ArticleTextKind.heading,
            text: '太深了',
            runs: const [ArticleInlineRun(text: '太深了')],
            level: 4,
          ),
        ],
      );
      expect(write.children.single['type'], 'heading_3');
      expect(textOf(write.children.single), '太深了');
      expect(
        write.losses.map((loss) => loss.kind).toList(),
        <NotionBlockLossKind>[NotionBlockLossKind.headingLevelClamped],
      );
      expect(write.losses.single.blockIndex, 0);
      expect(write.losses.single.detail, contains('第 4 级'));
    });

    test('a level the reader would not return is reported too', () {
      // Unreachable through the Markdown entry (that parser clamps to 2..4),
      // but a versioned document is allowed to carry one, and silence here
      // would mean the author's heading changed level with nothing to read.
      final write = notionBlockChildren(
        blocks: [
          const ArticleTextBlock(
            id: '',
            kind: ArticleTextKind.heading,
            text: '一级',
            runs: [ArticleInlineRun(text: '一级')],
            level: 1,
          ),
        ],
      );
      expect(write.children.single['type'], 'heading_2');
      expect(
        write.losses.map((loss) => loss.kind).toList(),
        <NotionBlockLossKind>[NotionBlockLossKind.headingLevelClamped],
      );
    });

    test('marks become annotations, and only the ones that are on', () {
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          paragraph(
            '粗斜删底码平',
            runs: const [
              ArticleInlineRun(text: '粗', marks: {ArticleInlineMark.bold}),
              ArticleInlineRun(text: '斜', marks: {ArticleInlineMark.italic}),
              ArticleInlineRun(
                text: '删',
                marks: {ArticleInlineMark.strikethrough},
              ),
              ArticleInlineRun(text: '底', marks: {ArticleInlineMark.underline}),
              ArticleInlineRun(text: '码', marks: {ArticleInlineMark.code}),
              ArticleInlineRun(text: '平'),
            ],
          ),
        ],
      );
      expect(
        itemsOf(write.children.single)
            .map(
              (item) =>
                  (item['annotations'] as Map<String, dynamic>?)?.keys.single,
            )
            .toList(),
        <String?>['bold', 'italic', 'strikethrough', 'underline', 'code', null],
      );
      // The unmarked run sends no `annotations` key: Notion's five are false by
      // default, and five false flags per word is payload noise.
      expect(
        itemsOf(write.children.single).last.containsKey('annotations'),
        isFalse,
      );
    });

    test('a link is written where a write puts it', () {
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          paragraph(
            '这里',
            runs: const [
              ArticleInlineRun(text: '看 ', href: null),
              ArticleInlineRun(text: '这里', href: 'https://example.com/x'),
            ],
          ),
        ],
      );
      final linked = itemsOf(write.children.single)[1];
      final text = linked['text']! as Map<String, dynamic>;
      expect(text['content'], '这里');
      expect(
        (text['link']! as Map<String, dynamic>)['url'],
        'https://example.com/x',
      );
      // `href` is what Notion answers with, not what a write sends - and this
      // app's reader looks for `href`, so the round-trip test supplies it.
      expect(linked.containsKey('href'), isFalse);
    });

    test('a list is its items, not a container', () {
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          ArticleListBlock(
            id: '',
            ordered: false,
            items: [
              ArticleListItem(
                text: '甲',
                runs: const [ArticleInlineRun(text: '甲')],
              ),
              ArticleListItem(
                text: '乙',
                runs: const [ArticleInlineRun(text: '乙')],
              ),
            ],
          ),
          ArticleListBlock(
            id: '',
            ordered: true,
            items: [
              ArticleListItem(
                text: '一',
                runs: const [ArticleInlineRun(text: '一')],
              ),
            ],
          ),
        ],
      );
      expect(write.children.map((child) => child['type']).toList(), <String>[
        'bulleted_list_item',
        'bulleted_list_item',
        'numbered_list_item',
      ]);
      expect(textOf(write.children[2]), '一');
    });

    test('a code block keeps its language as the author wrote it', () {
      // Notion takes one of about ninety language names, and this repository
      // holds no copy of that list. Translating the fence tag here would be
      // inventing a table to go stale; the value crosses unchanged, and the
      // sender's error path is where an unknown one has to surface (未验证,
      // named in docs/multi-source-program.md).
      final write = notionBlockChildren(
        blocks: [
          const ArticleCodeBlock(
            id: '',
            language: 'python',
            code: 'print(1)\nprint(2)',
          ),
        ],
      );
      expect(write.children.single['type'], 'code');
      expect(bodyOf(write.children.single)['language'], 'python');
      expect(textOf(write.children.single), 'print(1)\nprint(2)');
    });

    test('the app default fence tag crosses as it is, without a report', () {
      final write = notionBlockChildrenFromMarkdown(
        markdown: '```\nhello\n```',
      );
      expect(
        bodyOf(write.children.single)['language'],
        articleDefaultCodeLanguage,
      );
      expect(write.isClean, isTrue);
    });

    test('a picture becomes an external address Notion can fetch', () {
      final write = notionBlockChildren(
        blocks: [
          const ArticleImageBlock(
            id: '',
            src: 'https://example.com/a.png',
            alt: '',
          ),
        ],
      );
      // `bodyOf` already unwrapped the type payload, which for a picture
      // *is* the `image` object: indexing it again is a null, not a shape.
      final image = bodyOf(write.children.single);
      expect(image['type'], 'external');
      expect(
        (image['external']! as Map<String, dynamic>)['url'],
        'https://example.com/a.png',
      );
      expect(write.isClean, isTrue);
    });

    test('a site-relative picture is resolved against the site', () {
      final write = notionBlockChildren(
        blocks: [
          const ArticleImageBlock(id: '', src: '/uploads/a.png', alt: ''),
        ],
        webBaseUrl: 'https://belog.example',
      );
      // `bodyOf` already unwrapped the type payload, which for a picture
      // *is* the `image` object: indexing it again is a null, not a shape.
      final image = bodyOf(write.children.single);
      expect(
        (image['external']! as Map<String, dynamic>)['url'],
        'https://belog.example/uploads/a.png',
      );
      expect(write.isClean, isTrue);
    });

    test('a relative picture with no site address is left out', () {
      // `webBaseUrl: ''` is the configured-but-empty case: passing '' keeps the
      // helper from falling back to a site address the test environment may or
      // may not define, so the assertion is about this file's behaviour.
      final write = notionBlockChildren(
        blocks: [
          const ArticleImageBlock(id: '', src: '/uploads/a.png', alt: ''),
        ],
        webBaseUrl: '',
      );
      expect(write.children, isEmpty);
      expect(
        write.losses.map((loss) => loss.kind).toList(),
        <NotionBlockLossKind>[NotionBlockLossKind.imageUrlNotAbsolute],
      );
      expect(write.losses.single.detail, '/uploads/a.png');
    });

    test('a caption is carried and an alt text is not, and both are said', () {
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          const ArticleImageBlock(
            id: '',
            src: 'https://example.com/cat.png',
            alt: '一只猫',
            caption: '窗台上的猫',
          ),
        ],
      );
      // `bodyOf` already unwrapped the type payload, which for a picture
      // *is* the `image` object: indexing it again is a null, not a shape.
      final image = bodyOf(write.children.single);
      expect(image.containsKey('alt'), isFalse);
      final caption = (image['caption']! as List<Object?>)
          .cast<Map<String, dynamic>>();
      expect(caption, hasLength(1));
      expect(
        (caption.single['text']! as Map<String, dynamic>)['content'],
        '窗台上的猫',
      );
      expect(
        write.losses.map((loss) => loss.kind).toList(),
        <NotionBlockLossKind>[NotionBlockLossKind.imageAltNotWritten],
      );
      expect(write.losses.single.detail, '一只猫');
    });

    test('a quote is written and its attribution is reported', () {
      // The block model carries an attribution the Markdown dialect cannot;
      // Notion's quote block has no field for it either. Folding it into the
      // quote would put words inside someone else's quotation marks.
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          const ArticleTextBlock(
            id: '',
            kind: ArticleTextKind.quote,
            text: '引用的一句话',
            runs: [ArticleInlineRun(text: '引用的一句话')],
            attribution: '某本书',
          ),
        ],
      );
      expect(write.children.single['type'], 'quote');
      expect(textOf(write.children.single), '引用的一句话');
      expect(
        write.losses.map((loss) => loss.kind).toList(),
        <NotionBlockLossKind>[NotionBlockLossKind.attributionNotWritten],
      );
      expect(write.losses.single.detail, '某本书');
    });

    test('an empty body writes no blocks and reports nothing', () {
      final write = notionBlockChildren(blocks: const []);
      expect(write.children, isEmpty);
      expect(write.losses, isEmpty);
      expect(write.isClean, isTrue);
    });

    test('every child keys its payload by its own type', () {
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          paragraph('段落'),
          const ArticleTextBlock(
            id: '',
            kind: ArticleTextKind.heading,
            text: '标题',
            runs: [ArticleInlineRun(text: '标题')],
            level: 2,
          ),
          const ArticleCodeBlock(id: '', language: 'text', code: '码'),
        ],
      );
      for (final child in write.children) {
        final type = child['type']! as String;
        expect(
          child.containsKey(type),
          isTrue,
          reason: 'missing $type payload',
        );
      }
    });
  });

  group('the body write read back by the app', () {
    /// Notion's read-only enrichment: an answer carries `plain_text` beside
    /// the content and `href` beside the link, and this app's reader looks for
    /// those two. The payload must not invent them, so the fixture does.
    Map<String, dynamic> asNotionWouldAnswer(Map<String, dynamic> child) {
      final type = child['type']! as String;
      final payload = Map<String, dynamic>.from(child[type]! as Map);
      final items = (payload['rich_text'] as List<Object?>?) ?? const [];
      payload['rich_text'] = <Map<String, dynamic>>[
        for (final entry in items)
          _withPlainText(entry! as Map<String, dynamic>),
      ];
      return <String, dynamic>{'type': type, type: payload};
    }

    List<NotionBlock> asBlocks(List<Map<String, dynamic>> children) => children
        .map((child) => NotionBlock(raw: asNotionWouldAnswer(child)))
        .toList();

    test('a body of every shape comes back as the same body', () {
      const markdown = '''
第一段话。

## 小节

### 子节

- 甲
- 乙

1. 一
2. 二

```python
print(1)
```

> 一句话

![](https://example.com/a.png)

最后一段。
''';
      final original = parseArticleMarkdown(markdown);
      expect(original, hasLength(9));
      final write = notionBlockChildrenFromMarkdown(markdown: markdown);
      expect(write.losses, isEmpty);
      final back = parseArticleMarkdown(
        notionBlocksToMarkdown(asBlocks(write.children)),
      );
      expect(back, hasLength(original.length));
      expect(sameArticleBlocks(original, back), isTrue);
    });

    test('marks cross one way: Notion keeps them, this app shows words', () {
      // `notionRichTextToMarkdown` reads `plain_text` and ignores annotations -
      // the app's own choice about what a Notion page needs to show. So
      // emphasis written from here is visible in the workspace and flattened in
      // the app: a real asymmetry, pinned so nobody discovers it as a surprise.
      final write = notionBlockChildren(
        blocks: <ArticleBlock>[
          paragraph(
            '重要的话',
            runs: const [
              ArticleInlineRun(text: '重要的话', marks: {ArticleInlineMark.bold}),
            ],
          ),
        ],
      );
      final item = itemsOf(write.children.single).single;
      expect((item['annotations']! as Map<String, dynamic>)['bold'], isTrue);
      final readBack = notionBlocksToMarkdown(asBlocks(write.children));
      expect(readBack.trim(), '重要的话');
      final back = parseArticleMarkdown(readBack).single as ArticleTextBlock;
      expect(back.runs, hasLength(1));
      expect(back.runs.single.marks, isEmpty);
    });
  });
}

Map<String, dynamic> _withPlainText(Map<String, dynamic> item) {
  final text = item['text']! as Map<String, dynamic>;
  final link = text['link'];
  return <String, dynamic>{
    ...item,
    'plain_text': text['content'],
    'href': link is Map<String, dynamic> ? link['url'] : null,
  };
}
