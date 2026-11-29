import 'package:belog/features/blog/data/notion/notion_api_client.dart';
import 'package:belog/features/blog/domain/notion/notion_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

/// Notion blocks in both directions.
///
/// Reading must not lose a paragraph silently, and writing must refuse - with a
/// note - a body Notion cannot hold losslessly, rather than flattening a table
/// into prose and calling it done.
void main() {
  const converter = NotionBlockConverter();

  NotionBlock block(String type, Map<String, Object?> data, {bool children = false}) =>
      NotionBlock(
        id: 'b',
        type: type,
        data: data,
        hasChildren: children,
      );

  Map<String, Object?> text(String value) => {
    'rich_text': [
      {
        'type': 'text',
        'plain_text': value,
        'text': {'content': value},
      },
    ],
  };

  group('reading', () {
    test('paragraphs and headings become Markdown', () {
      final result = converter.toMarkdown(
        NotionChildBlocks(
          blocks: [
            block('heading_1', text('Chapter')),
            block('paragraph', text('Some words.')),
            block('heading_2', text('Section')),
          ],
          complete: true,
        ),
      );
      expect(result.markdown, contains('# Chapter'));
      expect(result.markdown, contains('Some words.'));
      expect(result.markdown, contains('## Section'));
      expect(result.loss.notes, isEmpty);
    });

    test('lists keep their items, tasks keep their checkbox', () {
      final result = converter.toMarkdown(
        NotionChildBlocks(
          blocks: [
            block('bulleted_list_item', text('one')),
            block('numbered_list_item', text('two')),
            block('to_do', {...text('done thing'), 'checked': true}),
            block('to_do', {...text('open thing'), 'checked': false}),
          ],
          complete: true,
        ),
      );
      expect(result.markdown, contains('- one'));
      expect(result.markdown, contains('1. two'));
      expect(result.markdown, contains('[x]'));
      expect(result.markdown, contains('[ ]'));
    });

    test('code keeps its language and its text', () {
      final result = converter.toMarkdown(
        NotionChildBlocks(
          blocks: [
            block('code', {
              'rich_text': [
                {
                  'plain_text': 'final x = 1;',
                  'text': {'content': 'final x = 1;'},
                },
              ],
              'language': 'dart',
            }),
          ],
          complete: true,
        ),
      );
      expect(result.markdown, contains('```dart'));
      expect(result.markdown, contains('final x = 1;'));
    });

    test('a table is flattened and counted, not dropped', () {
      final result = converter.toMarkdown(
        NotionChildBlocks(
          blocks: [
            block('table', {
              'table_width': 2,
            }, children: true),
            block('table_row', {
              'cells': [
                [
                  {'plain_text': 'A'},
                ],
                [
                  {'plain_text': 'B'},
                ],
              ],
            }),
          ],
          complete: true,
        ),
      );
      expect(result.markdown, contains('A'));
      expect(result.markdown, contains('B'));
      expect(result.loss.flattenedBlocks, greaterThan(0));
    });

    test('an unsupported block is reported, never silently skipped', () {
      final result = converter.toMarkdown(
        NotionChildBlocks(
          blocks: [block('mystery_widget', text('unreadable'))],
          complete: true,
        ),
      );
      expect(result.loss.droppedBlocks, greaterThan(0));
      expect(result.loss.notes, isNotEmpty);
    });

    test('an incomplete read is reported', () {
      final result = converter.toMarkdown(
        const NotionChildBlocks(blocks: [], complete: false),
      );
      expect(result.loss.notes, contains('notion.body_truncated'));
    });

    test('an expired image link is counted', () {
      final result = converter.toMarkdown(
        NotionChildBlocks(
          blocks: [
            block('image', {
              'type': 'file',
              'file': {
                'url': 'https://signed.example/expired',
                'expiry_time': '2020-01-01T00:00:00.000Z',
              },
            }),
          ],
          complete: true,
        ),
      );
      expect(result.loss.imageUrlsExpired, 1);
      expect(result.loss.notes, contains('notion.image_without_url'));
    });
  });

  group('writing', () {
    test('Markdown becomes blocks', () {
      final result = converter.toBlocks(
        '# Title\n\nA paragraph with **bold**.\n\n- item\n\n> quote',
      );
      expect(result.refused, isFalse);
      expect(result.blocks, isNotEmpty);
      final types = result.blocks
          .map((block) => (block.values.first as Map)['type'])
          .toList();
      expect(types, contains('heading_1'));
      expect(types, contains('paragraph'));
      expect(types, contains('bulleted_list_item'));
      expect(types, contains('quote'));
    });

    test('a long paragraph is split at the 2000-character text limit', () {
      final long = 'word ' * 600; // ~3000 characters
      final result = converter.toBlocks(long);
      expect(result.refused, isFalse);
      for (final block in result.blocks) {
        final payload = block.values.first as Map;
        final rich = payload['rich_text'] as List;
        for (final part in rich) {
          final content =
              ((part as Map)['text'] as Map)['content'] as String;
          expect(content.length, lessThanOrEqualTo(2000));
        }
      }
    });

    test('a table is refused rather than flattened', () {
      final result = converter.toBlocks('| a | b |\n| - | - |\n| 1 | 2 |');
      expect(result.refused, isTrue);
      expect(result.refusalNotes, isNotEmpty);
      expect(result.blocks, isEmpty);
    });

    test('raw HTML is refused', () {
      final result = converter.toBlocks('<div class="x">hi</div>');
      expect(result.refused, isTrue);
    });

    test('an empty body produces no blocks and no refusal', () {
      final result = converter.toBlocks('   ');
      expect(result.blocks, isEmpty);
      expect(result.refused, isFalse);
    });

    test('a round trip through blocks keeps the words', () {
      final written = converter.toBlocks(
        '## Heading\n\nFirst paragraph.\n\nSecond paragraph.',
      );
      final blocks = <NotionBlock>[];
      for (final block in written.blocks) {
        blocks.add(NotionBlock.fromJson(block.cast<String, Object?>()));
      }
      final read = converter.toMarkdown(
        NotionChildBlocks(blocks: blocks, complete: true),
      );
      expect(read.markdown, contains('Heading'));
      expect(read.markdown, contains('First paragraph.'));
      expect(read.markdown, contains('Second paragraph.'));
    });
  });
}
