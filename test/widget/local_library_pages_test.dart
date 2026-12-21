import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_page.dart';
import 'package:belog/init_dependencies.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/app_router.dart';
import 'package:belog/router/local_only_router.dart';
import 'package:belog/router/route_paths.dart';
import 'package:drift/native.dart';
import 'package:fpdart/fpdart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/recording_local_importer.dart';
import '../support/recording_local_exporter.dart';
import '../support/settle.dart';

final _zh = lookupAppLocalizations(const Locale('zh'));
final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

Future<List<LocalArticle>> _listed(
  WidgetTester tester,
  LocalArticleRepository repository,
) async {
  final result = await tester.runAsync(() => repository.list());
  return result!.fold((failure) => fail(failure.message), (list) => list);
}

/// The body of the new-draft slot, read outside the widget tree because the
/// store is only reachable through the repository the page was given.
Future<String> _slotBody(
  WidgetTester tester,
  LocalArticleRepository repo,
) async {
  final result = await tester.runAsync(
    () => repo.getAutosave(LocalArticleIds.newDraftSlot),
  );
  final buffer = result!.fold(
    (failure) => fail('slot unreadable: ${failure.code}'),
    (buffer) => buffer,
  );
  return buffer?.body ?? '';
}

/// The same library with two switches a test can flip: the new-draft slot's
/// read, and the create that would move a draft onto a row. Everything else
/// forwards, so a page that writes over a draft it could not read is caught by
/// this file instead of argued about in review.
class _FaultySlotRepository implements LocalArticleRepository {
  _FaultySlotRepository(this.inner);

  final LocalArticleRepository inner;

  /// Flipped by a test to stand in for storage coming back.
  bool readFails = true;

  /// True holds the row back, which keeps an editor on the state it would
  /// otherwise leave the moment its debounced save lands.
  bool createFails = false;

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) {
    if (readFails && LocalArticleIds.isNewDraftSlot(id)) {
      return Future.value(
        left(
          const Failure(
            'slot unreadable',
            kind: FailureKind.storage,
            code: LocalArticleFailureCodes.storage,
          ),
        ),
      );
    }
    return inner.getAutosave(id);
  }

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) => inner.list(folder: folder, query: query);

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) => inner.get(id);

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) {
    if (createFails) {
      return Future.value(
        left(
          const Failure(
            'disk full',
            kind: FailureKind.storage,
            code: LocalArticleFailureCodes.storage,
          ),
        ),
      );
    }
    return inner.create(article);
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) => inner.commit(
    article,
    expectedRevision: expectedRevision,
    absorbsAutosaveSavedAtOrBefore: absorbsAutosaveSavedAtOrBefore,
  );

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) =>
      inner.putAutosave(autosave);

  @override
  Future<Either<Failure, void>> delete(String id) => inner.delete(id);
}

