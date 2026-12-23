import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_editorial_checklist.dart';
import 'package:belog/features/local_library/presentation/editorial_readiness_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _draft({
  required String title,
  required String body,
  List<String> tags = const <String>['essay'],
}) {
  final ts = DateTime.utc(2026, 12, 22);
  return LocalArticle(
    id: 'local:00000000000000000000000000000010',
    title: title,
    body: body,
    tags: tags,
    createdAt: ts,
    updatedAt: ts,
  );
}

void main() {
  group('LocalEditorialChecklist', () {
    test('scores 100 and marks ready when manuscript passes all checks', () {
      final article = _draft(
        title: 'Winter Harbor',
        body:
            '# Introduction\n\nClean prose with Flutter 3 support.\n\n## Section\n\n[NoWave](https://nowave.app)\n',
      );

      final report = LocalEditorialChecklist.evaluate(article);

      expect(report.score, 100);
      expect(report.isReadyToPublish, isTrue);
      expect(report.blockingCount, 0);
      expect(report.advisoryCount, 0);
      expect(report.hasAutoFixableTypography, isFalse);
    });

    test(
      'blocks publication on empty title, unsafe link scheme, and unclosed fence',
      () {
        final article = _draft(
          title: '   ',
          body: '[Bad](javascript:alert(1))\n\n```dart\nfinal x = 1;\n',
          tags: const [],
        );

        final report = LocalEditorialChecklist.evaluate(article);

        expect(report.isReadyToPublish, isFalse);
        expect(report.blockingCount, greaterThanOrEqualTo(3));
        expect(report.score, lessThan(60));
        expect(
          report.itemsForCategory(EditorialCheckCategory.safety).single.status,
          EditorialCheckStatus.blocking,
        );
      },
    );

    test(
      'detects auto-fixable typography issues and produces clean fixed text',
      () {
        final article = _draft(
          title: 'Bilingual Essay',
          body: '##引言\n\n使用Flutter开发应用   \n',
        );

        final report = LocalEditorialChecklist.evaluate(article);

        expect(report.isReadyToPublish, isTrue);
        expect(report.hasAutoFixableTypography, isTrue);
        expect(report.lintReport.fixedMarkdown, contains('## 引言'));
        expect(report.lintReport.fixedMarkdown, contains('使用 Flutter 开发应用'));
      },
    );

    test('blocks on broken reference links and unresolved footnotes', () {
      final article = _draft(
        title: 'Footnoted Essay',
        body: 'Claim[^1] with [broken][missing].\n',
      );

      final report = LocalEditorialChecklist.evaluate(article);

      expect(report.isReadyToPublish, isFalse);
      expect(
        report.itemsForCategory(EditorialCheckCategory.links).single.status,
        EditorialCheckStatus.blocking,
      );
    });
  });

  group('EditorialReadinessSheet widget', () {
    testWidgets(
      'renders at 320dp 2.0x text scale, filters categories, and triggers auto-fix',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final article = _draft(
          title: 'Bilingual Essay',
          body: '##引言\n\n使用Flutter开发应用\n',
        );
        final report = LocalEditorialChecklist.evaluate(article);
        String? appliedFix;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF1F2937),
                brightness: Brightness.dark,
              ),
            ),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(2.0),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: EditorialReadinessSheet(
                  report: report,
                  onApplyAutoFixes: (fixed) => appliedFix = fixed,
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Ready to publish'), findsOneWidget);

        // Filter to Typography category.
        await tester.ensureVisible(find.text('Typography'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Typography'));
        await tester.pumpAndSettle();
        expect(find.text('Markdown typography'), findsOneWidget);
        expect(find.text('Article title'), findsNothing);

        // Trigger one-tap typography auto-fix.
        await tester.ensureVisible(find.text('Apply typography fixes'));
        await tester.tap(find.text('Apply typography fixes'));
        await tester.pumpAndSettle();

        expect(appliedFix, isNotNull);
        expect(appliedFix, contains('## 引言'));
      },
    );

    testWidgets('shows blocking status and hides auto-fix button when clean', (
      tester,
    ) async {
      final article = _draft(title: '', body: 'Clean body text.');
      final report = LocalEditorialChecklist.evaluate(article);
      var closed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditorialReadinessSheet(
              report: report,
              onApplyAutoFixes: (_) {},
              onClose: () => closed = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Action required'), findsOneWidget);
      expect(find.text('Apply typography fixes'), findsNothing);

      await tester.ensureVisible(find.text('Close'));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
    });

    test('advises on heading level jump and empty link destinations', () {
      final article = _draft(
        title: 'Structure Edge Case',
        body: '# Top\n\n### Skipped Level\n\n[Empty]()\n',
        tags: const [],
      );
      final report = LocalEditorialChecklist.evaluate(article);

      expect(report.isReadyToPublish, isTrue);
      expect(report.advisoryCount, greaterThanOrEqualTo(3));
      expect(report.score, lessThan(100));
    });

    test('blocks when body is completely empty or tags exceed maximum', () {
      final manyTags = List<String>.generate(25, (i) => 'tag-$i');
      final article = _draft(
        title: 'Too Many Tags',
        body: '   ',
        tags: manyTags,
      );
      final report = LocalEditorialChecklist.evaluate(article);

      expect(report.isReadyToPublish, isFalse);
      expect(report.blockingCount, greaterThanOrEqualTo(2));
    });
  });
}
