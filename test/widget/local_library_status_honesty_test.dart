import 'dart:async';

import 'package:belog/core/config/app_durations.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_page.dart';
import 'package:belog/features/local_library/presentation/local_library_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/local_only_router.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

import '../support/recording_local_importer.dart';
import '../support/recording_local_exporter.dart';
import '../support/settle.dart';

final _zh = lookupAppLocalizations(const Locale('zh'));

final _t0 = DateTime.utc(2026, 11, 29, 8);

const _id = 'local:0123456789abcdef';

/// Family E - what the screen claims versus what the storage did.
///
/// The P0 bar for this library is that the save indicator never says `saved`
/// over a write that failed, and that a refusal the author has to act on
/// (conflict, deleted elsewhere) is shown instead of swallowed. These run the
/// real pages against a scripted repository so each case can put one exact
/// failure in front of the UI and read the words the author would see.
void main() {
  LocalArticle article({
    String title = 'T',
    String body = 'B',
    int revision = 0,
  }) => LocalArticle(
    id: _id,
    title: title,
    body: body,
    createdAt: _t0,
    updatedAt: _t0,
    revision: revision,
  );
  LocalAutosave buffer({
    required String body,
    int baseRevision = 0,
    String title = 'T',
  }) => LocalAutosave(
    articleId: _id,
    title: title,
    body: body,
    baseRevision: baseRevision,
    savedAt: _t0,
  );

  testWidgets('a failed write is reported as a failure, never as saved', (
    tester,
  ) async {
    const broken = Failure(
      'disk full',
      kind: FailureKind.storage,
      code: LocalArticleFailureCodes.storage,
    );
    // 两条写路径都置为失败：已存文章走 commit，新文章第一次落盘走 create。
    // 这条测的是「写盘失败时界面不许说已保存」，与它选中哪条路径无关。
    final repository = _ScriptedRepository()
      ..rows[_id] = article()
      ..commitFailure = broken
      ..createFailure = broken;
    await _pumpEditor(tester, repository: repository, articleId: _id);
    await tester.enterText(find.byType(TextField).at(0), '写到一半');
    await tester.pump();
    await tester.pump(AppDurations.localAutosaveDebounce);
    await settle(tester);
    // 状态与错误说明合成同一个 Text（`状态\n原因`），所以这里只能按包含匹配；
    // 「不许谎报已保存」那条断言仍是精确的。
    expect(find.textContaining(_zh.localEditorStatusFailed), findsOneWidget);
    expect(
      find.textContaining(_zh.localEditorErrorStorage),
      findsOneWidget,
      reason: '只说「尚未保存成功」不够，作者需要知道是哪一类故障',
    );
    expect(
      find.textContaining(_zh.localEditorStatusSaved),
      findsNothing,
      reason: '写入没成功就不能出现「已保存到本设备」',
    );
    // Leaving must cost a decision, not the text silently.
    await tester.tap(find.byTooltip(_zh.actionBack));
    await settle(tester);
    expect(find.text(_zh.localEditorLeaveTitle), findsOneWidget);
    expect(find.text(_zh.localEditorLeaveMessage), findsOneWidget);
    await tester.tap(find.text(_zh.actionCancel));
    await settle(tester);
    expect(find.byType(LocalEditorPage), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
      '写到一半',
      reason: '取消离开之后，编辑器里的字必须还在',
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('a conflict is named, and the next successful save clears it', (
    tester,
  ) async {
    final repository = _ScriptedRepository()
      ..rows[_id] = article(revision: 3)
      ..commitFailure = const Failure(
        'changed elsewhere',
        kind: FailureKind.validation,
        code: LocalArticleFailureCodes.conflict,
      );
    await _pumpEditor(tester, repository: repository, articleId: _id);
    await tester.enterText(find.byType(TextField).at(1), '我这边的修改');
    await tester.pump();
    await tester.pump(AppDurations.localAutosaveDebounce);
    await settle(tester);
    expect(find.textContaining(_zh.localEditorErrorConflict), findsOneWidget);
    expect(repository.commits, 1);
    expect(repository.rows[_id]!.body, 'B', reason: '冲突时行不能被改到一半');
    repository.commitFailure = null;
    await tester.enterText(find.byType(TextField).at(1), '我这边的修改（重试）');
    await tester.pump();
    await tester.pump(AppDurations.localAutosaveDebounce);
    await settle(tester);
    expect(find.textContaining(_zh.localEditorStatusSaved), findsOneWidget);
    expect(repository.rows[_id]!.body, '我这边的修改（重试）');
    expect(
      repository.rows[_id]!.revision,
      4,
      reason: '重试必须基于当前版，而不是把 revision 写回旧值',
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets(
    'an article deleted elsewhere opens as missing, not as an empty draft',
    (tester) async {
      final repository = _ScriptedRepository();
      await _pumpEditor(tester, repository: repository, articleId: _id);
      expect(find.text(_zh.localEditorErrorNotFound), findsOneWidget);
      expect(
        find.byType(TextField),
        findsNothing,
        reason: '空编辑器会被当成一篇新文章，接着就把已删的 id 写回去',
      );
    },
  );

  testWidgets('a buffer from before the close is shown as recovered', (
    tester,
  ) async {
    final repository = _ScriptedRepository()
      ..rows[_id] = article(body: '上次存下的')
      ..buffers[_id] = buffer(body: '没存就断了');
    await _pumpEditor(tester, repository: repository, articleId: _id);
    expect(find.text(_zh.localEditorRecovered), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      '没存就断了',
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets(
    'a buffer that no longer applies is kept and announced, not discarded',
    (tester) async {
      final repository = _ScriptedRepository()
        ..rows[_id] = article(body: '别人后来存的版本', revision: 1)
        ..buffers[_id] = buffer(body: '我这里的旧稿', baseRevision: 0);
      await _pumpEditor(tester, repository: repository, articleId: _id);
      // Two defensible outcomes - overwrite the row, or drop the buffer - and
      // both lose someone's text. The screen has to say a decision is pending.
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        '别人后来存的版本',
      );
      expect(find.textContaining(_zh.localEditorErrorConflict), findsOneWidget);
      expect(
        repository.buffers[_id]?.body,
        '我这里的旧稿',
        reason: '提示之后还要留得住那份文本，否则作者连取回的机会都没有',
      );
    },
  );

  testWidgets('export refuses to call a failed read an empty library', (
    tester,
  ) async {
    final repository = _ScriptedRepository()
      ..rows[_id] = article(title: '还在盘上')
      ..listFailure = const Failure(
        'locked',
        kind: FailureKind.storage,
        code: LocalArticleFailureCodes.storage,
      );
    final exporter = RecordingLocalArticleExporter();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LocalLibraryPage(
          repository: repository,
          exporter: exporter,
          importer: RecordingLocalArticleImporter(cancelled: true),
          markdownImporter: RecordingLocalMarkdownImporter(cancelled: true),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-library-export')));
    await settle(tester);
    // 读失败时列表上方本来就印着同一句话，所以这里只认 snackbar 里那一条。
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(_zh.localLibraryLoadFailed),
      ),
      findsOneWidget,
      reason: '「还没有可导出的文章」在这种情形下是假话：行可能都还在盘上',
    );
    expect(exporter.calls, isEmpty);
    expect(
      find.byKey(const ValueKey('local-export-format-backup')),
      findsNothing,
      reason: '读都读不到，就不该问作者要哪种格式',
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('a delete that fails leaves the article listed and says so', (
    tester,
  ) async {
    final repository = _ScriptedRepository()
      ..rows[_id] = article(title: '留着我')
      ..deleteFailure = const Failure(
        'locked',
        kind: FailureKind.storage,
        code: LocalArticleFailureCodes.storage,
      );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LocalLibraryPage(
          repository: repository,
          exporter: RecordingLocalArticleExporter(),
          importer: RecordingLocalArticleImporter(cancelled: true),
          markdownImporter: RecordingLocalMarkdownImporter(cancelled: true),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('留着我'), findsOneWidget);
    await tester.tap(find.byTooltip(_zh.actionDelete).first);
    await settle(tester);
    await tester.tap(find.text(_zh.actionDelete));
    await settle(tester);
    expect(find.text('留着我'), findsOneWidget, reason: '删不掉就不能从列表里消失');
    expect(find.text(_zh.localLibraryLoadFailed), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 30)));
}

/// Pumps the real Local routes, so the back button, the leave guard and the
/// dialog stack are the ones the author meets - with the scripted repository
/// underneath instead of SQLite.
Future<void> _pumpEditor(
  WidgetTester tester, {
  required LocalArticleRepository repository,
  String? articleId,
}) async {
  final router = createLocalOnlyRouter(
    repository: () => repository,
    exporter: () => RecordingLocalArticleExporter(),
    importer: () => RecordingLocalArticleImporter(cancelled: true),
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
  // `push`'s future completes when the route is popped, so awaiting it here
  // would wait for the test to leave the page - which is what comes next.
  unawaited(
    router.push<void>(
      articleId == null
          ? RoutePaths.localNew
          : RoutePaths.localArticle(articleId),
    ),
  );
  await settle(tester);
}

/// A Local repository that does exactly what the case under test asks, and
/// nothing else: no SQLite, so a failure can be placed on one method while the
/// rest of the flow stays real.
class _ScriptedRepository implements LocalArticleRepository {
  final Map<String, LocalArticle> rows = {};
  final Map<String, LocalAutosave> buffers = {};
  Failure? commitFailure;
  Failure? createFailure;
  Failure? deleteFailure;
  Failure? listFailure;
  int commits = 0;
  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) async {
    // Filtering is the store's job and is tested there; the UI only needs a
    // list to render, so an unused parameter is not re-implemented here.
    final listError = listFailure;
    if (listError != null) return left(listError);
    return right(rows.values.toList());
  }

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) async =>
      right(rows[id]);
  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async {
    final failure = createFailure;
    if (failure != null) return left(failure);
    rows[article.id] = article;
    return right(article);
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    commits++;
    final failure = commitFailure;
    if (failure != null) return left(failure);
    final stored = rows[article.id];
    if (stored == null) {
      return left(
        const Failure(
          'gone',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.notFound,
        ),
      );
    }
    if (stored.revision != expectedRevision) {
      return left(
        const Failure(
          'moved',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.conflict,
        ),
      );
    }
    final saved = article.copyWith(revision: expectedRevision + 1);
    rows[article.id] = saved;
    // 这个 fake 只建模 UI 会观察到的部分：内容一致才清。有界清除的时间判据属
    // 于真存储，由存储层与 `test/concurrency/` 的用例负责。
    final buffer = buffers[article.id];
    if (buffer != null &&
        buffer.title == article.title &&
        buffer.body == article.body) {
      buffers.remove(article.id);
    }
    return right(saved);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async {
    if (!rows.containsKey(autosave.articleId)) return right(null);
    buffers[autosave.articleId] = autosave;
    return right(null);
  }

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) async =>
      right(buffers[id]);
  @override
  Future<Either<Failure, void>> delete(String id) async {
    final failure = deleteFailure;
    if (failure != null) return left(failure);
    rows.remove(id);
    buffers.remove(id);
    return right(null);
  }
}
