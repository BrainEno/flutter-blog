import 'dart:async';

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

/// The import screen, driven end to end against a real library.
///
/// The page is given a fake *picker* only: the codec, the plan, the repository
/// and SQLite are the ones the app uses. That is the point of the split - a
/// test that faked the plan too would pass while the app refused every file.
final _zh = lookupAppLocalizations(const Locale('zh'));
final _t0 = DateTime.utc(2026, 11, 29, 8);
const _devId = 'local:dev000000000001';

LocalArticle _article({
  String id = 'local:file000000000001',
  String title = '文件里的稿子',
  String body = '文件正文',
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

/// A v2 file, exactly as this app writes it.
String _backup(List<LocalArticle> articles) =>
    LocalArticleCodec.encodeBackup(articles, _t0);

/// A v1 file: no checksum, and a version that says so.
///
/// Both halves change together, because a file that claims to be version 2 and
/// carries no checksum is a refusal rather than an old file, and the screen has
/// to tell those two apart.
String _unsigned(List<LocalArticle> articles) => _backup(articles)
    .replaceFirst(RegExp(r'"checksum": "[^"]*",\s*'), '')
    // Whatever version this build writes, a v1 file is one that predates the
    // checksum field. Named by number rather than by the current constant so the
    // fixture keeps meaning "old file" the day the backup version moves again -
    // which it did for the authored date, and a stale literal here would have
    // quietly turned this case into "a v3 file with its checksum removed".
    .replaceFirst(RegExp(r'"version": \d+'), '"version": 1');

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;
  late RecordingLocalArticleImporter importer;
  late RecordingLocalMarkdownImporter markdownImporter;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    importer = RecordingLocalArticleImporter(cancelled: true);
    // Cancelled by default: every case in this file is about the backup import,
    // and a batch picker that answered with files would make those taps land on
    // the wrong screen's flow.
    markdownImporter = RecordingLocalMarkdownImporter(cancelled: true);
  });

  tearDown(() async {
    await database.close();
  });

  /// The page is given its ports when the route builds it, so every fake has
  /// to be assigned *before* this call. The thunk in front of each one only
  /// defers the lookup from app start to page build - which is what lets a test
  /// swap `importer` between cases, and it is also why a swap after this line
  /// is a silent no-op: the author would be tapping the previous case's picker,
  /// which cancels, and a cancelled import shows nothing at all.
  Future<void> pumpLibrary(WidgetTester tester) async {
    final router = createLocalOnlyRouter(
      repository: () => repository,
      exporter: () => RecordingLocalArticleExporter(),
      importer: () => importer,
      markdownImporter: () => markdownImporter,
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
    result!.fold((failure) => fail(failure.toString()), (_) {});
  }

  // Drift runs on the real event loop, so every read here goes through
  // `runAsync` - a bare `await` inside `testWidgets` waits on a clock that is
  // not advancing, which is a timeout rather than a verdict.
  Future<List<LocalArticle>> rows(WidgetTester tester) async {
    final result = await tester.runAsync(() => repository.list());
    return result!.fold((failure) => fail(failure.message), (list) => list);
  }

  Future<LocalArticle> reload(WidgetTester tester, String id) async {
    final result = await tester.runAsync(() => repository.get(id));
    return result!.fold(
      (failure) => fail(failure.message),
      (article) => article ?? fail('the row is gone'),
    );
  }

  Future<void> tapImport(WidgetTester tester) =>
      tester.tap(find.byKey(const ValueKey('local-library-import')));

  Future<void> confirm(WidgetTester tester) =>
      tester.tap(find.byKey(const ValueKey('local-import-confirm')));

  Finder snackBar(String message) =>
      find.descendant(of: find.byType(SnackBar), matching: find.text(message));

  testWidgets('a new article is added, and the sheet said it would be', (
    tester,
  ) async {
    importer = RecordingLocalArticleImporter(text: _backup([_article()]));
    await pumpLibrary(tester);
    expect(find.text('文件里的稿子'), findsNothing);

    await tapImport(tester);
    await settle(tester);
    expect(find.text(_zh.localImportTitle), findsOneWidget);
    expect(find.text(_zh.localImportAdds(1)), findsOneWidget);
    expect(find.text(_zh.localImportReplaces(0)), findsOneWidget);
    // Nothing is written while the sheet is up: the preview is a promise, and
    // it becomes a write only on the button.
    expect(find.text('文件里的稿子'), findsNothing);

    await confirm(tester);
    await settle(tester);
    expect(find.text('文件里的稿子'), findsOneWidget);
    expect(snackBar(_zh.localImportDone(1, 0)), findsOneWidget);
    expect(await rows(tester), hasLength(1));
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('closing the picker writes nothing and says nothing', (
    tester,
  ) async {
    importer = RecordingLocalArticleImporter(cancelled: true);
    await pumpLibrary(tester);
    await tapImport(tester);
    await settle(tester);
    expect(importer.calls, 1);
    expect(find.byKey(const ValueKey('local-import-confirm')), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(await rows(tester), isEmpty);
  });

  testWidgets('a file that is not a backup is named, not shrugged at', (
    tester,
  ) async {
    importer = RecordingLocalArticleImporter(
      text: '{"format":"someotherapp","version":1,"articles":[]}',
    );
    await pumpLibrary(tester);
    await tapImport(tester);
    await settle(tester);
    expect(snackBar(_zh.localImportIssueNotABackup), findsOneWidget);
    expect(find.byKey(const ValueKey('local-import-confirm')), findsNothing);
    expect(await rows(tester), isEmpty);
  });

  testWidgets('an edited file is refused whole, with the reason', (
    tester,
  ) async {
    // One character changed inside a body: the file no longer says what the app
    // wrote, and the author has to hear that rather than get a partial library
    // they will go on trusting.
    importer = RecordingLocalArticleImporter(
      text: _backup([_article()]).replaceFirst('文件正文', '被改过了'),
    );
    await pumpLibrary(tester);
    await tapImport(tester);
    await settle(tester);
    expect(snackBar(_zh.localImportIssueEdited), findsOneWidget);
    expect(await rows(tester), isEmpty);
  });

  testWidgets('an old file imports, and keeps its caveat on screen', (
    tester,
  ) async {
    importer = RecordingLocalArticleImporter(text: _unsigned([_article()]));
    await pumpLibrary(tester);
    await tapImport(tester);
    await settle(tester);
    // The sheet carries the caveat before the write, so it can change the
    // decision to confirm.
    expect(find.text(_zh.localImportUnproven), findsOneWidget);

    await confirm(tester);
    await settle(tester);
    expect(find.text('文件里的稿子'), findsOneWidget);
    // And it outlives the snackbar: it describes the library the author is
    // about to keep reading, not the tap that produced it.
    expect(find.textContaining(_zh.localImportUnproven), findsWidgets);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('identical content is not offered as a write', (tester) async {
    final same = _article(id: _devId);
    await seed(tester, same);
    importer = RecordingLocalArticleImporter(text: _backup([same]));
    await pumpLibrary(tester);

    await tapImport(tester);
    await settle(tester);
    expect(snackBar(_zh.localImportNothingToWrite), findsOneWidget);
    expect(find.byKey(const ValueKey('local-import-confirm')), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('an empty backup is an answer, not a failure', (tester) async {
    importer = RecordingLocalArticleImporter(text: _backup(const []));
    await pumpLibrary(tester);
    await tapImport(tester);
    await settle(tester);
    expect(snackBar(_zh.localImportEmptyFile), findsOneWidget);
    expect(find.byKey(const ValueKey('local-import-confirm')), findsNothing);
  });

  testWidgets('a row that moved while the sheet was open is not overwritten', (
    tester,
  ) async {
    await seed(tester, _article(id: _devId, title: '设备上的', body: '设备正文'));
    importer = RecordingLocalArticleImporter(
      text: _backup([_article(id: _devId, title: '设备上的', body: '文件正文，旧的')]),
    );
    await pumpLibrary(tester);

    await tapImport(tester);
    await settle(tester);
    // The preview names the article it would replace, because that is the row
    // the author has to recognise.
    expect(find.text(_zh.localImportReplacedHeader), findsOneWidget);
    expect(find.text(_zh.localImportReplaces(1)), findsOneWidget);

    // The author edits on the device while the sheet is open, so the revision
    // the preview was built on is now stale.
    await tester.runAsync(() async {
      final got = await repository.get(_devId);
      final current = got.fold(
        (failure) => fail(failure.message),
        (article) => article ?? fail('the row is gone'),
      );
      await repository.commit(
        current.copyWith(title: '作者又改了一次', body: '新的设备正文'),
        expectedRevision: current.revision,
      );
    });

    await confirm(tester);
    await settle(tester);
    expect(find.textContaining(_zh.localImportRefusedHeader), findsOneWidget);
    expect((await reload(tester, _devId)).body, '新的设备正文');
    expect(find.text('作者又改了一次'), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('a second tap while a file is being read is not queued', (
    tester,
  ) async {
    final gate = Completer<void>();
    importer = RecordingLocalArticleImporter(
      text: _backup([_article()]),
      gate: gate,
    );
    await pumpLibrary(tester);

    await tapImport(tester);
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('local-library-import')),
          )
          .onPressed,
      isNull,
      reason: '两次读取同一次导入，只会让后一次的预览对着前一次的库',
    );
    await tapImport(tester);

    gate.complete();
    await settle(tester);
    expect(importer.calls, 1);
    expect(find.byKey(const ValueKey('local-import-confirm')), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
