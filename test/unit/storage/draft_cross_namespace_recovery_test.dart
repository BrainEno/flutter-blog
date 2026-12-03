import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_draft_store.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/entities/blog_draft.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The cross-namespace half of ADR 0002: a launch pointing at another backend
/// must not merge rows, and it must not lose the author's text either.
///
/// The boundary in both directions: what the recovery probe may see, and what
/// it may not. They run against the real SQLite store rather than
/// a fake because the whole question is the `backend` column: a fake could not
/// mis-scope a query and would pass whatever this file asked.

const _firstBackend = 'https://first.example.invalid/api-root';
const _secondBackend = 'https://second.example.invalid/api-root';
const _thirdBackend = 'https://third.example.invalid/api-root';
final _revision = ArticleRevision.parse('41')!;

BlogDraft _draft(
  String userId,
  String? blogId,
  String title, {
  int year = 2024,
  List<String>? categoryIds,
  String? summary,
  ArticleRevision? expectedRevision,
}) => BlogDraft(
  userId: userId,
  blogId: blogId,
  title: title,
  content: '$title body',
  tags: const ['test', '草稿'],
  categoryIds: categoryIds,
  summary: summary,
  expectedRevision: expectedRevision,
  updatedAt: DateTime.utc(year),
);

void main() {
  test('another backend draft is invisible to load', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    final there = SqliteBlogDraftStore(db, namespace: _secondBackend);
    await there.save(_draft('alice', 'article', '另一边的正文', year: 2025));

    expect(await here.load('article', userId: 'alice'), isNull);
    final found = await here.newestDraftFromOtherBackend(
      'article',
      userId: 'alice',
    );
    // 一次 `!` 绑定，后面全部走非空局部：既不用 `!` 连打，也不赌 null 提升。
    final foreign = found!;
    expect(foreign.draft.title, '另一边的正文');
    // The prompt has to say where the text came from, so the probe carries the
    // namespace it found it under - and nothing else about that row.
    expect(foreign.backend, _secondBackend);
  });

  test('the probe never crosses account or article', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    final there = SqliteBlogDraftStore(db, namespace: _secondBackend);
    await there.save(_draft('bob', 'article', '别人的草稿'));
    await there.save(_draft('alice', 'other-article', '别的文章'));
    await here.save(_draft('alice', 'article', '本后端的草稿'));

    // A row in this namespace is load()'s business, not the probe's: the two
    // filters are what keeps "isolated" and "unreachable" different states.
    expect(
      await here.newestDraftFromOtherBackend('article', userId: 'alice'),
      isNull,
    );
    expect(await here.load('article', userId: 'alice'), isNotNull);
    // 空着不说的两半在这儿各自钉住：bob 在同一个 blog_id 下确实有一行（下面按
    // bob 的身份问就拿得到），alice 问时却是空的——`user_id` 过滤就是这条路径
    // 上的越权防线。
    expect(
      await here.newestDraftFromOtherBackend('article', userId: 'carol'),
      isNull,
      reason: 'an account id is the only ownership evidence a draft carries',
    );
    // 同账号、另一篇文章：找得到。少一半过滤也能通过上面三条，所以留这条正向
    // 对照——它证明「按文章收敛」不是被账号过滤顺手做掉的。
    final otherArticle = await here.newestDraftFromOtherBackend(
      'other-article',
      userId: 'alice',
    );
    expect(otherArticle?.draft.title, '别的文章');
    // 换成 bob 的身份来问，就能拿到 bob 自己那一行。这不是越权，而是这条路径的
    // 定义：问的人只能看见以他自己账号存下的东西。
    final asBob = await here.newestDraftFromOtherBackend(
      'article',
      userId: 'bob',
    );
    expect(asBob?.draft.title, '别人的草稿');
  });

  test('the newest of several other backends is the one offered', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    final second = SqliteBlogDraftStore(db, namespace: _secondBackend);
    final third = SqliteBlogDraftStore(db, namespace: _thirdBackend);
    await second.save(_draft('alice', 'article', '旧的一份', year: 2023));
    await third.save(_draft('alice', 'article', '最新的一份', year: 2026));

    final found = await here.newestDraftFromOtherBackend(
      'article',
      userId: 'alice',
    );
    expect(found!.draft.title, '最新的一份');
    expect(found.backend, _thirdBackend);
  });

  test('an unattributed legacy draft is never offered', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    // The retired `drafts` table recorded no owner, which is why it has its own
    // documented path (see docs/unclaimed-drafts.md). Recovery stays inside
    // `account_drafts`, where every row has a user_id to check against.
    await db.customStatement(
      'INSERT INTO drafts(blog_id, title, content, tags, updated_at) '
      'VALUES (?, ?, ?, ?, ?)',
      [
        'article',
        '无主草稿',
        '内容',
        jsonEncode(['test']),
        1,
      ],
    );

    expect(await here.hasUnclaimedDrafts(), isTrue);
    expect(
      await here.newestDraftFromOtherBackend('article', userId: 'alice'),
      isNull,
    );
  });

  test('a new article recovers its unsent draft', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final there = SqliteBlogDraftStore(db, namespace: _secondBackend);
    await there.save(_draft('alice', null, '未命名', year: 2025));
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);

    final found = await here.newestDraftFromOtherBackend(null, userId: 'alice');
    expect(found!.draft.blogId, isNull);
    expect(await here.saveIfAbsent(found.draft), isTrue);
    expect((await here.load(null, userId: 'alice'))?.title, '未命名');
  });

  test('the copy carries every field and the write condition', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    final there = SqliteBlogDraftStore(db, namespace: _secondBackend);
    final original = _draft(
      'alice',
      'article',
      '那边写到一半',
      year: 2025,
      categoryIds: const ['cat-1'],
      summary: '',
      expectedRevision: _revision,
    );
    await there.save(original);

    final found = await here.newestDraftFromOtherBackend(
      'article',
      userId: 'alice',
    );
    expect(await here.saveIfAbsent(found!.draft), isTrue);

    final copied = await here.load('article', userId: 'alice');
    expect(copied?.title, '那边写到一半');
    expect(copied?.content, '那边写到一半 body');
    expect(copied?.tags, const ['test', '草稿']);
    expect(copied?.categoryIds, const ['cat-1']);
    // Null and empty are different promises, so a copy that collapsed them
    // would change what the next write asks the server to do.
    expect(copied?.summary, '');
    expect(copied?.expectedRevision, _revision);
    // The copy says when that text was written, not when it was recovered.
    // `toUtc()` is not ceremony: rows keep microseconds since the epoch, and
    // Dart's DateTime equality also compares the UTC flag.
    expect(copied?.updatedAt.toUtc(), DateTime.utc(2025));
    // A row id is this table's business: keeping the foreign one would let a
    // later cleanup aim a DELETE at a row this namespace does not own.
    expect(copied?.id, isNot(original.id));
  });

  test('the copy leaves the original where it was', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    final there = SqliteBlogDraftStore(db, namespace: _secondBackend);
    await there.save(_draft('alice', 'article', '那边那份', year: 2025));

    final found = await here.newestDraftFromOtherBackend(
      'article',
      userId: 'alice',
    );
    expect(await here.saveIfAbsent(found!.draft), isTrue);

    // Recovery is a copy, not a move: the other backend's launch still finds
    // its own draft, so switching back must not find nothing.
    expect((await there.load('article', userId: 'alice'))?.title, '那边那份');
    final rows = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM account_drafts '
          'WHERE user_id = ? AND blog_id IS ?',
          variables: [Variable<String>('alice'), Variable<String>('article')],
        )
        .getSingle();
    expect(rows.read<int>('n'), 2);
    // `saveIfAbsent` assigns the new local row id onto the draft it wrote - the
    // same contract `save` has - so from here the object describes *this*
    // namespace's row, and discarding it is legitimate. What stays impossible
    // is reaching the foreign row through it.
    expect(await here.discardIfUnchanged(found.draft), isTrue);
    expect(await here.load('article', userId: 'alice'), isNull);
    expect((await there.load('article', userId: 'alice'))?.title, '那边那份');
  });

  test('saveIfAbsent refuses an existing draft of this namespace', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final here = SqliteBlogDraftStore(db, namespace: _firstBackend);
    final there = SqliteBlogDraftStore(db, namespace: _secondBackend);
    await there.save(_draft('alice', 'article', '那边那份', year: 2023));
    await here.save(_draft('alice', 'article', '这边正在写', year: 2025));

    final found = await here.newestDraftFromOtherBackend(
      'article',
      userId: 'alice',
    );
    expect(found, isNotNull);
    expect(await here.saveIfAbsent(found!.draft), isFalse);
    expect((await here.load('article', userId: 'alice'))?.title, '这边正在写');
  });
}
