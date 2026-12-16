import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The write-back offer on the screen where a copy is actually edited.
///
/// 第十一 片 put the entry point on the reader's bar, which is where a *workspace page*
/// lives; a copy lives here, in the local editor, and only this screen holds the row the
/// author just changed. Three claims are worth pinning, and they are the reason the
/// action is a callback handed in rather than something the page looks up itself:
///
/// * the button exists **only when something can receive the write**: a thunk that
///   answers null on a build with no Notion scope leaves no button, because ADR 0003
///   says an offer that can only fail is worse than silence;
/// * pressing it sends the row **as the device saved it**: the editor flushes first and
///   hands over the row read back after that flush, so a confirmation screen never
///   quotes text that was never stored;
/// * a press cannot become two writes - the second tap has to be refused somewhere, and
///   this file records where.
void main() {
  const id = 'local:0123456789abcdef0123456789abcdef';
  final saved = DateTime.utc(2026, 11, 29, 8);

  late AppDatabase database;
  late LocalArticleRepository repository;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    await repository.create(
      LocalArticle(
        id: id,
        title: '原来的标题',
        body: '原来的正文',
        summary: '作者写的摘要',
        tags: const ['散文'],
        createdAt: saved,
        updatedAt: saved,
      ),
    );
  });

  tearDown(() async => database.close());

  Future<void> pump(
    WidgetTester tester, {
    LocalArticleWriteBack? Function()? writeBack,
  }) async {
    tester.view.physicalSize = const Size(1100, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LocalEditorPage(
          repository: repository,
          articleId: id,
          writeBack: writeBack,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('offers the action only when a workspace can receive it', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('local-editor-write-back')), findsNothing);

    await pump(
      tester,
      writeBack: () => (context, article) async {
        expect(article.id, id);
      },
    );
    expect(
      find.byKey(const ValueKey('local-editor-write-back')),
      findsOneWidget,
    );
  });

  testWidgets('sends the row as the device saved it, not as the field shows it', (
    tester,
  ) async {
    LocalArticle? handed;
    await pump(
      tester,
      writeBack: () => (context, article) async {
        handed = article;
      },
    );

    await tester.enterText(find.byType(TextField).first, '改过的标题');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('local-editor-write-back')));
    await tester.pumpAndSettle();

    // The order is the whole claim: flush, read back, then build the agreement. A quote
    // made from the field's live text would describe words this device has not stored,
    // and the author would approve something the app cannot repeat.
    expect(handed, isNotNull);
    expect(handed!.title, '改过的标题');
    expect(handed!.body, '原来的正文');
    expect(handed!.id, id);
    expect(handed!.revision, greaterThan(0));
  });

  testWidgets('a pressed action is not pressed twice', (tester) async {
    var calls = 0;
    await pump(
      tester,
      writeBack: () => (context, article) async {
        calls = calls + 1;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      },
    );

    final button = find.byKey(const ValueKey('local-editor-write-back'));
    await tester.tap(button);
    await tester.pump();
    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(calls, 1);
  });
}
