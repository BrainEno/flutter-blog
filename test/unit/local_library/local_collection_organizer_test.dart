import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _art({
  required String id,
  required String title,
  String body = '',
  List<String> tags = const [],
  String? folder,
  int day = 1,
  DateTime? authoredAt,
  int revision = 1,
}) {
  final ts = DateTime.utc(2026, 12, day);
  return LocalArticle(
    id: id,
    title: title,
    body: body,
    tags: tags,
    folder: folder,
    createdAt: ts,
    updatedAt: ts.add(const Duration(hours: 1)),
    authoredAt: authoredAt,
    revision: revision,
  );
}

void main() {
  group('LocalCollectionOrganizer.detectDuplicates', () {
    test('returns empty report for 0 or 1 articles', () {
      expect(
        LocalCollectionOrganizer.detectDuplicates(const []).hasDuplicates,
        isFalse,
      );
      expect(
        LocalCollectionOrganizer.detectDuplicates([
          _art(id: '1', title: 'Solo', body: 'Unique body.'),
        ]).hasDuplicates,
        isFalse,
      );
    });

    test(
      'detects exact duplicates ignoring punctuation and whitespace differences',
      () {
        final report = LocalCollectionOrganizer.detectDuplicates([
          _art(
            id: 'a',
            title: 'The Quiet Room',
            body: 'Silence fills the corridor at dusk.',
          ),
          _art(
            id: 'b',
            title: 'the quiet room!',
            body: 'Silence   fills the corridor at dusk...',
          ),
          _art(
            id: 'c',
            title: 'Unrelated Essay',
            body: 'Completely distinct content about urban architecture.',
          ),
        ]);

        expect(report.hasDuplicates, isTrue);
        expect(report.matches, hasLength(1));
        expect(report.matches.first.isExactContentMatch, isTrue);
        expect(report.matches.first.similarity, 1.0);
        expect(report.clusters, hasLength(1));
        expect(report.clusters.first.articleIds, ['a', 'b']);
        expect(report.clusters.first.hasExactMatch, isTrue);
      },
    );

    test(
      'detects near-duplicates above similarity threshold and forms transitive clusters',
      () {
        const baseBody =
            'No Wave serious literature platform prioritizes typography, '
            'measured pacing, and offline authoring reliability for long essays.';
        final report = LocalCollectionOrganizer.detectDuplicates([
          _art(id: '1', title: 'Manifesto', body: baseBody),
          _art(id: '2', title: 'Manifesto', body: '$baseBody Revised.'),
          _art(id: '3', title: 'Manifesto', body: '$baseBody Revised twice.'),
        ], similarityThreshold: 0.70);

        expect(report.hasDuplicates, isTrue);
        expect(report.clusters, hasLength(1));
        expect(report.clusters.first.articleIds, ['1', '2', '3']);
      },
    );
  });

  group('LocalCollectionOrganizer.planTagNormalization', () {
    test(
      'applies rename rules, trims whitespace, deduplicates case-insensitively, and increments revision',
      () {
        final now = DateTime.utc(2026, 12, 23);
        final articles = [
          _art(
            id: '1',
            title: 'One',
            tags: const ['  Essay ', 'ESSAY', 'Lit', ''],
            revision: 2,
          ),
          _art(id: '2', title: 'Two', tags: const ['poetry'], revision: 5),
        ];

        final plan = LocalCollectionOrganizer.planTagNormalization(
          articles,
          rules: const [TagRenameRule(from: 'Lit', to: 'literature')],
          lowercaseAll: true,
          updatedAt: now,
        );

        expect(plan.hasChanges, isTrue);
        expect(plan.affectedArticleCount, 1);
        expect(plan.changes.first.articleId, '1');
        expect(plan.changes.first.afterTags, ['essay', 'literature']);
        expect(plan.updatedArticles[0].revision, 3);
        expect(plan.updatedArticles[0].updatedAt, now);
        // Unchanged article keeps its original revision.
        expect(plan.updatedArticles[1].revision, 5);
      },
    );

    test('supports deleting a tag by mapping to empty string', () {
      final plan = LocalCollectionOrganizer.planTagNormalization(
        [
          _art(id: '1', title: 'One', tags: const ['keep', 'obsolete']),
        ],
        rules: const [TagRenameRule(from: 'obsolete', to: '')],
      );
      expect(plan.updatedArticles.first.tags, ['keep']);
    });
  });

  group('LocalCollectionOrganizer.groupByFolder', () {
    test(
      'groups root and nested folders and sorts by chronological, recentlyUpdated, and alphabetical',
      () {
        final articles = [
          _art(
            id: '1',
            title: 'Zeta',
            folder: 'essays',
            day: 10,
            authoredAt: DateTime.utc(2025, 1, 1),
          ),
          _art(
            id: '2',
            title: 'Alpha',
            folder: 'essays',
            day: 20,
            authoredAt: DateTime.utc(2026, 1, 1),
          ),
          _art(id: '3', title: 'Root Note', folder: null, day: 5),
        ];

        final chrono = LocalCollectionOrganizer.groupByFolder(
          articles,
          orderMode: SeriesOrderMode.chronological,
        );
        expect(chrono.map((g) => g.key), ['', 'essays']);
        expect(chrono[1].articles.map((a) => a.id), ['1', '2']);

        final recent = LocalCollectionOrganizer.groupByFolder(
          articles,
          orderMode: SeriesOrderMode.recentlyUpdated,
        );
        expect(recent[1].articles.map((a) => a.id), ['2', '1']);

        final alpha = LocalCollectionOrganizer.groupByFolder(
          articles,
          orderMode: SeriesOrderMode.alphabetical,
        );
        expect(alpha[1].articles.map((a) => a.title), ['Alpha', 'Zeta']);
      },
    );
  });
}
