import 'dart:io';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/repositories/local_article_repository_impl.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:belog/features/blog/presentation/pages/local_article_editor_page.dart';
import 'package:belog/features/blog/presentation/pages/local_library_page.dart';
import 'package:belog/features/auth/presentation/pages/login_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/app_router.dart';
import 'package:belog/router/route_paths.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import '../support/either_peek.dart';

/// A bounded stand-in for `pumpAndSettle`.
///
/// `pumpAndSettle` waits up to ten minutes for the frame budget to go quiet, so
/// one widget that keeps a ticker alive stalls the whole CI job instead of
/// failing this test. Ten frames at 120ms covers a route transition and a
/// same-isolate SQLite write, and a test that needed more now fails on its
/// expectation - which is a report, not a hang.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// The guard, at the two ends of the requirement.
///
/// A build with no configured backend must reach the local library and nothing
/// else - and must not be *routed into* a page whose collaborators do not
/// exist. A build with a backend must keep the local library open while signed
/// out, and a session dropping underneath an open local editor must not evict
/// the author from it. The no-wave guard is checked in the same file, because
/// "local routes are open" is only worth anything if "remote routes still
/// aren't" stays true.
void main() {
  late Directory dir;
  late AppDatabase db;
  late LocalArticleRepository repository;
  late AppUserCubit appUser;
  AppRouterHandle? handle;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-route-');
    db = AppDatabase(NativeDatabase(File('${dir.path}/route.sqlite')));
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
    appUser = AppUserCubit();
    handle = null;
    // The router's local routes resolve the repository from the container, the
    // way production does; only that one registration is needed, and that is
    // the point - no session, no client, no connectivity check.
    GetIt.instance.registerSingleton<LocalArticleRepository>(repository);
  });

  tearDown(() async {
    handle?.dispose();
    await appUser.close();
    await GetIt.instance.reset();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    required bool localOnly,
    required String at,
  }) async {
    handle = createAppRouter(
      appUserCubit: appUser,
      initialLocation: at,
      localOnly: localOnly,
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: handle!.router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('zh'), Locale('en')],
      ),
    );
    await settle(tester);
  }

  testWidgets('a build with no backend starts in the local library', (
    tester,
  ) async {
    await open(tester, localOnly: true, at: RoutePaths.feed);

    expect(find.byType(LocalLibraryPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets(
    'in local-only mode a remote location lands in the library, not on a broken page',
    (tester) async {
      // `/editor` needs a session and a client; neither exists in this
      // container. Answering with the library is the honest shape - a page that
      // could only fail is worse than the one screen that works.
      await open(tester, localOnly: true, at: RoutePaths.editor);

      expect(find.byType(LocalLibraryPage), findsOneWidget);
      expect(find.byType(LoginPage), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('a signed-out reader opens the library and the local editor', (
    tester,
  ) async {
    await repository.save(const LocalArticleEdit(title: '离线写的', content: '正文'));

    await open(tester, localOnly: false, at: RoutePaths.localLibrary);

    expect(find.byType(LocalLibraryPage), findsOneWidget);
    expect(find.text('离线写的'), findsOneWidget);

    await tester.tap(find.text('离线写的'));
    await settle(tester);

    expect(find.byType(LocalArticleEditorPage), findsOneWidget);
    expect(find.byKey(const Key('local-editor-title')), findsOneWidget);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('a session dropping does not evict the local editor', (
    tester,
  ) async {
    final created = (await repository.save(
      const LocalArticleEdit(title: '正在写', content: '一句话'),
    )).value!;
    await open(
      tester,
      localOnly: false,
      at: RoutePaths.localArticleEdit(created.id.value),
    );
    expect(find.byType(LocalArticleEditorPage), findsOneWidget);

    // What a failed refresh does to the app-wide identity.
    appUser.updateUser(null);
    await settle(tester);

    expect(
      find.byType(LocalArticleEditorPage),
      findsOneWidget,
      reason: 'no-wave 掉线不得把人踢出自己的草稿',
    );
    expect(find.byType(LoginPage), findsNothing);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('the no-wave guard still guards', (tester) async {
    // The other half: opening the local routes must not have loosened the
    // account routes. A signed-out `/editor` still goes to sign-in.
    await open(tester, localOnly: false, at: RoutePaths.editor);

    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(LocalLibraryPage), findsNothing);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('switching account keeps the local library contents', (
    tester,
  ) async {
    await repository.save(
      const LocalArticleEdit(title: '换号之前写的', content: '正文'),
    );
    await open(tester, localOnly: false, at: RoutePaths.localLibrary);
    expect(find.text('换号之前写的'), findsOneWidget);

    appUser.updateUser(null);
    await settle(tester);
    await tester.pageBack();
    await settle(tester);

    expect(
      find.text('换号之前写的'),
      findsOneWidget,
      reason: '本机的文章不属于某个账户，切换或退出都不该让它消失',
    );
    expect(await repository.count().value, 1);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
