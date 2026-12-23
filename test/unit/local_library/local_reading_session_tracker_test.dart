import 'package:belog/features/local_library/domain/local_reading_session_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

ReadingSessionRecord _session({
  required String id,
  required String articleId,
  required DateTime startedAt,
  required int activeSeconds,
  double startFraction = 0.0,
  double endFraction = 0.5,
  int wordsRead = 200,
}) => ReadingSessionRecord(
  id: id,
  articleId: articleId,
  startedAt: startedAt,
  endedAt: startedAt.add(Duration(seconds: activeSeconds)),
  activeSeconds: activeSeconds,
  startFraction: startFraction,
  endFraction: endFraction,
  wordsRead: wordsRead,
);

void main() {
  group('LocalReadingSessionTracker', () {
    test(
      'aggregates multi-session progress and detects completion threshold',
      () {
        final sessions = [
          _session(
            id: 's1',
            articleId: 'local:a1',
            startedAt: DateTime.utc(2026, 12, 10, 8),
            activeSeconds: 120,
            startFraction: 0.0,
            endFraction: 0.45,
            wordsRead: 350,
          ),
          _session(
            id: 's2',
            articleId: 'local:a1',
            startedAt: DateTime.utc(2026, 12, 11, 9),
            activeSeconds: 180,
            startFraction: 0.45,
            endFraction: 0.95,
            wordsRead: 420,
          ),
          _session(
            id: 's3',
            articleId: 'local:a2',
            startedAt: DateTime.utc(2026, 12, 11, 10),
            activeSeconds: 90,
            startFraction: 0.0,
            endFraction: 0.30,
            wordsRead: 150,
          ),
        ];

        final summary = LocalReadingSessionTracker.summarizeByArticle(
          sessions: sessions,
        );

        expect(summary.keys, containsAll(['local:a1', 'local:a2']));

        final a1 = summary['local:a1']!;
        expect(a1.furthestFraction, closeTo(0.95, 0.0001));
        expect(a1.totalActiveSeconds, 300);
        expect(a1.sessionCount, 2);
        expect(a1.isCompleted, isTrue);
        expect(a1.completedAt, DateTime.utc(2026, 12, 11, 9, 3));

        final a2 = summary['local:a2']!;
        expect(a2.isCompleted, isFalse);
        expect(a2.completedAt, isNull);
      },
    );

    test(
      'computes current and longest streaks with minimum daily threshold',
      () {
        final sessions = [
          // 3-day historical streak (Dec 1, 2, 3)
          _session(
            id: 's1',
            articleId: 'local:a1',
            startedAt: DateTime.utc(2026, 12, 1, 10),
            activeSeconds: 120,
            wordsRead: 300,
          ),
          _session(
            id: 's2',
            articleId: 'local:a1',
            startedAt: DateTime.utc(2026, 12, 2, 10),
            activeSeconds: 120,
            wordsRead: 300,
          ),
          _session(
            id: 's3',
            articleId: 'local:a1',
            startedAt: DateTime.utc(2026, 12, 3, 10),
            activeSeconds: 120,
            wordsRead: 300,
          ),
          // Below threshold on Dec 19 (ignored for streak)
          _session(
            id: 's4',
            articleId: 'local:a2',
            startedAt: DateTime.utc(2026, 12, 19, 10),
            activeSeconds: 30,
            wordsRead: 50,
          ),
          // 2-day active streak ending yesterday (Dec 21, Dec 22)
          _session(
            id: 's5',
            articleId: 'local:a2',
            startedAt: DateTime.utc(2026, 12, 21, 10),
            activeSeconds: 40,
            wordsRead: 100,
          ),
          _session(
            id: 's6',
            articleId: 'local:a2',
            startedAt: DateTime.utc(2026, 12, 21, 18),
            activeSeconds: 40,
            wordsRead: 100,
          ),
          _session(
            id: 's7',
            articleId: 'local:a2',
            startedAt: DateTime.utc(2026, 12, 22, 20),
            activeSeconds: 180,
            endFraction: 0.98,
            wordsRead: 450,
          ),
        ];

        final streak = LocalReadingSessionTracker.computeStreak(
          sessions: sessions,
          referenceDate: DateTime.utc(2026, 12, 23, 12),
          minDailyActiveSeconds: 60,
        );

        expect(streak.currentStreakDays, 2);
        expect(streak.longestStreakDays, 3);
        expect(streak.activeDaysCount, 5);
        expect(streak.totalActiveSeconds, 650);
        expect(streak.totalWordsRead, 1600);
        expect(streak.completedArticlesCount, 1);
        expect(
          streak.averageWordsPerMinute,
          closeTo(1600 / (650 / 60.0), 0.01),
        );
      },
    );

    test('detects overlapping annotations and extracts context excerpts', () {
      const body =
          'In the quiet harbor of winter, the ferry crossed the mist without a single horn.';
      final a1 = ReadingAnnotation(
        id: 'ann-1',
        articleId: 'local:a1',
        kind: ReadingAnnotationKind.highlight,
        quotedText: 'quiet harbor',
        startOffset: 7,
        endOffset: 19,
        createdAt: DateTime.utc(2026, 12, 20),
        updatedAt: DateTime.utc(2026, 12, 20),
      );
      final a2 = ReadingAnnotation(
        id: 'ann-2',
        articleId: 'local:a1',
        kind: ReadingAnnotationKind.marginNote,
        quotedText: 'harbor of winter',
        note: 'Opening motif',
        startOffset: 13,
        endOffset: 29,
        createdAt: DateTime.utc(2026, 12, 20),
        updatedAt: DateTime.utc(2026, 12, 20),
      );
      final a3 = a2.copyWith(startOffset: 40, endOffset: 50);

      expect(a1.overlaps(a2), isTrue);
      expect(a1.overlaps(a3), isFalse);
      expect(a2.hasNote, isTrue);

      final excerpt = LocalReadingSessionTracker.extractContextExcerpt(
        body,
        startOffset: 35,
        endOffset: 44,
        contextRadius: 10,
      );
      expect(excerpt, startsWith('...'));
      expect(excerpt, endsWith('...'));
      expect(excerpt, contains('ferry'));
    });

    test(
      'round-trips JSON snapshots and recovers gracefully from corrupt input',
      () {
        final snapshot = ReadingTrackerSnapshot(
          version: ReadingTrackerSnapshot.currentVersion,
          sessions: [
            _session(
              id: 's1',
              articleId: 'local:a1',
              startedAt: DateTime.utc(2026, 12, 20, 8),
              activeSeconds: 240,
              startFraction: 0.1,
              endFraction: 0.8,
              wordsRead: 600,
            ),
          ],
          annotations: [
            ReadingAnnotation(
              id: 'ann-1',
              articleId: 'local:a1',
              kind: ReadingAnnotationKind.bookmark,
              quotedText: 'Section II',
              note: 'Re-read',
              startOffset: 100,
              endOffset: 110,
              createdAt: DateTime.utc(2026, 12, 20, 8, 2),
              updatedAt: DateTime.utc(2026, 12, 20, 8, 2),
            ),
          ],
          anchorsByArticle: {
            'local:a1': ReadingAnchor(
              scrollFraction: 0.8,
              recordedAt: DateTime.utc(2026, 12, 20, 8, 4),
              headingId: 'section-ii',
              paragraphIndex: 14,
            ),
          },
        );

        final encoded = LocalReadingSessionTracker.encodeSnapshot(snapshot);
        final decoded = LocalReadingSessionTracker.decodeSnapshot(encoded);

        expect(decoded.version, ReadingTrackerSnapshot.currentVersion);
        expect(decoded.sessions, hasLength(1));
        expect(decoded.sessions.first.wordsRead, 600);
        expect(decoded.annotations, hasLength(1));
        expect(decoded.annotations.first.kind, ReadingAnnotationKind.bookmark);
        expect(decoded.anchorsByArticle['local:a1']?.headingId, 'section-ii');

        final corrupt = LocalReadingSessionTracker.decodeSnapshot(
          '{not valid json',
        );
        expect(corrupt.sessions, isEmpty);
        expect(corrupt.annotations, isEmpty);
        expect(corrupt.anchorsByArticle, isEmpty);
      },
    );
  });
}
