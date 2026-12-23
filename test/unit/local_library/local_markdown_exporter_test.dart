import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:belog/features/local_library/domain/local_markdown_exporter.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _piece({
  required String id,
  required String title,
  required String body,
  String summary = '',
  List<String> tags = const [],
  String? folder,
  DateTime? authoredAt,
  int day = 1,
}) {
  final ts = DateTime.utc(2026, 12, day);
  return LocalArticle(
    id: id,
    title: title,
    body: body,
    summary: summary,
    tags: tags,
    folder: folder,
    createdAt: ts,
    updatedAt: ts,
    authoredAt: authoredAt,
  );
}

void main() {
  group('LocalAnthologyCompiler', () {
    test('handles empty article list gracefully', () {
      final compiled = LocalAnthologyCompiler.compile(
        const [],
        options: const AnthologyCompileOptions(
          title: 'No Wave Issue 01',
          subtitle: 'Winter Anthology',
        ),
      );
      expect(compiled.articleCount, 0);
      expect(compiled.totalWordUnits, 0);
      expect(compiled.tocEntries, isEmpty);
      expect(compiled.markdown, contains('# No Wave Issue 01'));
      expect(compiled.markdown, contains('> Winter Anthology'));
    });

    test(
      'compiles anthology with TOC, shifted headings, fenced code preservation, and duplicate slug disambiguation',
      () {
        final articles = [
          _piece(
            id: '2',
            title: 'Notes',
            folder: 'essays',
            tags: const ['literature'],
            summary: 'Second essay summary.',
            authoredAt: DateTime.utc(2026, 2, 1),
            body:
                '## Subheading\n\nSome prose.\n\n```markdown\n# Keep inside fence\n```',
          ),
          _piece(
            id: '1',
            title: 'Notes',
            folder: 'essays',
            tags: const ['art'],
            authoredAt: DateTime.utc(2026, 1, 1),
            body: '# Top Inside Article\n\n第一段中文文学。',
          ),
        ];

        final compiled = LocalAnthologyCompiler.compile(
          articles,
          options: const AnthologyCompileOptions(
            title: 'Selected Works',
            orderMode: SeriesOrderMode.chronological,
          ),
        );

        expect(compiled.articleCount, 2);
        expect(compiled.tocEntries.map((e) => e.articleId), ['1', '2']);
        expect(compiled.tocEntries.map((e) => e.anchorSlug), [
          'notes',
          'notes-2',
        ]);
        expect(compiled.markdown, contains('## Contents'));
        expect(compiled.markdown, contains('1. [Notes](#notes)'));
        expect(compiled.markdown, contains('2. [Notes](#notes-2)'));
        // Article headings shifted down by 1 level outside code fences.
        expect(compiled.markdown, contains('## Top Inside Article'));
        expect(compiled.markdown, contains('### Subheading'));
        // Headings inside code fences remain untouched.
        expect(compiled.markdown, contains('# Keep inside fence'));
        expect(compiled.totalWordUnits, greaterThan(5));
        expect(compiled.totalReadingMinutes, greaterThanOrEqualTo(1));
      },
    );

    test('supports groupByFolder ordering and omitting TOC/metadata/stats', () {
      final articles = [
        _piece(id: '1', title: 'B', folder: 'z-folder', body: 'Text B'),
        _piece(id: '2', title: 'A', folder: 'a-folder', body: 'Text A'),
      ];

      final compiled = LocalAnthologyCompiler.compile(
        articles,
        options: const AnthologyCompileOptions(
          title: 'Minimal Book',
          groupByFolder: true,
          includeTableOfContents: false,
          includeMetadataHeaders: false,
          includeReadingStats: false,
        ),
      );

      expect(compiled.tocEntries.map((e) => e.articleId), ['2', '1']);
      expect(compiled.markdown, isNot(contains('## Contents')));
      expect(compiled.markdown, isNot(contains('Total units:')));
    });
  });
}
