import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_backup_diff_planner.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:belog/features/local_library/domain/local_markdown_exporter.dart';
import 'package:belog/features/local_library/presentation/anthology_export_sheet.dart';
import 'package:belog/features/local_library/presentation/backup_import_preview_sheet.dart';
import 'package:belog/features/local_library/presentation/conflict_resolution_sheet.dart';
import 'package:belog/features/local_library/presentation/document_outline_sheet.dart';
import 'package:belog/features/local_library/presentation/document_stats_sheet.dart';
import 'package:belog/features/local_library/presentation/duplicate_review_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _sampleArticle({
  required String id,
  required String title,
  required String body,
  String? folder,
  List<String> tags = const <String>[],
  int revision = 1,
}) {
  final ts = DateTime.utc(2026, 12, 20);
  return LocalArticle(
    id: id,
    title: title,
    body: body,
    folder: folder,
    tags: tags,
    createdAt: ts,
    updatedAt: ts,
    authoredAt: ts,
    revision: revision,
  );
}

Widget _a11yHarness({
  required Widget child,
  required Brightness brightness,
  required double textScale,
  bool disableAnimations = false,
}) => MaterialApp(
  theme: ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF1F2937),
      brightness: brightness,
    ),
  ),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(320, 640),
      textScaler: TextScaler.linear(textScale),
      disableAnimations: disableAnimations,
    ),
    child: Scaffold(body: child),
  ),
);

