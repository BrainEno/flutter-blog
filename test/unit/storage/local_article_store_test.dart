import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
// drift and flutter_test both export `isNull` / `isNotNull`; the drift one is a
// query-builder helper, so the matchers win and drift's are hidden.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The local library's storage, against a real SQLite file: what is written is
/// what comes back, in what order, and only as long as the file lives.
void main() {
  late Directory dir;
  late AppDatabase db;
  late SqliteLocalArticleStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-local-');
    db = AppDatabase(NativeDatabase(File('${dir.path}/local.sqlite')));
    store = SqliteLocalArticleStore(db);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  final t0 = DateTime.utc(2026, 1, 1, 9);
  final t1 = DateTime.utc(2026, 1, 1, 10);
  final t2 = DateTime.utc(2026, 1, 1, 11);

  Future<LocalArticle> write(
    String title, {
    String body = '正文',
    List<String> tags = const [],
    required DateTime at,
  }) {
    return store.insert(
      id: LocalArticleId.generate(),
      title: title,
      content: body,
      tags: tags,
      isDraft: true,
      now: at,
    );
  }

  test('an inserted article reads back field for field', () async {
    final written = await write(
      '山中的三日',
      body: '第一天在赶路。',
      tags: const ['游记', '山'],
      at: t1,
    );

    final found = await store.findById(written.id);
    expect(found, isNotNull);
    expect(found!.id, written.id);
    expect(found.title, '山中的三日');
    expect(found.content, '第一天在赶路。');
    expect(found.tags, ['游记', '山']);
    expect(found.isDraft, isTrue);
    expect(found.createdAt, t1);
    expect(found.updatedAt, t1);
    expect(found.revision, 1);
  });

  test('the list is newest first and empty query means everything', () async {
    await write('旧', at: t0);
    await write('新', at: t2);
    await write('中', at: t1);

    final page = await store.page();
    expect(page.map((article) => article.title), ['新', '中', '旧']);
    expect(await store.count(), 3);
    expect(await store.page(limit: 2), hasLength(2));
    expect(await store.page(offset: 2), hasLength(1));
  });

  test('a write bumps the revision and moves the row to the front', () async {
    final first = await write('草稿', body: '一', at: t0);
    expect(first.revision, 1);

    final changed = await store.update(
      id: first.id,
      title: '草稿',
      content: '二',
      tags: const [],
      isDraft: true,
      now: t2,
      expectedRevision: 1,
    );
    expect(changed, isTrue);

    final reread = await store.findById(first.id);
    expect(reread!.content, '二');
    expect(reread.revision, 2);
    expect(reread.updatedAt, t2);
    expect(reread.createdAt, t0, reason: '创建时间不属于修改');
    expect((await store.page()).first.id, first.id);
  });

  test('a save against a superseded revision writes nothing', () async {
    final article = await write('两分支', at: t0);
    await store.update(
      id: article.id,
      title: '两分支',
      content: 'A 分支',
      tags: const [],
      isDraft: true,
      now: t1,
      expectedRevision: 1,
    );

    final rejected = await store.update(
      id: article.id,
      title: '两分支',
      content: 'B 分支',
      tags: const [],
      isDraft: true,
      now: t2,
      expectedRevision: 1,
    );

    expect(rejected, isFalse);
    expect((await store.findById(article.id))!.content, 'A 分支');
  });

  test(
    'an update of a deleted row reports failure instead of recreating it',
    () async {
      final article = await write('待删', at: t0);
      expect(await store.delete(article.id), isTrue);

      final resurrected = await store.update(
        id: article.id,
        title: '待删',
        content: '迟到的自动保存',
        tags: const [],
        isDraft: true,
        now: t1,
        expectedRevision: 1,
      );

      expect(resurrected, isFalse);
      expect(await store.findById(article.id), isNull);
      expect(await store.count(), 0);
    },
  );

  test(
    'search matches title and body, case-folded, with literal wildcards',
    () async {
      await write('Notes on 100% cotton', body: '针织的触感', at: t0);
      await write('Other', body: 'unrelated', at: t1);

      expect(await store.count(query: 'notes'), 1);
      expect(await store.count(query: 'NOTES'), 1);
      expect(await store.count(query: '针织'), 1);
      expect(await store.count(query: '100%'), 1);
      expect(await store.count(query: 'unrelated'), 1);
      // `%` is a LIKE wildcard; typing it must not turn the search into "match
      // everything".
      expect(await store.count(query: '%'), 1);
      expect(await store.count(query: 'nothing here'), 0);
      expect((await store.page(query: 'unrelated')).single.title, 'Other');
      expect(await store.count(), 2);
    },
  );

  test(
    'delete removes the row and reports whether anything was there',
    () async {
      final article = await write('待删', at: t0);
      expect(await store.delete(article.id), isTrue);
      expect(await store.findById(article.id), isNull);
      expect(await store.delete(article.id), isFalse);
      expect(await store.count(), 0);
    },
  );

  test(
    'a local id and a cached server row with the same id stay apart',
    () async {
      // Identity isolation (docs/adr/0002): a no-wave cache row and a local row
      // must not be able to replace each other, whatever strings they hold. The
      // two live in different tables, so even an identical key cannot collide.
      final local = await write('本机文章', body: '本机正文', at: t0);
      await db.customInsert(
        'INSERT INTO blog_cache (backend, id, content_locale, article_id, title, '
        'content, poster_id, image_url, tags, updated_at) '
        "VALUES ('https://api.example.invalid', ?, 'zh-CN', '', '服务端文章', "
        "'服务端正文', 'author', '', '[]', ?)",
        variables: [
          Variable<String>(local.id.value),
          Variable<int>(t1.microsecondsSinceEpoch),
        ],
      );

      expect((await store.findById(local.id))!.title, '本机文章');
      final cached = await db
          .customSelect(
            'SELECT title FROM blog_cache WHERE id = ?',
            variables: [Variable<String>(local.id.value)],
          )
          .getSingle();
      expect(cached.read<String>('title'), '服务端文章');

      await store.delete(local.id);
      expect(await store.count(), 0);
      expect(
        (await db
                .customSelect('SELECT COUNT(*) AS n FROM blog_cache')
                .getSingle())
            .read<int>('n'),
        1,
        reason: '删掉本机文章不得动服务端的缓存行',
      );
    },
  );

  test('the library survives closing and reopening the file', () async {
    final article = await write('重启后', body: '仍在', at: t0);
    await db.close();

    db = AppDatabase(NativeDatabase(File('${dir.path}/local.sqlite')));
    store = SqliteLocalArticleStore(db);

    final reread = await store.findById(article.id);
    expect(reread, isNotNull);
    expect(reread!.title, '重启后');
    expect(reread.content, '仍在');
    expect(reread.revision, 1);
  });
}
