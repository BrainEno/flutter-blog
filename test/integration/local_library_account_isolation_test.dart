import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/storage/backend_key.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/presentation/local_editor_cubit.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import '../support/local_test_database.dart';

/// Family D - the Local library against accounts and sessions.
///
/// The library belongs to the device, not to whoever is signed in; that is the
/// decision recorded in `docs/adr/`, and these tests hold the line on both
/// halves of it: signing out or switching accounts must not hide or delete a
/// local article, and the local path must not reach for session state it does
/// not need. The no-wave cache is used as the counter-example in the same
/// database, so a test cannot pass because *everything* ignored the account.
///
/// What is not tested here, because it cannot be: an on-device account switch
/// while a save is in flight on a real device, and the OS-level wipe a user can
/// trigger from Settings.
void main() {
  final t0 = DateTime.utc(2026, 11, 29, 8);
  User user(String id) =>
      User(id: id, email: '$id@invalid', name: id, updatedAt: t0);
  LocalArticle article(String id, {String title = 'T'}) => LocalArticle(
    id: id,
    title: title,
    body: '正文',
    createdAt: t0,
    updatedAt: t0,
  );
  Future<void> cacheRowFor(
    AppDatabase db, {
    required String apiOrigin,
    required String id,
  }) => db.upsertBlogRow(
    id: id,
    contentLocale: 'zh-CN',
    backend: backendKeyOf(Uri.parse(apiOrigin)),
    title: '远端文章',
    content: '正文',
    posterId: 'poster',
    imageUrl: '',
    tags: const [],
    updatedAt: t0,
  );
  Future<List<String>> cacheIds(
    AppDatabase db, {
    required String apiOrigin,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT id FROM blog_cache WHERE backend = ?',
          variables: [Variable<String>(backendKeyOf(Uri.parse(apiOrigin)))],
        )
        .get();
    return rows.map((row) => row.read<String>('id')).toList();
  }

  Future<List<String>> localIds(SqliteLocalArticleStore store) async => [
    for (final a in await store.list()) a.id,
  ];

  test('清掉账号作用域的缓存，一篇本地文章都不会少', () async {
    final harness = await LocalTestDatabase.create('isolation-cleanup');
    final db = await harness.open();
    final store = SqliteLocalArticleStore(db);
    await store.create(article('local:one', title: '我的随笔'));
    await store.create(article('local:two', title: '读书批注'));
    await cacheRowFor(db, apiOrigin: 'https://a.invalid', id: 'remote-1');
    // What leaving an account means for this database today: the scoped rows
    // go, the unscoped ones stay. If a future change "makes the local library
    // consistent" by adding a scope column, this test is where it fails.
    await db.deleteBlogCacheRow(
      'remote-1',
      backend: backendKeyOf(Uri.parse('https://a.invalid')),
    );
    expect(await cacheIds(db, apiOrigin: 'https://a.invalid'), isEmpty);
    expect(
      await localIds(store),
      unorderedEquals(<String>['local:one', 'local:two']),
    );
    expect((await store.get('local:one'))!.title, '我的随笔');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('换到另一个账号：读到同一批文章，也写进同一批文章', () async {
    final harness = await LocalTestDatabase.create('isolation-switch');
    var db = await harness.open();
    await SqliteLocalArticleStore(db).create(article('local:a', title: 'A 写的'));
    await harness.closeAll();
    // 新账号 = 新会话 = 新的数据库句柄，设备库还是同一个文件。
    db = await harness.open();
    final second = SqliteLocalArticleStore(db);
    expect(await localIds(second), ['local:a'], reason: '只有一篇，顺序无歧义');
    await second.create(article('local:b', title: 'B 写的'));
    await harness.closeAll();
    db = await harness.open();
    expect(
      await localIds(SqliteLocalArticleStore(db)),
      containsAll(<String>['local:a', 'local:b']),
      reason: '本地库是设备的，不因登录者不同而分裂成两份',
    );
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('会话状态变化不打断正在进行的本地保存', () async {
    final harness = await LocalTestDatabase.create('isolation-session');
    final db = await harness.open();
    final repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
    final session = AppUserCubit();
    addTearDown(session.close);
    final cubit = LocalEditorCubit(
      repository: repository,
      articleId: null,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(cubit.close);
    await cubit.load();
    // 登录 → 登出 → 换人：本地写路径没有一处需要问它，所以这三步都不该
    // 影响落库；`identityRevision` 确实在动，说明不是「会话没变」才通过。
    var revisions = 0;
    session.identityRevision.addListener(() => revisions++);
    cubit.edit(title: '正在写', body: '登录状态在中间变了');
    session.updateUser(user('user-a'));
    session.updateUser(null);
    session.updateUser(user('user-b'));
    expect(await cubit.flush(), isTrue, reason: '会话变了不是本地写入失败的理由');
    expect(cubit.state.status, LocalSaveStatus.saved);
    expect(cubit.state.error, isNull);
    expect(revisions, 3);
    final stored = await SqliteLocalArticleStore(db).list();
    expect(stored.map((a) => a.title), ['正在写']);
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('换账号不吞掉没写完的新稿，也不替它建篇', () async {
    // The slot is device state, exactly like the rows beside it (ADR 0002):
    // signing in as somebody else must neither hide the draft nor promote it.
    final harness = await LocalTestDatabase.create('isolation-new-draft');
    var db = await harness.open();
    await SqliteLocalArticleStore(db).putAutosave(
      LocalAutosave(
        articleId: LocalArticleIds.newDraftSlot,
        title: '谁登录都要接着写',
        body: '账号换了，字还是那些字',
        baseRevision: 0,
        savedAt: t0,
      ),
    );
    await harness.closeAll();

    db = await harness.open();
    final reopened = SqliteLocalArticleStore(db);
    final repository = LocalArticleRepositoryImpl(reopened);
    final session = AppUserCubit();
    addTearDown(session.close);
    final cubit = LocalEditorCubit(
      repository: repository,
      articleId: null,
      debounce: const Duration(hours: 1),
      now: () => t0,
    );
    addTearDown(() => cubit.isClosed ? null : cubit.close());

    session.updateUser(user('a'));
    await cubit.load();
    expect(cubit.state.recovered, isTrue);
    expect(cubit.state.title, '谁登录都要接着写');
    session.updateUser(user('b'));
    session.updateUser(null);

    expect(await cubit.flush(), isTrue);
    expect(await reopened.list(), isEmpty, reason: '读回来不是决定要有一篇');
    expect(
      (await reopened.getAutosave(LocalArticleIds.newDraftSlot))?.body,
      '账号换了，字还是那些字',
    );
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('旧会话里留下的异步写落到设备库，而不是某个账号的私有区', () async {
    final harness = await LocalTestDatabase.create('isolation-late-write');
    var db = await harness.open();
    final store = SqliteLocalArticleStore(db);
    await store.create(article('local:late', title: '切换前起的头'));
    // 一个「属于上一个账号那段时间」的编辑器实例，在切换之后才把缓冲区落盘。
    await store.putAutosave(
      LocalAutosave(
        articleId: 'local:late',
        title: '切换前起的头',
        body: '迟到的补充段落',
        baseRevision: 0,
        savedAt: t0,
      ),
    );
    await harness.closeAll();
    db = await harness.open();
    final next = SqliteLocalArticleStore(db);
    final buffer = await next.getAutosave('local:late');
    expect(buffer?.body, '迟到的补充段落', reason: '缓冲区没有账号维度：它是设备上的未存文本，不是别人的数据');
    expect((await next.get('local:late'))!.body, '正文');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('另一个来源的 id 读不到本地行', () async {
    final harness = await LocalTestDatabase.create('isolation-namespace');
    final db = await harness.open();
    final store = SqliteLocalArticleStore(db);
    await store.create(article('local:not-shared', title: '只在这里'));
    await cacheRowFor(
      db,
      apiOrigin: 'https://a.invalid',
      id: 'local:not-shared',
    );
    // 前缀是这道墙：外部 id 既写不进来，也不会撞开本地行。
    expect(await store.get('local:not-shared'), isNotNull);
    expect(await store.get('not-shared'), isNull);
    expect(await store.getAutosave('not-shared'), isNull);
    expect(await cacheIds(db, apiOrigin: 'https://a.invalid'), [
      'local:not-shared',
    ], reason: '缓存那边的同名字符串与本地行毫无关系，各自独立');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('登出与登录之间，本地库的可见集合不变', () async {
    final harness = await LocalTestDatabase.create('isolation-visibility');
    final db = await harness.open();
    final repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
    for (var i = 0; i < 5; i++) {
      await repository.create(article('local:$i', title: '第 $i 篇'));
    }
    final session = AppUserCubit();
    addTearDown(session.close);
    final signedOut = await localIds(SqliteLocalArticleStore(db));
    session.updateUser(user('user-a'));
    final signedIn = await localIds(SqliteLocalArticleStore(db));
    session.updateUser(null);
    final afterSignOut = await localIds(SqliteLocalArticleStore(db));
    expect(signedIn, signedOut);
    expect(afterSignOut, signedOut);
    expect(signedOut, hasLength(5));
  }, timeout: const Timeout(Duration(seconds: 20)));
}
