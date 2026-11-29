import 'dart:io';

import 'package:belog/boot/boot_mode.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/network/offline_connection_checker.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/presentation/pages/blog_page.dart';
import 'package:belog/features/blog/presentation/pages/content_sources_page.dart';
import 'package:belog/features/blog/presentation/pages/local_editor_page.dart';
import 'package:belog/features/blog/presentation/pages/local_library_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/app_router.dart';
import 'package:belog/router/route_paths.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

/// The app a build with no `API_BASE_URL` boots into.
///
/// The router is where "local mode needs no account" is either true or a
/// promise: a protected guard, a shell branch that resolves a no-wave bloc, or
/// a home route that 404s would each make the library unreachable before a
/// single line of the store ever ran. These tests pin the tree, not the pages
/// (the library and the editor have their own files).
void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore store;
  late AppRouterHandle handle;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(database);
    // The real modules a local-only boot registers, on an in-memory database:
    // no hand-picked subset, so a route that needs a type this boot lacks fails
    // here the way it would in production.
    const connectivity = OfflineConnectionChecker();
    GetIt.instance.registerSingleton<ConnectionChecker>(connectivity);
    registerAppModules(
      GetIt.instance,
      DependencyContext.localOnly(
        database: database,
        documentsDirectory: Directory.systemTemp,
        connectionChecker: connectivity,
      ),
    );
  });

  tearDown(() async {
    handle.dispose();
    await GetIt.instance.reset();
    await database.close();
  });

  GoRouter localRouter({String initialLocation = '/'}) {
    handle = createAppRouter(
      appUserCubit: GetIt.instance<AppUserCubit>(),
      bootMode: BootMode.localOnly,
      initialLocation: initialLocation,
    );
    return handle.router;
  }

  Future<void> pump(WidgetTester tester, GoRouter router) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          // The same root providers `NoWaveBootApp` installs: a local-only boot
          // skips only the AuthBloc, because no-wave auth is what it lacks.
          BlocProvider<ThemeBloc>.value(value: GetIt.instance<ThemeBloc>()),
          BlocProvider<LocaleBloc>.value(value: GetIt.instance<LocaleBloc>()),
          BlocProvider<AppUserCubit>.value(
            value: GetIt.instance<AppUserCubit>(),
          ),
        ],
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.lightThemeMode,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the home route opens the source hub, not a 404', (tester) async {
    final router = localRouter();
    await pump(tester, router);
    expect(find.byType(ContentSourcesPage), findsOneWidget);
    expect(find.text('Page not found'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the shell and its no-wave tabs are not mounted', (tester) async {
    final router = localRouter();
    await pump(tester, router);
    // The feed page resolves BlogBloc, which a local-only boot never
    // registers; mounting it would throw on the first frame.
    expect(find.byType(BlogPage), findsNothing);
    expect(find.byType(BottomNavigationBar), findsNothing);
  });

  testWidgets('the library opens from the hub and lists what is on disk', (
    tester,
  ) async {
    await store.create(
      const ArticleDraft(
        title: 'Stored earlier',
        body: 'on disk',
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
    final router = localRouter(initialLocation: RoutePaths.localLibrary);
    await pump(tester, router);
    expect(find.byType(LocalLibraryPage), findsOneWidget);
    expect(find.text('Stored earlier'), findsOneWidget);
  });

  testWidgets('the new-article editor opens with no account', (tester) async {
    final router = localRouter(initialLocation: RoutePaths.newLocalArticle);
    await pump(tester, router);
    expect(find.byType(LocalEditorPage), findsOneWidget);
    expect(find.text('New article'), findsWidgets);

    // Typing reaches the device, not a server: the same write the library
    // test above reads back, done through the route this boot mounts.
    await tester.enterText(find.byType(TextField).first, 'No backend needed');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    final rows = await store.list(query: const ArticleQuery());
    final articles = rows.getOrElse((failure) => throw failure).items;
    expect(articles.map((a) => a.title), contains('No backend needed'));
  });

  testWidgets('an article opens by id and shows what was stored', (
    tester,
  ) async {
    final draft = await store.create(
      const ArticleDraft(
        title: 'Stored by id',
        body: 'read back through the route',
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
    final id = draft.getOrElse((failure) => throw failure).ref.id;
    final router = localRouter(initialLocation: RoutePaths.localEditor(id));
    await pump(tester, router);
    expect(find.byType(LocalEditorPage), findsOneWidget);
    expect(find.text('Stored by id'), findsOneWidget);
  });

  testWidgets('a no-wave page is not guarded but also not reachable', (
    tester,
  ) async {
    // The redirect is disabled in this boot (every protected page reads /me,
    // which has no origin here), so a stale deep link lands on the not-found
    // page with a way home instead of an unusable login form.
    final router = localRouter(initialLocation: RoutePaths.saved);
    await pump(tester, router);
    expect(find.text('Page not found'), findsOneWidget);
  });
}
