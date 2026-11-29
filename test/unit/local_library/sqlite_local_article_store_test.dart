import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

final _t0 = DateTime.utc(2026, 11, 29, 8);

LocalArticle _new(
  String id, {
  String title = 'T',
  String body = 'B',
  String? folder,
  DateTime? at,
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  folder: folder,
  tags: const ['x'],
  createdAt: at ?? _t0,
  updatedAt: at ?? _t0,
);

void main() {
  late AppDatabase db;
  late SqliteLocalArticleStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(db);
  });

  tearDown(() => db.close());

  test('creates, reads and lists articles with no account or backend', () async {
    final created = await store.create(_new('local:1', title: '一'));
    expect(created.revision, 0);
    expect(await store.get('local:1'), created);
    expect(await store.get('local:missing'), isNull);
    expect((await store.list()).map((a) => a.id), ['local:1']);
  });

  test('refuses to store an id outside the Local namespace', () {
    expect(() => store.create(_new('my-slug')), throwsArgumentError);
  });

  test('update advances the revision when the expected revision matches', () async {
    await store.create(_new('local:1'));
    final saved = await store.update(
      _new('local:1', title: 'new').copyWith(
        updatedAt: _t0.add(const Duration(minutes: 1)),
      ),
      expectedRevision: 0,
    );
    expect(saved.revision, 1);
    final stored = await store.get('local:1');
    expect(stored!.title, 'new');
    expect(stored.revision, 1);
  });

  test('a stale save is a conflict and never overwrites the newer text', () async {
    await store.create(_new('local:1', body: 'v0'));
    await store.update(
      _new('local:1', body: 'from tab A'),
      expectedRevision: 0,
    );

    await expectLater(
      store.update(_new('local:1', body: 'from tab B'), expectedRevision: 0),
      throwsA(isA<LocalArticleConflictException>()),
    );
    expect((await store.get('local:1'))!.body, 'from tab A');
  });

  test('list is newest first, with id as the stable tie-breaker', () async {
    await store.create(_new('local:b', at: _t0));
    await store.create(_new('local:a', at: _t0));
    await store.create(_new('local:c', at: _t0.add(const Duration(hours: 1))));
    expect(
      (await store.list()).map((a) => a.id),
      ['local:c', 'local:a', 'local:b'],
    );
  });

  test('search matches title or body case-insensitively and filters folders',
      () async {
    await store.create(_new('local:1', title: 'Flutter Notes', folder: 'tech'));
    await store.create(_new('local:2', body: 'about FLUTTER', folder: 'life'));
    await store.create(_new('local:3', title: 'Cooking', body: 'soup'));

    expect(
      (await store.list(query: 'flutter')).map((a) => a.id).toSet(),
      {'local:1', 'local:2'},
    );
    expect((await store.list(folder: 'tech')).map((a) => a.id), ['local:1']);
    expect(await store.list(query: '   '), hasLength(3));
  });

  test('search treats LIKE wildcards as ordinary characters', () async {
    await store.create(_new('local:1', title: '100% sure'));
    await store.create(_new('local:2', title: 'plain'));
    expect((await store.list(query: '%')).map((a) => a.id), ['local:1']);
  });

  test('autosave survives until the article is saved, then is cleared',
      () async {
    await store.create(_new('local:1', body: 'saved'));
    await store.putAutosave(
      LocalAutosave(
        articleId: 'local:1',
        title: 'T',
        body: 'unsaved typing',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    final recovered = await store.getAutosave('local:1');
    expect(recovered!.body, 'unsaved typing');
    expect(recovered.baseRevision, 0);

    await store.update(
      _new('local:1', body: 'unsaved typing'),
      expectedRevision: 0,
    );
    await store.clearAutosave('local:1');
    expect(await store.getAutosave('local:1'), isNull);
  });

  test('autosave keeps only the latest buffer per article', () async {
    for (final body in ['a', 'ab', 'abc']) {
      await store.putAutosave(
        LocalAutosave(
          articleId: 'local:1',
          title: 'T',
          body: body,
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
    }
    expect((await store.getAutosave('local:1'))!.body, 'abc');
  });

  test('deleting an article also removes its autosave buffer', () async {
    await store.create(_new('local:1'));
    await store.putAutosave(
      LocalAutosave(
        articleId: 'local:1',
        title: 'T',
        body: 'x',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    await store.delete('local:1');
    expect(await store.get('local:1'), isNull);
    expect(await store.getAutosave('local:1'), isNull);
  });

  test('articles and buffers persist across a restart of the database file',
      () async {
    final dir = await Directory.systemTemp.createTemp('local_library_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/belog.sqlite';

    final first = AppDatabase(NativeDatabase(File(path)));
    await SqliteLocalArticleStore(
      first,
    ).create(_new('local:keep', body: 'kept'));
    await SqliteLocalArticleStore(first).putAutosave(
      LocalAutosave(
        articleId: 'local:keep',
        title: 'T',
        body: 'typed',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    await first.close();

    final second = AppDatabase(NativeDatabase(File(path)));
    addTearDown(second.close);
    final reopened = SqliteLocalArticleStore(second);
    expect((await reopened.get('local:keep'))!.body, 'kept');
    expect((await reopened.getAutosave('local:keep'))!.body, 'typed');
  });

  test('fresh databases are at schema 23 and carry the Local tables', () async {
    final rows = await db.customSelect('PRAGMA user_version').get();
    expect(rows.single.read<int>('user_version'), 23);
    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name IN ('local_articles', 'local_article_autosaves')",
        )
        .get();
    expect(tables.map((r) => r.read<String>('name')).toSet(), {
      'local_articles',
      'local_article_autosaves',
    });
  });

  test('the raw sqlite3 layer sees the same columns the store writes', () async {
    final dir = await Directory.systemTemp.createTemp('local_schema_');
    addTearDown(() => dir.delete(recursive: true));
    final file = AppDatabase(NativeDatabase(File('${dir.path}/s.sqlite')));
    await SqliteLocalArticleStore(file).create(_new('local:1', folder: 'f'));
    await file.close();
    final handle = raw.sqlite3.open('${dir.path}/s.sqlite');
    addTearDown(handle.close);
    final columns = handle
        .select('PRAGMA table_info(local_articles)')
        .map((r) => r['name'] as String)
        .toSet();
    expect(
      columns,
      containsAll(['id', 'title', 'body', 'folder', 'revision']),
    );
  });
}
