import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _article({
  String id = 'art-1',
  String title = 'Original Title',
  String body = 'Line 1\nLine 2\nLine 3',
  String summary = 'Original summary',
  List<String> tags = const ['essay', 'literature'],
  String? folder = 'essays/2026',
  DateTime? authoredAt,
  int revision = 3,
}) {
  final base = DateTime.utc(2026, 12, 1, 10);
  return LocalArticle(
    id: id,
    title: title,
    body: body,
    summary: summary,
    tags: tags,
    folder: folder,
    createdAt: base,
    updatedAt: base.add(const Duration(hours: 2)),
    authoredAt: authoredAt,
    revision: revision,
  );
}

void main() {
  group('DocumentDiffEngine', () {
    test('returns identical empty diff for two empty strings', () {
      final diff = DocumentDiffEngine.diff('', '');
      expect(diff.isIdentical, isTrue);
      expect(diff.lines, isEmpty);
      expect(diff.hunks, isEmpty);
      expect(diff.addedLines, 0);
      expect(diff.removedLines, 0);
      expect(diff.unchangedLines, 0);
      expect(diff.toUnifiedString(), isEmpty);
    });

    test(
      'returns identical diff with zero hunks for matching multi-line text',
      () {
        const text = 'Alpha\nBeta\nGamma\nDelta';
        final diff = DocumentDiffEngine.diff(text, text);
        expect(diff.isIdentical, isTrue);
        expect(diff.hunks, isEmpty);
        expect(diff.unchangedLines, 4);
        expect(diff.applyHunkSelections(const {}), text);
      },
    );

    test('normalizes CRLF and CR line endings cleanly', () {
      final diff = DocumentDiffEngine.diff('A\r\nB\rC', 'A\nB\nC');
      expect(diff.isIdentical, isTrue);
      expect(diff.unchangedLines, 3);
    });

    test(
      'detects single middle-line replacement with accurate line numbers',
      () {
        final diff = DocumentDiffEngine.diff(
          'Line 1\nOld line 2\nLine 3',
          'Line 1\nNew line 2\nLine 3',
        );
        expect(diff.isIdentical, isFalse);
        expect(diff.addedLines, 1);
        expect(diff.removedLines, 1);
        expect(diff.unchangedLines, 2);
        expect(diff.hunks, hasLength(1));

        final hunk = diff.hunks.first;
        expect(hunk.removedCount, 1);
        expect(hunk.addedCount, 1);
        expect(hunk.persistedLines, ['Line 1', 'Old line 2', 'Line 3']);
        expect(hunk.incomingLines, ['Line 1', 'New line 2', 'Line 3']);
        expect(hunk.unifiedHeader, '@@ -1,3 +1,3 @@');
      },
    );

    test(
      'groups distant changes into separate hunks respecting contextLines',
      () {
        final persisted = List.generate(20, (i) => 'Line ${i + 1}');
        final incoming = [...persisted];
        incoming[1] = 'Changed near top';
        incoming[18] = 'Changed near bottom';

        final diff = DocumentDiffEngine.diff(
          persisted.join('\n'),
          incoming.join('\n'),
          contextLines: 2,
        );

        expect(diff.hunks, hasLength(2));
        expect(diff.hunks[0].index, 0);
        expect(diff.hunks[1].index, 1);
        expect(diff.addedLines, 2);
        expect(diff.removedLines, 2);
      },
    );

    test(
      'applyHunkSelections supports persisted, incoming, and both per hunk',
      () {
        final persisted = [
          'H1',
          'A-old',
          'C1',
          'C2',
          'C3',
          'C4',
          'C5',
          'C6',
          'C7',
          'B-old',
          'Tail',
        ].join('\n');
        final incoming = [
          'H1',
          'A-new',
          'C1',
          'C2',
          'C3',
          'C4',
          'C5',
          'C6',
          'C7',
          'B-new',
          'Tail',
        ].join('\n');

        final diff = DocumentDiffEngine.diff(
          persisted,
          incoming,
          contextLines: 1,
        );
        expect(diff.hunks, hasLength(2));

        final keepPersisted = diff.applyHunkSelections({
          0: HunkSelection.persisted,
          1: HunkSelection.persisted,
        });
        expect(keepPersisted, persisted);

        final keepIncoming = diff.applyHunkSelections({
          0: HunkSelection.incoming,
          1: HunkSelection.incoming,
        });
        expect(keepIncoming, incoming);

        final mixed = diff.applyHunkSelections({
          0: HunkSelection.incoming,
          1: HunkSelection.both,
        });
        expect(mixed, contains('A-new'));
        expect(mixed, isNot(contains('A-old')));
        expect(mixed, contains('B-old\nB-new'));
      },
    );

    test('handles pure insertion into empty persisted text', () {
      final diff = DocumentDiffEngine.diff('', 'First\nSecond');
      expect(diff.addedLines, 2);
      expect(diff.removedLines, 0);
      expect(diff.hunks, hasLength(1));
      expect(
        diff.applyHunkSelections({0: HunkSelection.incoming}),
        'First\nSecond',
      );
    });

    test('handles pure deletion to empty incoming text', () {
      final diff = DocumentDiffEngine.diff('First\nSecond', '');
      expect(diff.addedLines, 0);
      expect(diff.removedLines, 2);
      expect(diff.applyHunkSelections({0: HunkSelection.incoming}), '');
      expect(
        diff.applyHunkSelections({0: HunkSelection.persisted}),
        'First\nSecond',
      );
    });

    test('renders unified diff format with headers and +/- prefixes', () {
      final diff = DocumentDiffEngine.diff('A\nB\nC', 'A\nX\nC');
      final unified = diff.toUnifiedString(
        persistedLabel: 'saved.md',
        incomingLabel: 'autosave.md',
      );
      expect(unified, contains('--- saved.md'));
      expect(unified, contains('+++ autosave.md'));
      expect(unified, contains('@@ -1,3 +1,3 @@'));
      expect(unified, contains('-B'));
      expect(unified, contains('+X'));
    });

    test('handles large documents past DP budget without throwing', () {
      final bigA = List.generate(700, (i) => 'Old $i').join('\n');
      final bigB = List.generate(700, (i) => 'New $i').join('\n');
      final diff = DocumentDiffEngine.diff(bigA, bigB);
      expect(diff.removedLines, 700);
      expect(diff.addedLines, 700);
      expect(diff.applyHunkSelections({0: HunkSelection.incoming}), bigB);
    });
  });

  group('LocalConflictResolver', () {
    test('reports no differences when persisted and incoming match', () {
      final a = _article(authoredAt: DateTime.utc(2026, 11, 1));
      final conflict = LocalConflictResolver.analyze(persisted: a, incoming: a);
      expect(conflict.hasAnyDifference, isFalse);
      expect(conflict.changedFields, isEmpty);
      expect(conflict.totalChangedLines, 0);
    });

    test(
      'detects metadata differences across title, summary, tags, folder, authoredAt',
      () {
        final persisted = _article(
          title: 'Old Title',
          summary: 'Old Summary',
          tags: const ['a'],
          folder: 'drafts',
          authoredAt: DateTime.utc(2026, 1, 1),
        );
        final incoming = _article(
          title: 'New Title',
          summary: 'New Summary',
          tags: const ['a', 'b'],
          folder: 'published',
          authoredAt: DateTime.utc(2026, 2, 1),
        );

        final conflict = LocalConflictResolver.analyze(
          persisted: persisted,
          incoming: incoming,
        );

        expect(conflict.hasAnyDifference, isTrue);
        expect(conflict.changedFields, hasLength(5));
        expect(
          conflict.changedFields.map((f) => f.field),
          containsAll(ConflictFieldKind.values),
        );
      },
    );

    test('keepPersisted leaves persisted article untouched', () {
      final persisted = _article(
        title: 'Saved',
        body: 'Saved body',
        revision: 4,
      );
      final incoming = _article(
        title: 'Draft',
        body: 'Draft body',
        revision: 4,
      );
      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final plan = LocalConflictResolver.resolve(
        conflict: conflict,
        choice: ConflictResolutionChoice.keepPersisted,
        now: DateTime.utc(2026, 12, 23),
      );

      expect(plan.primaryArticle, equals(persisted));
      expect(plan.createsSecondArticle, isFalse);
      expect(plan.secondaryCopy, isNull);
    });

    test('keepIncoming adopts incoming content and increments revision', () {
      final now = DateTime.utc(2026, 12, 23, 12);
      final persisted = _article(
        title: 'Saved',
        body: 'Saved body',
        folder: 'old-folder',
        authoredAt: DateTime.utc(2026, 1, 1),
        revision: 4,
      );
      final incoming = _article(
        title: 'Incoming',
        body: 'Incoming body',
        summary: 'Incoming summary',
        tags: const ['poetry'],
        folder: null,
        authoredAt: null,
        revision: 2,
      );
      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final plan = LocalConflictResolver.resolve(
        conflict: conflict,
        choice: ConflictResolutionChoice.keepIncoming,
        now: now,
      );

      expect(plan.primaryArticle.id, persisted.id);
      expect(plan.primaryArticle.title, 'Incoming');
      expect(plan.primaryArticle.body, 'Incoming body');
      expect(plan.primaryArticle.summary, 'Incoming summary');
      expect(plan.primaryArticle.tags, ['poetry']);
      expect(plan.primaryArticle.folder, isNull);
      expect(plan.primaryArticle.authoredAt, isNull);
      expect(plan.primaryArticle.revision, 5);
      expect(plan.primaryArticle.updatedAt, now);
      expect(plan.createsSecondArticle, isFalse);
    });

    test('keepBothAsCopy preserves persisted row and creates clean copy', () {
      final now = DateTime.utc(2026, 12, 23, 12);
      final persisted = _article(
        title: 'Saved',
        body: 'Saved body',
        revision: 7,
      );
      final incoming = _article(title: 'Incoming', body: 'Incoming body');
      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final plan = LocalConflictResolver.resolve(
        conflict: conflict,
        choice: ConflictResolutionChoice.keepBothAsCopy,
        now: now,
        copyId: 'art-1-copy',
        copyTitleSuffix: ' (Copy)',
      );

      expect(plan.primaryArticle, equals(persisted));
      expect(plan.createsSecondArticle, isTrue);
      final copy = plan.secondaryCopy!;
      expect(copy.id, 'art-1-copy');
      expect(copy.title, 'Incoming (Copy)');
      expect(copy.body, 'Incoming body');
      expect(copy.revision, 0);
      expect(copy.createdAt, now);
      expect(copy.updatedAt, now);
    });

    test(
      'mergeByHunk combines chosen metadata fields and per-hunk body selections',
      () {
        final now = DateTime.utc(2026, 12, 23, 15);
        final persisted = _article(
          title: 'Persisted Title',
          summary: 'Persisted Summary',
          tags: const ['old'],
          folder: 'archive',
          body: 'Intro\nP1-old\nMid1\nMid2\nMid3\nMid4\nMid5\nP2-old\nEnd',
          revision: 2,
        );
        final incoming = _article(
          title: 'Incoming Title',
          summary: 'Incoming Summary',
          tags: const ['new'],
          folder: 'current',
          body: 'Intro\nP1-new\nMid1\nMid2\nMid3\nMid4\nMid5\nP2-new\nEnd',
          revision: 2,
        );
        final conflict = LocalConflictResolver.analyze(
          persisted: persisted,
          incoming: incoming,
          contextLines: 1,
        );

        final plan = LocalConflictResolver.resolve(
          conflict: conflict,
          choice: ConflictResolutionChoice.mergeByHunk,
          now: now,
          takeIncomingField: const {
            ConflictFieldKind.title: true,
            ConflictFieldKind.tags: true,
          },
          hunkSelections: const {
            0: HunkSelection.incoming,
            1: HunkSelection.persisted,
          },
        );

        expect(plan.primaryArticle.title, 'Incoming Title');
        expect(plan.primaryArticle.summary, 'Persisted Summary');
        expect(plan.primaryArticle.tags, ['new']);
        expect(plan.primaryArticle.folder, 'archive');
        expect(plan.primaryArticle.body, contains('P1-new'));
        expect(plan.primaryArticle.body, contains('P2-old'));
        expect(plan.primaryArticle.body, isNot(contains('P2-new')));
        expect(plan.primaryArticle.revision, 3);
      },
    );
  });
}
