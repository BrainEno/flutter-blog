import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_library_query_engine.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _art({
  required String id,
  required String title,
  String body = '',
  String summary = '',
  List<String> tags = const [],
  String? folder,
  int day = 1,
  DateTime? authoredAt,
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
  group('LocalLibraryQueryEngine.parseQuery', () {
    test('parses empty and whitespace-only queries as empty', () {
      final q = LocalLibraryQueryEngine.parseQuery('   \t ');
      expect(q.isEmpty, isTrue);
      expect(q.hasTextCriteria, isFalse);
    });

    test('parses terms, quoted phrases, tags, folder, and exclusions', () {
      final q = LocalLibraryQueryEngine.parseQuery(
        'beckett "no wave" #essay tag:Fiction folder:essays/2026/ -draft -"old notes"',
      );
      expect(q.terms, ['beckett']);
      expect(q.phrases, ['no wave']);
      expect(q.requiredTags, ['essay', 'fiction']);
      expect(q.folderPrefix, 'essays/2026');
      expect(q.excludedTerms, ['draft', 'old notes']);
      expect(q.hasTextCriteria, isTrue);
    });
  });

  group('LocalLibraryQueryEngine.search', () {
    final corpus = [
      _art(
        id: 'a1',
        title: 'No Wave Exhibition Notes',
        summary: 'Serious literature and Swiss grid typography.',
        body: 'Francis Bacon palette and New York No Wave soundscapes.',
        tags: const ['essay', 'design'],
        folder: 'essays/2026',
        day: 10,
      ),
      _art(
        id: 'a2',
        title: 'Draft Fragment on Silence',
        summary: 'Early draft notes.',
        body: 'Mentioning No Wave once in passing inside a rough draft.',
        tags: const ['draft', 'fiction'],
        folder: 'fiction/wip',
        day: 12,
      ),
      _art(
        id: 'a3',
        title: '无浪潮排版手记',
        summary: '中文严肃文学排版实验。',
        body: '探讨纸色、墨色与朱砂橙在移动阅读器里的视觉节奏。',
        tags: const ['design', 'typography'],
        folder: 'essays/2026/zh',
        day: 15,
      ),
    ];

    test(
      'returns all articles ordered by updatedAt descending on empty query',
      () {
        final hits = LocalLibraryQueryEngine.search(corpus, '');
        expect(hits.map((h) => h.article.id), ['a3', 'a2', 'a1']);
        expect(hits.every((h) => h.snippet == null), isTrue);
      },
    );

    test('ranks title matches above body-only matches', () {
      final hits = LocalLibraryQueryEngine.search(corpus, '"no wave"');
      expect(hits.map((h) => h.article.id), ['a1', 'a2']);
      expect(hits.first.score, greaterThan(hits.last.score));
      expect(hits.first.matchedFields, containsAll(['title', 'body']));
    });

    test('filters out articles containing excluded terms', () {
      final hits = LocalLibraryQueryEngine.search(corpus, '"no wave" -draft');
      expect(hits.map((h) => h.article.id), ['a1']);
    });

    test('matches nested subfolders with folder: prefix filter', () {
      final hits = LocalLibraryQueryEngine.search(corpus, 'folder:essays/2026');
      expect(hits.map((h) => h.article.id), ['a3', 'a1']);
    });

    test('requires all specified tags', () {
      final hits = LocalLibraryQueryEngine.search(
        corpus,
        '#design #typography',
      );
      expect(hits.map((h) => h.article.id), ['a3']);
    });

    test(
      'builds contextual snippet with exact highlight spans for CJK and Latin',
      () {
        final hits = LocalLibraryQueryEngine.search(corpus, '朱砂橙');
        expect(hits, hasLength(1));
        final snippet = hits.first.snippet!;
        expect(snippet.highlights, isNotEmpty);
        final span = snippet.highlights.first;
        expect(snippet.text.substring(span.start, span.end), '朱砂橙');
      },
    );
  });

  group('LocalLibraryQueryEngine.summarizeFacets', () {
    test('aggregates tags, folders, and authored years deterministically', () {
      final articles = [
        _art(
          id: '1',
          title: 'One',
          tags: const ['essay', 'art'],
          folder: 'essays',
          authoredAt: DateTime.utc(2025, 5, 1),
        ),
        _art(
          id: '2',
          title: 'Two',
          tags: const ['essay'],
          folder: 'essays',
          authoredAt: DateTime.utc(2026, 3, 1),
        ),
        _art(id: '3', title: 'Three', tags: const ['poetry'], folder: null),
      ];

      final facets = LocalLibraryQueryEngine.summarizeFacets(articles);
      expect(facets.totalArticles, 3);
      expect(facets.withAuthoredDateCount, 2);
      expect(facets.withoutFolderCount, 1);
      expect(facets.tags.first, const FacetCount(label: 'essay', count: 2));
      expect(facets.folders, [const FacetCount(label: 'essays', count: 2)]);
      expect(facets.authoredYears, [
        const FacetCount(label: '2026', count: 1),
        const FacetCount(label: '2025', count: 1),
      ]);
    });
  });
}
