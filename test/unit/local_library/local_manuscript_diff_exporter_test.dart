import 'dart:convert';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:belog/features/local_library/domain/local_manuscript_diff_exporter.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _article({
  required String title,
  required String body,
  List<String> tags = const <String>[],
  String? folder,
  int revision = 1,
}) {
  final ts = DateTime.utc(2026, 12, 20);
  return LocalArticle(
    id: 'local:00000000000000000000000000000001',
    title: title,
    body: body,
    tags: tags,
    folder: folder,
    createdAt: ts,
    updatedAt: ts,
    revision: revision,
  );
}

void main() {
  group('LocalManuscriptDiffExporter', () {
    test('computes churn metrics and unified diff accurately', () {
      final persisted = _article(
        title: 'Harbor Notes',
        body: 'Line 1\nLine 2 old\nLine 3\nLine 4',
        tags: const ['essay'],
        revision: 1,
      );
      final incoming = _article(
        title: 'Harbor Notes Revised',
        body: 'Line 1\nLine 2 new\nLine 3\nLine 4\nLine 5',
        tags: const ['essay', 'harbor'],
        revision: 2,
      );

      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final metrics = LocalManuscriptDiffExporter.computeMetrics(conflict);
      expect(metrics.addedLines, 2);
      expect(metrics.removedLines, 1);
      expect(metrics.unchangedLines, 3);
      expect(metrics.metadataChangeCount, 2);
      expect(metrics.isEmptyChange, isFalse);
      expect(metrics.churnRatio, closeTo(0.5, 0.001));

      final unified = LocalManuscriptDiffExporter.toUnifiedDiff(conflict);
      expect(unified, contains('--- saved'));
      expect(unified, contains('+++ incoming'));
      expect(unified, contains('-Line 2 old'));
      expect(unified, contains('+Line 2 new'));
      expect(unified, contains('+Line 5'));
      expect(unified, contains('# Metadata differences'));
    });

    test('renders Markdown redline with metadata changes and body hunks', () {
      final persisted = _article(
        title: 'Draft One',
        body: 'Opening paragraph.\nSecond sentence.',
        folder: 'inbox',
      );
      final incoming = _article(
        title: 'Draft One Final',
        body: 'Opening paragraph.\nRevised second sentence.',
        folder: 'essays',
      );

      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final redline = LocalManuscriptDiffExporter.toMarkdownRedline(conflict);
      expect(redline, contains('# Revision Redline: Draft One Final'));
      expect(redline, contains('## Metadata changes'));
      expect(redline, contains('~~Second sentence.~~'));
      expect(redline, contains('**Revised second sentence.**'));
    });

    test('exports valid deterministic JSON audit payload', () {
      final persisted = _article(title: 'A', body: 'Hello\nWorld', revision: 3);
      final incoming = _article(title: 'A', body: 'Hello\nNoWave', revision: 4);

      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final rawJson = LocalManuscriptDiffExporter.toJsonAudit(conflict);
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;

      expect(decoded['articleId'], persisted.id);
      expect(decoded['persistedRevision'], 3);
      expect(decoded['incomingRevision'], 4);
      final metrics = decoded['metrics'] as Map<String, dynamic>;
      expect(metrics['addedLines'], 1);
      expect(metrics['removedLines'], 1);
      expect(decoded['hunks'], isA<List<dynamic>>());
    });

    test('verifyAndApply applies clean diff and rejects mismatched base', () {
      const base = 'Alpha\nBeta\nGamma';
      const target = 'Alpha\nBeta updated\nGamma\nDelta';
      final diff = DocumentDiffEngine.diff(base, target);

      final clean = LocalManuscriptDiffExporter.verifyAndApply(
        baseText: base,
        diff: diff,
      );
      expect(clean.canApplyCleanly, isTrue);
      expect(clean.mismatchReasons, isEmpty);
      expect(clean.patchedText, target);

      final dirty = LocalManuscriptDiffExporter.verifyAndApply(
        baseText: 'Alpha\nDifferent line\nGamma',
        diff: diff,
      );
      expect(dirty.canApplyCleanly, isFalse);
      expect(dirty.mismatchReasons, isNotEmpty);
      expect(dirty.patchedText, isNull);
    });

    test(
      'computes bounded line similarity for identical and divergent texts',
      () {
        expect(
          LocalManuscriptDiffExporter.computeLineSimilarity('same', 'same'),
          1.0,
        );
        final partial = LocalManuscriptDiffExporter.computeLineSimilarity(
          'A\nB\nC\nD',
          'A\nB\nX\nD',
        );
        expect(partial, greaterThan(0.5));
        expect(partial, lessThan(1.0));
      },
    );
  });
}
