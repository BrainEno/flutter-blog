import 'dart:io';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/local/local_article_files.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_publisher.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:belog/features/blog/presentation/pages/local_library_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';

/// The device library as a reader meets it: no account, a list, a search, and
/// a delete that asks first (acceptance criterion A, and the confirmation rule
/// from the brief).
void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore store;
  late LocalLibraryCubit cubit;
  late GoRouter router;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(database, idGenerator: () => 'a-1');
    cubit = LocalLibraryCubit(
      store: store,
      files: LocalArticleFiles(
        store: store,
        share: (_, _) async {},
        documentsDirectory: () async => Directory.systemTemp,
      ),
      publisher: ArticlePublisher(
        sources: ArticleSourceManager(
          database: database,
          sources: {ArticleSourceId.local: _LocalOnly(store)},
        ),
        localStore: store,
      ),
    );
    router = GoRouter(
      initialLocation: '/local',
      routes: [
        GoRoute(
          path: '/local',
          builder: (context, state) => BlocProvider.value(
            value: cubit,
            child: const LocalLibraryPage(),
          ),
          routes: [
            GoRoute(
              path: 'new',
              builder: (context, state) => const Text('editor:new'),
            ),
            GoRoute(
              path: ':id',
              builder: (context, state) =>
                  Text('editor:${state.pathParameters['id']}'),
            ),
          ],
        ),
      ],
    );
  });

  tearDown(() async {
    router.dispose();
    await cubit.close();
    await database.close();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> seed() async {
    await store.create(
      const ArticleDraft(
        title: 'On the phone',
        body: 'Written offline.',
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
  }

  testWidgets('an empty device library invites a first article, no sign-in', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('On this device'), findsWidgets);
    expect(find.textContaining('Nothing here yet'), findsOneWidget);
    expect(find.text('New article'), findsWidgets);
    // Nothing on this page asks for an account.
    expect(find.textContaining('Sign in'), findsNothing);
  });

  testWidgets('a stored article is listed and opens the editor', (
    tester,
  ) async {
    await seed();
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(find.text('On the phone'), findsOneWidget);

    await tester.tap(find.text('On the phone'));
    await tester.pumpAndSettle();
    expect(find.text('editor:a-1'), findsOneWidget);
  });

  testWidgets('deleting asks for confirmation before removing anything', (
    tester,
  ) async {
    await seed();
    await tester.pumpWidget(const SizedBox());
    await pump(tester);

    await tester.tap(find.byType(PopupMenuButton<dynamic>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('will be removed from this device'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('On the phone'), findsOneWidget);
    expect((await store.read('a-1')).isRight(), isTrue);
  });

  testWidgets('search narrows the list by body text', (tester) async {
    await seed();
    await store.create(
      const ArticleDraft(
        title: 'Another one',
        body: 'Different words here.',
        contentFormat: ArticleContentFormat.markdown,
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await pump(tester);

    await tester.enterText(find.byType(TextField).first, 'offline');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('On the phone'), findsOneWidget);
    expect(find.text('Another one'), findsNothing);
  });
}

/// The device source, over the real store.
class _LocalOnly implements ArticleSource {
  _LocalOnly(this.store);

  final SqliteLocalArticleStore store;

  @override
  ArticleSourceId get id => ArticleSourceId.local;

  @override
  ArticleSourceCapabilities get capabilities => ArticleSourceCapabilities.local;

  @override
  Future<ArticleSourceStatus> status() async => const ArticleSourceStatus(
    source: ArticleSourceId.local,
    availability: ArticleSourceAvailability.ready,
    capabilities: ArticleSourceCapabilities.local,
  );

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) =>
      store.list(query: query);

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) => store.read(ref.id);

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) =>
      store.create(draft);

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) =>
      store.save(id: update.ref.id, draft: update.draft);

  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) => store.delete(ref.id);

  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) => store.read(ref.id);
}
