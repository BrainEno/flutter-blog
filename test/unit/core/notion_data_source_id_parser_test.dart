import 'package:belog/core/notion/notion_data_source_id_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const canonical = '01234567-89ab-cdef-0123-456789abcdef';
  const compact = '0123456789abcdef0123456789abcdef';

  group('parseNotionDataSourceId', () {
    test('accepts a canonical dashed UUID and normalizes case/whitespace', () {
      final result = parseNotionDataSourceId('  ${canonical.toUpperCase()}  ');

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isFalse);
      expect(result.issue, isNull);
    });

    test('converts a compact 32-hex ID into canonical dashed UUID form', () {
      final result = parseNotionDataSourceId(compact.toUpperCase());

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isFalse);
    });

    test('extracts database ID from a full notion.so URL and ignores ?v=', () {
      final result = parseNotionDataSourceId(
        'https://www.notion.so/myworkspace/My-Blog-$compact'
        '?v=fedcba9876543210fedcba9876543210&pvs=4#section',
      );

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isTrue);
    });

    test('extracts database ID from a custom *.notion.site URL', () {
      final result = parseNotionDataSourceId(
        'https://braineno.notion.site/Essays-$compact?v=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isTrue);
    });

    test('extracts database ID when scheme is omitted on a Notion URL', () {
      final result = parseNotionDataSourceId(
        'www.notion.so/workspace/$compact?v=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isTrue);
    });

    test('extracts a dashed UUID directly from a Notion URL path segment', () {
      final result = parseNotionDataSourceId(
        'https://notion.so/team/Blog-$canonical',
      );

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isTrue);
    });

    test('extracts ID from a Notion URL with percent-encoded Chinese slug', () {
      final result = parseNotionDataSourceId(
        'https://www.notion.so/%E5%8D%9A%E5%AE%A2%E6%96%87%E7%AB%A0-$compact?v=11111111111111111111111111111111',
      );

      expect(result.isValid, isTrue);
      expect(result.normalizedId, canonical);
      expect(result.extractedFromUrl, isTrue);
    });

    test('rejects blank input with empty issue', () {
      final result = parseNotionDataSourceId('   \t\n  ');

      expect(result.isValid, isFalse);
      expect(result.normalizedId, isNull);
      expect(result.issue, NotionDataSourceIdIssue.empty);
    });

    test('rejects non-Notion URLs with unrecognizedHost issue', () {
      final result = parseNotionDataSourceId(
        'https://example.com/database/$compact',
      );

      expect(result.isValid, isFalse);
      expect(result.issue, NotionDataSourceIdIssue.unrecognizedHost);
    });

    test(
      'rejects spoofing domains that only contain notion.so as substring',
      () {
        final result = parseNotionDataSourceId(
          'https://evil-notion.so/$compact',
        );

        expect(result.isValid, isFalse);
        expect(result.issue, NotionDataSourceIdIssue.unrecognizedHost);
      },
    );

    test('rejects a Notion URL without a 32-hex ID in the path', () {
      final result = parseNotionDataSourceId(
        'https://www.notion.so/myworkspace/getting-started?v=$compact',
      );

      expect(result.isValid, isFalse);
      expect(result.issue, NotionDataSourceIdIssue.invalidFormat);
    });

    test('rejects malformed non-hex strings', () {
      final result = parseNotionDataSourceId(
        'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz',
      );

      expect(result.isValid, isFalse);
      expect(result.issue, NotionDataSourceIdIssue.invalidFormat);
    });
  });
}