Future<void> _pumpLocalApp(WidgetTester tester, GoRouter router) async {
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

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;

  /// The share sheet is not in this process: the page talks to the
  /// [LocalArticleExporter] port, and this records what the author asked for.
  late RecordingLocalArticleExporter exporter;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    exporter = RecordingLocalArticleExporter();
  });

  tearDown(() async {
    await database.close();
  });

  GoRouter localRouter() {
    final router = createLocalOnlyRouter(
      repository: () => repository,
      exporter: () => exporter,
      // Nothing in this file asks for a file; `cancelled: true` says so rather
      // than leaving a fake that would answer with a refusal if it were called.
      importer: () => RecordingLocalArticleImporter(cancelled: true),
      markdownImporter: () => RecordingLocalMarkdownImporter(cancelled: true),
    );
    addTearDown(router.dispose);
    return router;
  }

  testWidgets('signed out with no articles, the library offers a new article', (
    tester,
  ) async {
    await _pumpLocalApp(tester, localRouter());
    expect(find.text(_zh.localLibraryEmpty), findsOneWidget);
    expect(find.text(_zh.localLibraryNew), findsOneWidget);
  });

  testWidgets(
    'create, type, and the status reports saved only after the write',
    (tester) async {
      await _pumpLocalApp(tester, localRouter());
      await tester.tap(find.text(_zh.localLibraryNew));
      await settle(tester);

      await tester.enterText(find.byType(TextField).at(0), 'Morning');
      await tester.pump();
      expect(find.text(_zh.localEditorStatusUnsaved), findsOneWidget);
      expect(find.text(_zh.localEditorStatusSaved), findsNothing);

      await tester.pump(AppDurations.localAutosaveDebounce);
      await settle(tester);
      expect(find.text(_zh.localEditorStatusSaved), findsOneWidget);

      final stored = await _listed(tester, repository);
      expect(stored.map((a) => a.title), ['Morning']);
    },
  );

  testWidgets('back saves the pending text before leaving the editor', (
    tester,
  ) async {
    await _pumpLocalApp(tester, localRouter());
    await tester.tap(find.text(_zh.localLibraryNew));
    await settle(tester);

    await tester.enterText(find.byType(TextField).at(0), 'Draft');
    await tester.pump();
    await tester.tap(find.byTooltip(_zh.actionBack));
    await settle(tester);

    expect(find.byType(LocalEditorPage), findsNothing);
    expect(find.text('Draft'), findsOneWidget);
    expect((await _listed(tester, repository)).single.title, 'Draft');
  });

  testWidgets(
    'a new article opens holding the draft the last launch left behind',
    (tester) async {
      // The slot is the only durable place an article that never got a row has,
      // so the screen that would create one is also the screen that has to read
      // it back - named as unsaved, and without a row until the author says so.
      await repository.putAutosave(
        LocalAutosave(
          articleId: LocalArticleIds.newDraftSlot,
          title: '上次没写完',
          body: '一行都还没进库',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      await _pumpLocalApp(tester, localRouter());
      await tester.tap(find.text(_zh.localLibraryNew));
      await settle(tester);

      expect(find.text('上次没写完'), findsOneWidget);
      expect(find.text(_zh.localEditorRecovered), findsOneWidget);
      expect(find.text(_zh.localEditorStatusUnsaved), findsOneWidget);
      expect(await _listed(tester, repository), isEmpty);

      // Reading a draft back and leaving is not a decision to have an article.
      await tester.tap(find.byTooltip(_zh.actionBack));
      await settle(tester);
      expect(find.byType(LocalEditorPage), findsNothing);
      expect(await _listed(tester, repository), isEmpty);
    },
  );

  testWidgets('typing after that resume is what makes it an article', (
    tester,
  ) async {
    await repository.putAutosave(
      LocalAutosave(
        articleId: LocalArticleIds.newDraftSlot,
        title: '上次没写完',
        body: '一行都还没进库',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    await _pumpLocalApp(tester, localRouter());
    await tester.tap(find.text(_zh.localLibraryNew));
    await settle(tester);

    await tester.enterText(find.byType(TextField).at(1), '今天补完的一段');
    await tester.pump(AppDurations.localAutosaveDebounce);
    await settle(tester);

    final stored = await _listed(tester, repository);
    expect(stored.map((a) => a.title), ['上次没写完']);
    expect(stored.single.body, '今天补完的一段');
    // The row holds the text now, so the slot gives it up: the next new article
    // must open empty, not offer the same draft a second time.
    final left = await tester.runAsync(
      () => repository.getAutosave(LocalArticleIds.newDraftSlot),
    );
    expect(
      left!.fold((failure) => fail(failure.message), (buffer) => buffer),
      isNull,
    );
  });

  testWidgets('delete asks first and removes the article once confirmed', (
    tester,
  ) async {
    await tester.runAsync(
      () => repository.create(
        LocalArticle(
          id: _id,
          title: 'Old',
          body: 'body',
          createdAt: _t0,
          updatedAt: _t0,
        ),
      ),
    );
    await _pumpLocalApp(tester, localRouter());
    expect(find.text('Old'), findsOneWidget);

    await tester.tap(find.byTooltip(_zh.actionDelete).first);
    await settle(tester);
    expect(find.text(_zh.localLibraryDeleteTitle), findsOneWidget);

    await tester.tap(find.text(_zh.actionDelete));
    await settle(tester);
    expect(find.text('Old'), findsNothing);
    expect(find.text(_zh.localLibraryEmpty), findsOneWidget);
    expect(await _listed(tester, repository), isEmpty);
  });

  testWidgets('cancelling the delete keeps the article', (tester) async {
    await tester.runAsync(
      () => repository.create(
        LocalArticle(
          id: _id,
          title: 'Keep me',
          body: 'body',
          createdAt: _t0,
          updatedAt: _t0,
        ),
      ),
    );
    await _pumpLocalApp(tester, localRouter());

    await tester.tap(find.byTooltip(_zh.actionDelete).first);
    await settle(tester);
    await tester.tap(find.text(_zh.actionCancel));
    await settle(tester);

    expect(find.text('Keep me'), findsOneWidget);
    expect((await _listed(tester, repository)).single.id, _id);
  });

  testWidgets(
    'an expired or refused no-wave session does not eject the editor',
    (tester) async {
      final appUser = AppUserCubit();
      addTearDown(appUser.close);
      appUser.updateUser(
        User(
          id: 'u1',
          email: 'u1@example.invalid',
          name: 'U1',
          updatedAt: DateTime.utc(2024),
        ),
      );
      serviceLocator.registerSingleton<LocalArticleRepository>(repository);
      addTearDown(() => serviceLocator.unregister<LocalArticleRepository>());
      final handle = createAppRouter(
        appUserCubit: appUser,
        initialLocation: RoutePaths.localNew,
      );
      addTearDown(handle.dispose);

      await tester.pumpWidget(
        MaterialApp.router(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: handle.router,
        ),
      );
      await settle(tester);
      expect(find.byType(LocalEditorPage), findsOneWidget);

      // The refresh failed and the session is gone: the editor stays put.
      appUser.updateUser(null);
      await settle(tester);
      expect(find.byType(LocalEditorPage), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), 'Still writing');
      await tester.pump();
      await tester.pump(AppDurations.localAutosaveDebounce);
      await settle(tester);
      expect(find.text(_zh.localEditorStatusSaved), findsOneWidget);
      expect((await _listed(tester, repository)).single.title, 'Still writing');
    },
  );

  testWidgets('export asks for a format and hands over exactly one file', (
    tester,
  ) async {
    await tester.runAsync(
      () => repository.create(
        LocalArticle(
          id: _id,
          title: '要导出的稿子',
          body: '正文',
          createdAt: _t0,
          updatedAt: _t0,
        ),
      ),
    );
    await _pumpLocalApp(tester, localRouter());
    expect(find.text('要导出的稿子'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('local-library-export')));
    await settle(tester);
    for (final format in LocalLibraryExportFormat.values) {
      expect(
        find.byKey(ValueKey('local-export-format-${format.name}')),
        findsOneWidget,
        reason: '选择表里三种格式都要能被点到',
      );
    }

    await tester.tap(
      find.byKey(const ValueKey('local-export-format-markdown')),
    );
    await settle(tester);

    expect(exporter.calls, hasLength(1));
    expect(exporter.calls.single.format, LocalLibraryExportFormat.markdown);
    expect(
      exporter.calls.single.articles,
      hasLength(1),
      reason: '导出的就是列表里那一份，不是第二次查询的结果',
    );
    expect(exporter.calls.single.articles.single.title, '要导出的稿子');
    expect(exporter.calls.single.shareTitle, _zh.localExportShareTitle);
    expect(find.text(_zh.localExportDone), findsOneWidget);
  });

  testWidgets('an empty library says so instead of writing a file', (
    tester,
  ) async {
    await _pumpLocalApp(tester, localRouter());

    await tester.tap(find.byKey(const ValueKey('local-library-export')));
    await settle(tester);

    // 「还没有可导出的文章」这句在空库正文里本来就有一行，所以只认 snackbar。
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(_zh.localExportEmpty),
      ),
      findsOneWidget,
    );
    expect(exporter.calls, isEmpty, reason: '写一个空库的文件只是让作者以为自己有东西可看');
    expect(
      find.byKey(const ValueKey('local-export-format-text')),
      findsNothing,
      reason: '没有内容时不该再问格式',
    );
  });

  testWidgets('what the file could not carry stays on the screen', (
    tester,
  ) async {
    await tester.runAsync(
      () => repository.create(
        LocalArticle(
          id: _id,
          title: '带标签的',
          body: '正文',
          tags: const ['随笔'],
          createdAt: _t0,
          updatedAt: _t0,
        ),
      ),
    );
    exporter.file = LocalExportFile(
      fileName: 'belog-local-text-20261130-070502.txt',
      contents: Uint8List.fromList(utf8.encode('x')),
      notes: [ConversionNote(ConversionNoteCode.metadataDropped, 'detail')],
    );
    await _pumpLocalApp(tester, localRouter());

    await tester.tap(find.byKey(const ValueKey('local-library-export')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-export-format-text')));
    await settle(tester);

    // 一条 snackbar 会自己消失；这份说明描述的是作者可能还在分享的同一个文件，
    // 所以留在列表上方。
    expect(find.byKey(const ValueKey('local-export-notes')), findsOneWidget);
    expect(find.textContaining(_zh.localExportLossHeader), findsOneWidget);
    expect(
      find.textContaining(_zh.localExportNoteMetadataDropped),
      findsOneWidget,
      reason: '要说的是这个格式装不下什么，不是 codec 的英文 detail',
    );
    expect(
      find.textContaining('detail'),
      findsNothing,
      reason: 'codec 的英文说明不进界面',
    );
  });

  testWidgets('a failed export says nothing was written', (tester) async {
    await tester.runAsync(
      () => repository.create(
        LocalArticle(
          id: _id,
          title: '写不出去的',
          body: '正文',
          createdAt: _t0,
          updatedAt: _t0,
        ),
      ),
    );
    exporter.failure = StateError('no share target');
    await _pumpLocalApp(tester, localRouter());

    await tester.tap(find.byKey(const ValueKey('local-library-export')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-export-format-backup')));
    await settle(tester);

    expect(find.text(_zh.localExportFailed), findsOneWidget);
    expect(
      find.text(_zh.localExportDone),
      findsNothing,
      reason: '同一件事不能既报成功又报失败',
    );
    expect(exporter.calls, hasLength(1));
  });

  testWidgets(
    'a slot nobody can read is a notice with a retry, not a blank page',
    (tester) async {
      // The cubit refuses to write; this file is where the refusal becomes the
      // author's news. A quiet 「nothing here」 on a failed read is how a storage
      // hiccup turns into 「my draft is gone」 - and then into a write over a
      // draft nobody looked at.
      await repository.putAutosave(
        LocalAutosave(
          articleId: LocalArticleIds.newDraftSlot,
          title: '槽里那份读不出来',
          body: '别盖掉它',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      // The page gets the failing one; the assertions read through the real
      // one, because 「what is in the slot」 is the thing being checked and a
      // check that cannot look is not a check.
      final real = repository;
      final storage = _FaultySlotRepository(real);
      repository = storage;
      await _pumpLocalApp(tester, localRouter());
      await tester.tap(find.text(_zh.localLibraryNew));
      await settle(tester);

      expect(find.byKey(const ValueKey('local-editor-slot')), findsOneWidget);
      expect(find.text(_zh.localEditorSlotUnreadable), findsOneWidget);
      expect(find.text(_zh.actionRetry), findsOneWidget);
      expect(
        find.text(_zh.localEditorStatusSaved),
        findsNothing,
        reason: 'nothing landed, so nothing may say it did',
      );

      // Typing is allowed and goes nowhere durable: the notice outlives the
      // keystroke, and the slot keeps the text behind the failed read.
      await tester.enterText(find.byType(TextField).at(1), '读不到也要能继续打');
      await tester.pump(AppDurations.localAutosaveDebounce);
      await settle(tester);

      expect(await _slotBody(tester, real), '别盖掉它');
      expect(find.text(_zh.localEditorSlotUnreadable), findsOneWidget);
      expect(await _listed(tester, repository), isEmpty);
    },
  );

  testWidgets('a retry that can read hands the draft back to the fields', (
    tester,
  ) async {
    await repository.putAutosave(
      LocalAutosave(
        articleId: LocalArticleIds.newDraftSlot,
        title: '槽里那份读不出来',
        body: '别盖掉它',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    final real = repository;
    final storage = _FaultySlotRepository(real);
    repository = storage;
    await _pumpLocalApp(tester, localRouter());
    await tester.tap(find.text(_zh.localLibraryNew));
    await settle(tester);

    expect(find.text('槽里那份读不出来'), findsNothing);

    // The fill is one-shot, and the state it filled on was the empty, failed
    // one - so a retry that does not re-arm it hands the draft back to a screen
    // that still shows nothing.
    storage.readFails = false;
    await tester.tap(find.text(_zh.actionRetry));
    await settle(tester);

    expect(find.text('槽里那份读不出来'), findsOneWidget);
    expect(find.text('别盖掉它'), findsOneWidget);
    expect(find.text(_zh.localEditorRecovered), findsOneWidget);
    expect(find.text(_zh.localEditorSlotUnreadable), findsNothing);
    expect(find.text(_zh.actionRetry), findsNothing);
    expect(
      await _listed(tester, real),
      isEmpty,
      reason: 'a retry looks; it does not decide to have an article',
    );
  });

  testWidgets(
    'a draft from elsewhere is left alone when the save cannot land',
    (tester) async {
      // The worst shape of the retry: the slot turns out to hold somebody
      // else's draft, and this editor's own text cannot become a row either.
      // Nothing may be given up to make the situation resolve - both texts
      // stay exactly where they are, and the screen says which is which.
      await repository.putAutosave(
        LocalAutosave(
          articleId: LocalArticleIds.newDraftSlot,
          title: '别人的稿子',
          body: '别替我写字',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      final real = repository;
      final storage = _FaultySlotRepository(real);
      repository = storage;
      await _pumpLocalApp(tester, localRouter());
      await tester.tap(find.text(_zh.localLibraryNew));
      await settle(tester);

      await tester.enterText(find.byType(TextField).at(1), '我这边打的字');
      storage.readFails = false;
      storage.createFails = true;
      await tester.tap(find.text(_zh.actionRetry));
      await tester.pump(AppDurations.localAutosaveDebounce);
      await settle(tester);

      expect(find.text(_zh.localEditorSlotElsewhere), findsOneWidget);
      expect(
        find.text(_zh.localEditorStatusSaved),
        findsNothing,
        reason: 'the create failed, so the row does not exist',
      );
      expect(
        find.text('我这边打的字'),
        findsOneWidget,
        reason: 'the author keeps their text in front of them',
      );
      expect(
        await _slotBody(tester, real),
        '别替我写字',
        reason: 'a draft this editor did not write is not its to replace',
      );
    },
  );
}
