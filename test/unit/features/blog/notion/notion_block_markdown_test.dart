import 'package:belog/features/blog/domain/notion/notion_block.dart';
import 'package:belog/features/blog/domain/notion/notion_block_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

/// A block as Notion writes it.
Map<String, dynamic> _block(
  String type, [
  Map<String, dynamic> payload = const {},
]) => <String, dynamic>{'id': 'b1', 'type': type, type: payload};

/// A text-bearing block.
Map<String, dynamic> _text(String type, String text) =>
    _block(type, {
      'rich_text': [
        {'plain_text': text, 'href': null},
      ],
    });

void main() {
  group('the blocks a reader sees', () {
    test('a paragraph is a paragraph', () {
      expect(
        notionBlocksToMarkdown([_text('paragraph', '你好，世界')]),
        '你好，世界',
      );
    });

    test('a heading keeps its level', () {
      expect(notionBlocksToMarkdown([_text('heading_1', '一')]), '# 一');
      expect(notionBlocksToMarkdown([_text('heading_2', '二')]), '## 二');
      expect(notionBlocksToMarkdown([_text('heading_3', '三')]), '### 三');
    });

    test('a list item is a list item', () {
      expect(
        notionBlocksToMarkdown([_text('bulleted_list_item', '一')]),
        '- 一',
      );
      expect(
        notionBlocksToMarkdown([_text('numbered_list_item', '一')]),
        '1. 一',
      );
    });

    test('a to-do keeps whether it is done', () {
      expect(
        notionBlocksToMarkdown([
          _block('to_do', {
            'rich_text': [
              {'plain_text': '写代码'},
            ],
            'checked': true,
          }),
        ]),
        '- [x] 写代码',
      );
      expect(
        notionBlocksToMarkdown([
          _block('to_do', {
            'rich_text': [
              {'plain_text': '写代码'},
            ],
            'checked': false,
          }),
        ]),
        '- [ ] 写代码',
      );
    });

    test('a quote is quoted', () {
      expect(notionBlocksToMarkdown([_text('quote', '一句话')]), '> 一句话');
    });

    test('a code block keeps its language and its code', () {
      expect(
        notionBlocksToMarkdown([
          _block('code', {
            'rich_text': [
              {'plain_text': 'print(1)'},
            ],
            'language': 'python',
          }),
        ]),
        '```python\nprint(1)\n```',
      );
    });

    test('a divider is a divider', () {
      expect(notionBlocksToMarkdown([_block('divider')]), '---');
    });
  });

  group('a block the app does not know', () {
    test('is announced, not dropped', () {
      final markdown = notionBlocksToMarkdown([
        _text('paragraph', '前面'),
        _text('table_row', '这一行没人认识'),
      ]);

      expect(markdown, contains('前面'));
      expect(markdown, contains('table_row'));
      expect(markdown, contains('不支持'));
    });

    test('a block with no type at all is announced too', () {
      const raw = <String, dynamic>{'id': 'b1'};

      expect(
        notionBlocksToMarkdown([NotionBlock(raw: raw)]),
        contains('unknown'),
      );
    });
  });

  group('a picture', () {
    test('that Notion hosts is announced, not linked', () {
      final markdown = notionBlocksToMarkdown([
        _block('image', {
          'type': 'file',
          'file': {'url': 'https://s3.notion-static.example/secret.png'},
        }),
      ]);

      expect(markdown, contains('图片'));
      expect(markdown, isNot(contains('notion-static')));
    });

    test('that the workspace links to keeps its link', () {
      final markdown = notionBlocksToMarkdown([
        _block('image', {
          'type': 'external',
          'external': {'url': 'https://example.com/a.png'},
        }),
      ]);

      expect(markdown, contains('https://example.com/a.png'));
    });
  });

  group('a link', () {
    test('keeps where it goes', () {
      final markdown = notionBlocksToMarkdown([
        _block('paragraph', {
          'rich_text': [
            {'plain_text': 'Notion', 'href': 'https://notion.so'},
          ],
        }),
      ]);

      expect(markdown, '[Notion](https://notion.so)');
    });
  });

  group('a block with children', () {
    test('renders the children under it', () {
      const toggle = NotionBlock(
        raw: {
          'id': 'b1',
          'type': 'toggle',
          'toggle': {
            'rich_text': [
              {'plain_text': '展开'},
            ],
          },
        },
        children: [
          NotionBlock(
            raw: {
              'id': 'b2',
              'type': 'paragraph',
              'paragraph': {
                'rich_text': [
                  {'plain_text': '里面的内容'},
                ],
              },
            },
          ),
        ],
      );

      final markdown = notionBlocksToMarkdown([toggle]);

      expect(markdown, contains('展开'));
      expect(markdown, contains('里面的内容'));
    });
  });
}
