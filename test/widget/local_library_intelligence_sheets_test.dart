import 'package:belog/core/theme/theme.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:belog/features/local_library/presentation/conflict_resolution_sheet.dart';
import 'package:belog/features/local_library/presentation/document_outline_sheet.dart';
import 'package:belog/features/local_library/presentation/document_stats_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap({
  required Widget child,
  ThemeMode themeMode = ThemeMode.light,
  double textScale = 1.0,
  bool disableAnimations = false,
}) {
  return MaterialApp(
    theme: AppTheme.lightThemeMode,
    darkTheme: AppTheme.darkThemeMode,
    themeMode: themeMode,
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: disableAnimations,
      ),
      child: inner!,
    ),
    home: Scaffold(body: child),
  );
}

LocalArticleConflict _sampleConflict() {
  final ts = DateTime.utc(2026, 12, 20);
  final persisted = LocalArticle(
    id: 'art-1',
    title: 'Persisted Essay',
    summary: 'Saved summary text.',
    tags: const ['essay'],
    body: 'Intro\nOriginal paragraph one.\nMiddle\nOriginal closing.',
    createdAt: ts,
    updatedAt: ts,
    revision: 2,
  );
  final incoming = LocalArticle(
    id: 'art-1',
    title: 'Incoming Revised Essay',
    summary: 'Incoming summary text.',
    tags: const ['essay', 'revised'],
    body: 'Intro\nRevised paragraph one.\nMiddle\nOriginal closing.',
    createdAt: ts,
    updatedAt: ts.add(const Duration(hours: 1)),
    revision: 2,
  );
  return LocalConflictResolver.analyze(
    persisted: persisted,
    incoming: incoming,
  );
}

void main() {
  group('LocalConflictResolutionSheet', () {
    testWidgets(
      'renders diffs and commits mergeByHunk with toggled selections',
      (tester) async {
        ConflictResolutionSelection? result;
        final conflict = _sampleConflict();

        await tester.pumpWidget(
          _wrap(
            child: LocalConflictResolutionSheet(
              conflict: conflict,
              onResolved: (selection) => result = selection,
            ),
          ),
        );

        expect(find.text('Resolve revision conflict'), findsOneWidget);
        expect(find.byKey(const ValueKey('conflict-hunk-0')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('field-title-incoming')),
        );
        await tester.tap(find.byKey(const ValueKey('field-title-incoming')));
        await tester.pump();

        await tester.ensureVisible(find.byKey(const ValueKey('hunk-0-both')));
        await tester.tap(find.byKey(const ValueKey('hunk-0-both')));
        await tester.pump();

        await tester.ensureVisible(
          find.byKey(const ValueKey('conflict-action-merge-hunks')),
        );
        await tester.tap(
          find.byKey(const ValueKey('conflict-action-merge-hunks')),
        );
        await tester.pump();

        expect(result, isNotNull);
        expect(result!.choice, ConflictResolutionChoice.mergeByHunk);
        expect(result!.takeIncomingField[ConflictFieldKind.title], isTrue);
        expect(result!.hunkSelections[0], HunkSelection.both);
      },
    );

    testWidgets(
      'renders without overflow at 320dp width and 2.0x text scale in dark theme',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrap(
            themeMode: ThemeMode.dark,
            textScale: 2.0,
            disableAnimations: true,
            child: LocalConflictResolutionSheet(
              conflict: _sampleConflict(),
              onResolved: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  });

  group('LocalDocumentOutlineSheet', () {
    testWidgets(
      'lists headings with line numbers and invokes onSelect on tap',
      (tester) async {
        final outline = LocalDocumentAnalyzer.extractOutline(
          '## Chapter One\n\nBody\n\n### Subsection A\n\nMore text',
        );
        DocumentOutlineNode? selected;

        await tester.pumpWidget(
          _wrap(
            child: LocalDocumentOutlineSheet(
              outline: outline,
              onSelect: (node) => selected = node,
            ),
          ),
        );

        expect(find.text('Chapter One'), findsOneWidget);
        expect(find.text('Subsection A'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('outline-node-subsection-a')),
        );
        await tester.pump();

        expect(selected, isNotNull);
        expect(selected!.title, 'Subsection A');
        expect(selected!.lineNumber, 5);
      },
    );

    testWidgets('shows empty message cleanly at 320dp and 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          themeMode: ThemeMode.dark,
          textScale: 2.0,
          child: LocalDocumentOutlineSheet(
            outline: const DocumentOutline(flat: [], roots: []),
            onSelect: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('No headings found in this article yet.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('LocalDocumentStatsSheet', () {
    testWidgets(
      'displays metrics and readiness issues cleanly in light and dark 320dp 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ts = DateTime.utc(2026, 12, 20);
        final article = LocalArticle(
          id: 'doc-1',
          title: '',
          body: '## Intro\n\n#### Skipped\n\n无浪潮文学测试段落 with Latin words.',
          createdAt: ts,
          updatedAt: ts,
        );
        final analysis = LocalDocumentAnalyzer.analyzeArticle(article);

        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          await tester.pumpWidget(
            _wrap(
              themeMode: mode,
              textScale: 2.0,
              disableAnimations: true,
              child: LocalDocumentStatsSheet(analysis: analysis),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Needs attention'), findsOneWidget);
          expect(find.text('ERROR'), findsWidgets);
          expect(find.text('WARN'), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
