import 'dart:convert';
import 'dart:io';

import 'package:belog/features/blog/data/datasources/article_document_codec.dart';
import 'package:belog/features/blog/data/datasources/nowave_article_codec.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _loadGoldenFixtures() {
  final file = File('test/fixtures/content_contract_v1_fixtures.json');
  if (!file.existsSync()) {
    throw StateError('Shared Content Contract v1 fixture file must exist');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  group('Content Contract v1 golden fixtures', () {
    final corpus = _loadGoldenFixtures();
    final validFixtures = (corpus['valid'] as List)
        .cast<Map<String, dynamic>>();
    final invalidFixtures = (corpus['invalid'] as List)
        .cast<Map<String, dynamic>>();

    test('all valid fixtures decode cleanly with matching block counts', () {
      expect(validFixtures.length, greaterThanOrEqualTo(4));
      for (final fixture in validFixtures) {
        final name = fixture['name'] as String;
        final version = fixture['contentBlocksVersion'] as int;
        final blocks = fixture['contentBlocks'] as List<dynamic>;

        final document = decodeArticleDocument(
          version: version,
          blocks: blocks,
        );
        expect(document, isNotNull, reason: 'fixture $name should decode');
        expect(
          document!.supported,
          isTrue,
          reason: 'fixture $name must be supported',
        );
        expect(document.version, version);
        expect(document.blocks.length, blocks.length);
      }
    });

    test('all invalid fixtures fail closed in decodeArticleDocument', () {
      expect(invalidFixtures.length, greaterThanOrEqualTo(10));
      for (final fixture in invalidFixtures) {
        final name = fixture['name'] as String;
        final document = decodeArticleDocument(
          version: fixture['contentBlocksVersion'],
          blocks: fixture['contentBlocks'],
        );
        expect(
          document?.supported ?? false,
          isFalse,
          reason: 'invalid fixture $name must fail closed',
        );
      }
    });

    test(
      'attributed quote fixture is diagnosed with quoteAttribution issue',
      () {
        final quoteFixture = validFixtures.firstWhere(
          (item) => item['name'] == 'v1-quote-with-attribution',
        );
        final document = decodeArticleDocument(
          version: quoteFixture['contentBlocksVersion'],
          blocks: quoteFixture['contentBlocks'],
        )!;
        final diagnosis = diagnoseEditableBody(document);
        expect(diagnosis.isEditable, isFalse);
        expect(editableBodyOf(document), isNull);
        expect(diagnosis.issues, hasLength(1));
        expect(
          diagnosis.issues.first.reason,
          EditableBodyIssueReason.quoteAttribution,
        );
        expect(diagnosis.issues.first.blockIndex, 0);
        expect(diagnosis.issues.first.blockType, 'quote');
        expect(diagnosis.issues.first.blockId, 'blk-attributed-quote');
      },
    );
  });

  group('preserveStableBlockIds and articleBodyPayload', () {
    test(
      'preserves stored block IDs for unchanged blocks in v0 and v1 payloads',
      () {
        final previousV0 = <Map<String, dynamic>>[
          {'id': 'srv-p1', 'type': 'paragraph', 'text': '第一段原文。'},
          {'id': 'srv-p2', 'type': 'paragraph', 'text': '第二段未改。'},
        ];
        final updatedV0 = articleBodyPayload(
          content: '第一段修改后。\n\n第二段未改。',
          previousBlocks: previousV0,
        );
        expect(updatedV0.version, 0);
        expect(updatedV0.blocks, hasLength(2));
        expect(updatedV0.blocks[0]['id'], isNot('srv-p1'));
        expect(updatedV0.blocks[1]['id'], 'srv-p2');

        final previousV1 = <Map<String, dynamic>>[
          {'id': 'srv-h1', 'type': 'heading', 'level': 2, 'text': '序章'},
          {'id': 'srv-q1', 'type': 'quote', 'text': '风从海面吹来。'},
        ];
        final updatedV1 = articleBodyPayload(
          content: '## 序章\n\n> 风从海面吹来。\n\n新加的一段正文。',
          previousBlocks: previousV1,
        );
        expect(updatedV1.version, 1);
        expect(updatedV1.blocks, hasLength(3));
        expect(updatedV1.blocks[0]['id'], 'srv-h1');
        expect(updatedV1.blocks[1]['id'], 'srv-q1');
        expect(updatedV1.blocks[2]['id'], isNot(isIn(['srv-h1', 'srv-q1'])));
      },
    );

    test(
      'honors explicit client-preserved IDs and avoids duplicate collisions',
      () {
        final previous = <Map<String, dynamic>>[
          {'id': 'blk-1', 'type': 'paragraph', 'text': '旧内容'},
          {'id': 'blk-2', 'type': 'paragraph', 'text': '保持不变'},
        ];
        final reconciled = preserveStableBlockIds([
          {'id': 'blk-1', 'type': 'paragraph', 'text': '已小修的新内容'},
          {'id': 'fresh-uuid', 'type': 'paragraph', 'text': '保持不变'},
        ], previous);
        expect(reconciled.map((b) => b['id']).toList(), ['blk-1', 'blk-2']);
      },
    );
  });

  group('diagnoseEditableBody', () {
    test('reports unsupportedDocument for unsupported documents', () {
      final diagnosis = diagnoseEditableBody(
        const ArticleDocument.unsupported(99),
      );
      expect(diagnosis.isEditable, isFalse);
      expect(diagnosis.issues, hasLength(1));
      expect(
        diagnosis.issues.first.reason,
        EditableBodyIssueReason.unsupportedDocument,
      );
    });

    test(
      'reports multilineHeading with accurate index after leading cover image',
      () {
        final document = decodeArticleDocument(
          version: 1,
          blocks: const [
            {
              'id': 'cover-1',
              'type': 'image',
              'src': '/api/media/cover',
              'alt': '',
            },
            {
              'id': 'h-multi',
              'type': 'heading',
              'level': 2,
              'text': '第一行标题\n第二行标题',
            },
          ],
        )!;
        final diagnosis = diagnoseEditableBody(document);
        expect(diagnosis.isEditable, isFalse);
        expect(editableBodyOf(document), isNull);
        expect(diagnosis.issues, hasLength(1));
        expect(
          diagnosis.issues.first.reason,
          EditableBodyIssueReason.multilineHeading,
        );
        expect(diagnosis.issues.first.blockIndex, 1);
        expect(diagnosis.issues.first.blockType, 'heading');
        expect(diagnosis.issues.first.blockId, 'h-multi');
      },
    );

    test('returns editableBody and no issues for clean literary documents', () {
      final document = decodeArticleDocument(
        version: 1,
        blocks: const [
          {'id': 'h1', 'type': 'heading', 'level': 2, 'text': '雨夜'},
          {'id': 'p1', 'type': 'paragraph', 'text': '干净的文学段落。'},
        ],
      )!;
      final diagnosis = diagnoseEditableBody(document);
      expect(diagnosis.isEditable, isTrue);
      expect(diagnosis.issues, isEmpty);
      expect(diagnosis.editableBody!.markdown, '## 雨夜\n\n干净的文学段落。');
    });
  });
}
