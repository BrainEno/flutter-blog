import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_page.dart';
import 'package:belog/init_dependencies.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/app_router.dart';
import 'package:belog/router/local_only_router.dart';
import 'package:belog/router/route_paths.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

final _zh = lookupAppLocalizations(const Locale('zh'));
final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

/// Lets real database futures finish. Drift runs on the real event loop, so
/// the test has to step outside the fake clock to see its results.
///
/// It also runs out the route and dialog transitions with fixed pumps.
/// `pumpAndSettle` is avoided on purpose: a focused text field keeps a cursor
/// animation running, so it would never settle.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pump(const Duration(milliseconds: 400));
}

Future<List<LocalArticle>> _listed(
  WidgetTester tester,
  LocalArticleRepository repository,
) async {
  final result = await tester.runAsync(() => repository.list());
  return result!.fold((failure) => fail(failure.message), (list) => list);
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

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
  });

  tearDown(() async {
    await database.close();
  });

  GoRouter localRouter() {
    final router = createLocalOnlyRouter(repository: () => repository);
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

  testWidgets(
    'a stale no-wave link in a Local-only launch lands on the library',
    (tester) async {
      final router = localRouter();
      await _pumpLocalApp(tester, router);

      for (final location in [
        RoutePaths.login,
        '${RoutePaths.login}?${RoutePaths.redirectQuery}=/editor',
        RoutePaths.saved,
        RoutePaths.view('hello-world'),
        RoutePaths.editor,
      ]) {
        router.go(location);
        await settle(tester);
        expect(
          find.text(_zh.localLibraryNew),
          findsOneWidget,
          reason: location,
        );
      }
    },
  );
}
