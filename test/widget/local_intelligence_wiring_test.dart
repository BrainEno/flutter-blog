import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/local_only_router.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/recording_local_exporter.dart';
import '../support/recording_local_importer.dart';
import '../support/settle.dart';

final _zh = lookupAppLocalizations(const Locale('zh'));
final _t0 = DateTime.utc(2026, 12, 1, 8);
final _t1 = DateTime.utc(2026, 12, 2, 8);

LocalArticle _article({
  required String id,
  required String title,
  required String body,
  List<String> tags = const [],
  String? folder,
  DateTime? updatedAt,
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  tags: tags,
  folder: folder,
  createdAt: _t0,
  updatedAt: updatedAt ?? _t0,
);

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;
  late RecordingLocalArticleExporter exporter;
  late RecordingLocalArticleImporter importer;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    exporter = RecordingLocalArticleExporter();
    importer = RecordingLocalArticleImporter(cancelled: true);
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    final router = createLocalOnlyRouter(
      repository: () => repository,
      exporter: () => exporter,
      importer: () => importer,
      markdownImporter: () => RecordingLocalMarkdownImporter(cancelled: true),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await settle(tester);
  }

  Future<void> seed(WidgetTester tester, LocalArticle article) async {
    final result = await tester.runAsync(() => repository.create(article));
    result!.fold((f) => fail(f.message), (_) {});
  }

  testWidgets('editor tools open outline, stats, and apply typography fixes', (
    tester,
  ) async {
    await seed(
      tester,
      _article(
        id: 'local:0000000000000001',
        title: '荒原札记',
        body: '# 序章\n\n中英文混排Flutter测试。\n\n## 第二节\n\n正文内容在这里。',
      ),
    );
    await pumpApp(tester);

    // Open the seeded article in the editor.
    await tester.tap(find.text('荒原札记'));
    await settle(tester);

    // 1. Open Document Outline and jump to second heading.
    await tester.tap(find.byKey(const ValueKey('local-editor-tools-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-editor-tool-outline')));
    await settle(tester);

    expect(find.text(_zh.localIntelOutlineTitle), findsOneWidget);
    await tester.tap(find.text('第二节'));
    await settle(tester);
    expect(find.text(_zh.localEditorOutlineJumped(5)), findsOneWidget);

    // 2. Open Document Stats sheet and verify localized section headers.
    await tester.tap(find.byKey(const ValueKey('local-editor-tools-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-editor-tool-stats')));
    await settle(tester);
    expect(find.text(_zh.localIntelStatsTitle), findsOneWidget);
    expect(find.text(_zh.localIntelStatsWordUnits), findsOneWidget);
    Navigator.of(tester.element(find.text(_zh.localIntelStatsTitle))).pop();
    await settle(tester);

    // 3. Open Editorial Readiness sheet and apply one-tap typography fixes.
    await tester.tap(find.byKey(const ValueKey('local-editor-tools-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-editor-tool-readiness')));
    await settle(tester);
    expect(find.text(_zh.localIntelReadinessTitle), findsOneWidget);

    final applyButton = find.text(_zh.localIntelReadinessApplyFixes);
    expect(applyButton, findsOneWidget);
    await tester.ensureVisible(applyButton);
    await tester.tap(applyButton);
    await settle(tester);

    expect(find.text(_zh.localEditorTypographyApplied), findsOneWidget);
    final bodyField = tester.widget<TextField>(find.byType(TextField).at(1));
    expect(bodyField.controller!.text, contains('中英文混排 Flutter 测试'));
  });

  testWidgets('library structured search filters by tag and shows snippets', (
    tester,
  ) async {
    await seed(
      tester,
      _article(
        id: 'local:0000000000000001',
        title: 'Essay One',
        body: 'A deep reflection on modernist cinema and rhythm.',
        tags: const ['cinema', 'essay'],
      ),
    );
    await seed(
      tester,
      _article(
        id: 'local:0000000000000002',
        title: 'Essay Two',
        body: 'Draft notes about cinema without the tag.',
        tags: const ['notes'],
      ),
    );
    await pumpApp(tester);

    await tester.enterText(find.byType(TextField).first, '#cinema rhythm');
    await settle(tester);

    expect(find.text('Essay One'), findsOneWidget);
    expect(find.text('Essay Two'), findsNothing);
    expect(find.textContaining('modernist cinema'), findsOneWidget);
  });

  testWidgets('library tools compile and export Markdown anthology', (
    tester,
  ) async {
    await seed(
      tester,
      _article(
        id: 'local:0000000000000001',
        title: 'Chapter One',
        body: 'Opening chapter prose.',
      ),
    );
    await seed(
      tester,
      _article(
        id: 'local:0000000000000002',
        title: 'Chapter Two',
        body: 'Closing chapter prose.',
      ),
    );
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('local-library-tools-menu')));
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('local-library-tool-anthology')),
    );
    await settle(tester);

    expect(find.text(_zh.localIntelAnthologyTitle), findsOneWidget);
    final exportBtn = find.text(_zh.localIntelAnthologyExportAction);
    await tester.ensureVisible(exportBtn);
    await tester.tap(exportBtn);
    await settle(tester);

    expect(exporter.fileCalls.length, 1);
    expect(
      exporter.fileCalls.single.file.fileName.startsWith(
        'belog-local-anthology-',
      ),
      isTrue,
    );
    expect(exporter.fileCalls.single.file.text, contains('Chapter One'));
    expect(exporter.fileCalls.single.file.text, contains('Chapter Two'));
    expect(find.text(_zh.localLibraryAnthologyDone(2)), findsOneWidget);
  });

  testWidgets('library tools preview backup diff and keep both as copy', (
    tester,
  ) async {
    const sharedId = 'local:00000000000000aa';
    await seed(
      tester,
      _article(
        id: sharedId,
        title: 'Shared Essay',
        body: 'Original local manuscript text.',
        updatedAt: _t0,
      ),
    );

    final backupJson = LocalArticleCodec.encodeBackup([
      _article(
        id: sharedId,
        title: 'Shared Essay',
        body: 'Updated backup manuscript text.',
        updatedAt: _t1,
      ),
    ], _t1);
    importer = RecordingLocalArticleImporter(text: backupJson);

    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('local-library-tools-menu')));
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('local-library-tool-smart-import')),
    );
    await settle(tester);

    expect(find.text(_zh.localIntelBackupPreviewTitle), findsOneWidget);
    // Switch policy to keep both as copy.
    await tester.tap(find.text(_zh.localIntelBackupPolicyKeepBoth));
    await settle(tester);

    final confirmBtn = find.text(_zh.localIntelBackupConfirmAction);
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await settle(tester);

    expect(find.text(_zh.localLibrarySmartImportDone(1, 0)), findsOneWidget);
    final rows = await tester.runAsync(() => repository.list());
    final all = rows!.fold((f) => fail(f.message), (list) => list);
    expect(all.length, 2);
  });

  testWidgets(
    'library tools detect duplicate drafts, compare top pair, and save separate copy',
    (tester) async {
      const sharedProse =
          'This is a long serious literature draft about memory, architecture, '
          'and silence in northern cities across winter seasons.';
      await seed(
        tester,
        _article(
          id: 'local:0000000000000011',
          title: 'Northern Draft A',
          body: '$sharedProse Ending A.',
          updatedAt: _t0,
        ),
      );
      await seed(
        tester,
        _article(
          id: 'local:0000000000000012',
          title: 'Northern Draft B',
          body: '$sharedProse Ending B.',
          updatedAt: _t1,
        ),
      );
      await pumpApp(tester);

      await tester.tap(find.byKey(const ValueKey('local-library-tools-menu')));
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('local-library-tool-duplicates')),
      );
      await settle(tester);

      expect(find.text(_zh.localIntelDuplicateTitle), findsOneWidget);
      final inspectBtn = find.text(_zh.localIntelDuplicateInspectPair);
      expect(inspectBtn, findsOneWidget);
      await tester.ensureVisible(inspectBtn);
      await tester.tap(inspectBtn);
      await settle(tester);

      expect(find.text(_zh.localIntelConflictTitle), findsOneWidget);
      final keepCopyBtn = find.text(_zh.localIntelConflictKeepBothCopy);
      await tester.ensureVisible(keepCopyBtn);
      await tester.tap(keepCopyBtn);
      await settle(tester);

      expect(find.text(_zh.localLibraryConflictCopied), findsOneWidget);
      final rows = await tester.runAsync(() => repository.list());
      final all = rows!.fold((f) => fail(f.message), (list) => list);
      expect(all.length, 3);
    },
  );
}