void main() {
  final persisted = _sampleArticle(
    id: 'local:00000000000000000000000000000001',
    title: 'Winter Harbor Notes',
    body:
        '# Part One\n\nThe ferry leaves before dawn.\n\n## Details\n\nQuiet water.',
    folder: 'essays',
    tags: const ['essay', 'winter'],
  );
  final incoming = _sampleArticle(
    id: 'local:00000000000000000000000000000001',
    title: 'Winter Harbor Notes (Revised)',
    body:
        '# Part One\n\nThe ferry leaves at first light.\n\n## Details\n\nQuiet water.',
    folder: 'essays',
    tags: const ['essay', 'winter', 'revised'],
    revision: 2,
  );
  final secondArticle = _sampleArticle(
    id: 'local:00000000000000000000000000000002',
    title: 'Winter Harbor Notes',
    body:
        '# Part One\n\nThe ferry leaves before dawn.\n\n## Details\n\nQuiet water.',
    folder: 'notes',
    tags: const ['notes'],
  );

  final conflict = LocalConflictResolver.analyze(
    persisted: persisted,
    incoming: incoming,
  );
  final analysis = LocalDocumentAnalyzer.analyzeArticle(persisted);
  final backup = LocalArticleBackup(
    version: LocalArticleCodec.backupVersion,
    checksumState: LocalArticleBackupChecksum.verified,
    articles: [incoming, secondArticle],
  );
  final dupReport = LocalCollectionOrganizer.detectDuplicates([
    persisted,
    secondArticle,
  ]);

  group('Accessibility & responsive stress matrix (#365)', () {
    final configs =
        <
          ({
            String name,
            Brightness brightness,
            double scale,
            bool reducedMotion,
          })
        >[
          (
            name: 'light 1.0x',
            brightness: Brightness.light,
            scale: 1.0,
            reducedMotion: false,
          ),
          (
            name: 'dark 1.5x',
            brightness: Brightness.dark,
            scale: 1.5,
            reducedMotion: false,
          ),
          (
            name: 'light 2.0x reduced-motion',
            brightness: Brightness.light,
            scale: 2.0,
            reducedMotion: true,
          ),
          (
            name: 'dark 2.5x reduced-motion',
            brightness: Brightness.dark,
            scale: 2.5,
            reducedMotion: true,
          ),
        ];

    for (final cfg in configs) {
      testWidgets('all 6 sheets render cleanly at 320dp (${cfg.name})', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final sheets = <Widget>[
          LocalConflictResolutionSheet(conflict: conflict, onResolved: (_) {}),
          LocalDocumentOutlineSheet(
            outline: analysis.outline,
            onSelect: (_) {},
          ),
          LocalDocumentStatsSheet(analysis: analysis),
          BackupImportPreviewSheet(
            backup: backup,
            existingArticles: [persisted],
            onConfirm: (_) {},
            onCancel: () {},
          ),
          DuplicateReviewSheet(
            report: dupReport,
            articlesById: {
              persisted.id: persisted,
              secondArticle.id: secondArticle,
            },
            onInspectPair: (_, _) {},
            onClose: () {},
          ),
          AnthologyExportSheet(
            articles: [persisted, secondArticle],
            anthologyTitle: 'Winter Collection',
            onExport: (_) {},
            onCancel: () {},
          ),
        ];

        for (final sheet in sheets) {
          await tester.pumpWidget(
            _a11yHarness(
              child: sheet,
              brightness: cfg.brightness,
              textScale: cfg.scale,
              disableAnimations: cfg.reducedMotion,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
    }
  });

  group('Interactive sheet workflows', () {
    testWidgets(
      'BackupImportPreviewSheet switches policy and returns matching plan',
      (tester) async {
        BackupImportPlan? confirmed;

        await tester.pumpWidget(
          _a11yHarness(
            brightness: Brightness.light,
            textScale: 1.0,
            child: BackupImportPreviewSheet(
              backup: backup,
              existingArticles: [persisted],
              onConfirm: (plan) => confirmed = plan,
            ),
          ),
        );

        // Default policy is skipExisting -> incoming collides with persisted (skip).
        expect(find.text('Checksum verified'), findsOneWidget);
        expect(find.text('Skip: 1'), findsOneWidget);

        // Switch to keepBothAsCopy -> Copy count becomes 1.
        await tester.tap(find.text('Keep both as copy'));
        await tester.pumpAndSettle();
        expect(find.text('Copy: 1'), findsOneWidget);

        await tester.ensureVisible(find.text('Apply import plan'));
        await tester.tap(find.text('Apply import plan'));
        await tester.pumpAndSettle();

        expect(confirmed, isNotNull);
        expect(confirmed!.policy, BackupCollisionPolicy.keepBothAsCopy);
        expect(confirmed!.copyCount, 1);
        expect(confirmed!.insertCount, 1);
      },
    );

    testWidgets(
      'DuplicateReviewSheet displays cluster and invokes inspect callback',
      (tester) async {
        String? inspectedA;
        String? inspectedB;

        await tester.pumpWidget(
          _a11yHarness(
            brightness: Brightness.light,
            textScale: 1.0,
            child: DuplicateReviewSheet(
              report: dupReport,
              articlesById: {
                persisted.id: persisted,
                secondArticle.id: secondArticle,
              },
              onInspectPair: (a, b) {
                inspectedA = a;
                inspectedB = b;
              },
            ),
          ),
        );

        expect(find.text('Exact match'), findsOneWidget);
        expect(find.text('100%'), findsOneWidget);

        await tester.tap(find.text('Compare top pair'));
        await tester.pumpAndSettle();

        expect(inspectedA, isNotNull);
        expect(inspectedB, isNotNull);
        expect({inspectedA, inspectedB}, {persisted.id, secondArticle.id});
      },
    );

    testWidgets(
      'AnthologyExportSheet toggles options and exports compiled anthology',
      (tester) async {
        CompiledAnthology? exported;

        await tester.pumpWidget(
          _a11yHarness(
            brightness: Brightness.light,
            textScale: 1.0,
            child: AnthologyExportSheet(
              articles: [persisted, secondArticle],
              anthologyTitle: 'Harbor Anthology',
              onExport: (compiled) => exported = compiled,
            ),
          ),
        );

        expect(find.text('Articles: 2'), findsOneWidget);

        // Switch ordering to Alphabetical.
        await tester.tap(find.text('Alphabetical'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Export anthology'));
        await tester.tap(find.text('Export anthology'));
        await tester.pumpAndSettle();

        expect(exported, isNotNull);
        expect(exported!.articleCount, 2);
        expect(exported!.tocEntries.first.title, 'Winter Harbor Notes');
        expect(exported!.markdown, contains('# Harbor Anthology'));
      },
    );

    testWidgets('empty backup and empty anthology disable confirm actions', (
      tester,
    ) async {
      const emptyBackup = LocalArticleBackup(
        version: LocalArticleCodec.backupVersion,
        checksumState: LocalArticleBackupChecksum.absent,
        articles: <LocalArticle>[],
      );

      await tester.pumpWidget(
        _a11yHarness(
          brightness: Brightness.light,
          textScale: 1.0,
          child: BackupImportPreviewSheet(
            backup: emptyBackup,
            existingArticles: const <LocalArticle>[],
            onConfirm: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unverified checksum'), findsOneWidget);
      expect(find.text('This backup contains no articles.'), findsOneWidget);

      await tester.pumpWidget(
        _a11yHarness(
          brightness: Brightness.dark,
          textScale: 1.0,
          child: AnthologyExportSheet(
            articles: const <LocalArticle>[],
            anthologyTitle: 'Empty',
            onExport: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Select at least one article to compile.'),
        findsOneWidget,
      );
    });
  });
}
