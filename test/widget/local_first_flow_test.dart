import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/repositories/local_article_repository_impl.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:belog/features/blog/presentation/pages/local_article_editor_page.dart';
import 'package:belog/features/blog/presentation/pages/local_library_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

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

/// The local-first chain, end to end: library → editor → storage → back → list
/// → reopen, with no session, no connectivity check and no router in the tree.
///
/// The widget tree deliberately has nothing to log into: there is no `AuthBloc`
/// and no `AppUserCubit` above these pages, which is how "a signed-out reader
/// can write" is shown rather than claimed. The store is a real SQLite file in
/// a temp directory, so what the pages show is what was written to disk.
void main() {
  late Directory dir;
  late File file;
  late AppDatabase db;
  late LocalArticleRepository repository;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-flow-');
    file = File('${dir.path}/flow.sqlite');
    db = AppDatabase(NativeDatabase(file));
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  /// Reopens the same file the way a relaunch does: a new database handle over
  /// the same bytes, and a new container.
  void restartAsFreshInstall() {
    db = AppDatabase(NativeDatabase(file));
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
  }

  Widget library({
    void Function(LocalArticleId id)? onOpen,
    VoidCallback? onCreate,
  }) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: const [Locale('zh'), Locale('en')],
      home: Builder(
        builder: (hostContext) => BlocProvider<LocalLibraryCubit>(
          create: (_) => LocalLibraryCubit(repository),
          child: LocalLibraryPage(
            onCreate:
                onCreate ??
                () => Navigator.of(hostContext).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BlocProvider<LocalLibraryCubit>(
                      create: (_) => LocalLibraryCubit(repository),
                      child: LocalArticleEditorPage(
                        repository: repository,
                        onExit: (changed) {
                          final navigator = Navigator.of(hostContext);
                          if (navigator.canPop()) navigator.pop(changed);
                        },
                      ),
                    ),
                  ),
                ),
            onOpen:
                onOpen ??
                (id) => Navigator.of(hostContext).push(
                  MaterialPageRoute<void>(
                    builder: (_) => LocalArticleEditorPage(
                      repository: repository,
                      articleId: id.value,
                      onExit: (changed) {
                        final navigator = Navigator.of(hostContext);
                        if (navigator.canPop()) navigator.pop(changed);
                      },
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
  }

  Future<void> openLibrary(WidgetTester tester) async {
    await tester.pumpWidget(library());
    await settle(tester);
  }

  testWidgets('a signed-out device opens the library and sees it is empty', (
    tester,
  ) async {
    await openLibrary(tester);

    expect(
      find.text(
        AppLocalizations.of(
          tester.element(find.byType(Scaffold)),
        ).localLibraryEmpty,
      ),
      findsOneWidget,
    );
    // The chain needs no authentication anywhere: neither the page nor its
    // bloc reached for a session, and none exists to reach for.
    expect(find.byIcon(Icons.add), findsOneWidget);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('creating, typing, leaving and reopening keeps the text', (
    tester,
  ) async {
    await openLibrary(tester);
    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)));

    await tester.tap(find.byIcon(Icons.add));
    await settle(tester);
    expect(find.byKey(const Key('local-editor-title')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('local-editor-title')),
      '山中的三日',
    );
    final body = find.descendant(
      of: find.byKey(const Key('local-editor-body')),
      matching: find.byType(TextField),
    );
    await tester.enterText(body, '第一天在赶路，第二天在下雨。');
    // The editor's own pause, then the write lands.
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(
      find.text(l10n.autoSaveSaved),
      findsOneWidget,
      reason: '自动保存的状态必须写在屏幕上',
    );

    await tester.pageBack();
    await settle(tester);
    expect(find.text('山中的三日'), findsOneWidget);

    await tester.tap(find.text('山中的三日'));
    await settle(tester);
    expect(
      find.text('第一天在赶路，第二天在下雨。'),
      findsOneWidget,
      reason: '再次打开要接着上次写，而不是重新开始',
    );
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('the article is still there after the app restarts', (
    tester,
  ) async {
    await openLibrary(tester);
    await tester.tap(find.byIcon(Icons.add));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('local-editor-title')), '重启之后');
    await tester.enterText(
      find.byKey(const Key('local-editor-tags')),
      '随笔， 山, 随笔',
    );
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump(const Duration(milliseconds: 60));
    await settle(tester);
    final stored = (await repository.list().value)!.single;
    expect(stored.title, '重启之后');
    expect(stored.tags, ['随笔', '山'], reason: '重复与空白标签应折叠');

    // A new database handle over the same file: what a relaunch does.
    await db.close();
    restartAsFreshInstall();
    await openLibrary(tester);

    expect(find.text('重启之后'), findsOneWidget);
    expect((await repository.read(stored.id).value)?.content, isNotNull);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('search filters the list, and clearing it shows everything', (
    tester,
  ) async {
    await repository.save(
      const LocalArticleEdit(title: '读书笔记', content: '论散文'),
    );
    await repository.save(const LocalArticleEdit(title: '食谱', content: '汤'));
    await openLibrary(tester);
    expect(find.text('读书笔记'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('local-library-search')), '散文');
    await tester.pump(const Duration(milliseconds: 320));
    await settle(tester);

    expect(find.text('读书笔记'), findsOneWidget);
    expect(find.text('食谱'), findsNothing);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump(const Duration(milliseconds: 320));
    await settle(tester);

    expect(find.text('食谱'), findsOneWidget);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('deleting asks first, and only then removes', (tester) async {
    await repository.save(const LocalArticleEdit(title: '待删', content: '正文'));
    await openLibrary(tester);
    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)));

    await tester.longPress(find.text('待删'));
    await settle(tester);
    expect(find.text(l10n.localLibraryDeleteTitle), findsOneWidget);

    await tester.tap(find.text(l10n.actionCancel));
    await settle(tester);
    expect(await repository.count().value, 1, reason: '取消不得删掉文章');

    await tester.longPress(find.text('待删'));
    await settle(tester);
    await tester.tap(find.text(l10n.actionDelete));
    await settle(tester);

    expect(await repository.count().value, 0);
    expect(find.text('待删'), findsNothing);
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  testWidgets('an article deleted elsewhere is not written back by the editor', (
    tester,
  ) async {
    final created = (await repository.save(
      const LocalArticleEdit(title: '别处删了', content: '正在改'),
    )).value!;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('zh'), Locale('en')],
        home: LocalArticleEditorPage(
          repository: repository,
          articleId: created.id.value,
          onExit: (_) {},
        ),
      ),
    );
    await settle(tester);
    expect(find.text('正在改'), findsOneWidget);

    // The row goes away underneath the open editor - another device, a cleanup,
    // the library. The next save must be refused, and the screen must say so.
    expect(await repository.delete(created.id).value, true);
    await tester.enterText(
      find.byKey(const Key('local-editor-title')),
      '别处删了，又改了一下',
    );
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)));
    expect(find.text(l10n.autoSaveFailed), findsOneWidget);
    expect(find.text(l10n.localEditorRefused), findsOneWidget);
    expect(await repository.count().value, 0, reason: '删掉的文章不得自己长回来');
  },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
