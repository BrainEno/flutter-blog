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

LocalAutosave _buffer(String articleId, String body) => LocalAutosave(
  articleId: articleId,
  title: 'T',
  body: body,
  baseRevision: 0,
  savedAt: _t0,
);

Future<List<String>> _ids(SqliteLocalArticleStore store) async => [
  for (final article in await store.list()) article.id,
];

void main() {
  late AppDatabase db;
  late SqliteLocalArticleStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(db);
  });

  tearDown(() => db.close());

  test('creates and reads articles with no account or backend', () async {
    final created = await store.create(_new('local:1', title: '一'));
    expect(created.revision, 0);
    expect(await store.get('local:1'), created);
    expect(await store.get('local:missing'), isNull);
    expect(await _ids(store), ['local:1']);
  });

  test('refuses to store an id outside the Local namespace', () {
    expect(() => store.create(_new('my-slug')), throwsArgumentError);
  });

  test('update advances the revision on a match', () async {
    await store.create(_new('local:1'));
    final saved = await store.update(
      _new('local:1', title: 'new'),
      expectedRevision: 0,
    );
    expect(saved.revision, 1);
    final stored = await store.get('local:1');
    expect(stored!.title, 'new');
    expect(stored.revision, 1);
  });

  test('a stale save is a conflict', () async {
    await store.create(_new('local:1', body: 'v0'));
    await store.update(_new('local:1', body: 'A'), expectedRevision: 0);
    await expectLater(
      store.update(_new('local:1', body: 'B'), expectedRevision: 0),
      throwsA(isA<LocalArticleConflictException>()),
    );
    expect((await store.get('local:1'))!.body, 'A');
  });

  test('list is newest first, with id as the stable tie-breaker', () async {
    await store.create(_new('local:b', at: _t0));
    await store.create(_new('local:a', at: _t0));
    await store.create(_new('local:c', at: _t0.add(const Duration(hours: 1))));
    expect(await _ids(store), ['local:c', 'local:a', 'local:b']);
  });

  test('search is case-insensitive over title and body', () async {
    await store.create(_new('local:1', title: 'Flutter Notes', folder: 'tech'));
    await store.create(_new('local:2', body: 'about FLUTTER', folder: 'life'));
    await store.create(_new('local:3', title: 'Cooking', body: 'soup'));
    final hits = await store.list(query: 'flutter');
    expect(hits.map((a) => a.id).toSet(), {'local:1', 'local:2'});
  });

  test('folder filter matches exactly and blank search returns all', () async {
    await store.create(_new('local:1', folder: 'tech'));
    await store.create(_new('local:2', folder: 'life'));
    final tech = await store.list(folder: 'tech');
    expect(tech.map((a) => a.id), ['local:1']);
    expect(await store.list(query: '   '), hasLength(2));
  });

  test('search treats LIKE wildcards as ordinary characters', () async {
    await store.create(_new('local:1', title: '100% sure'));
    await store.create(_new('local:2', title: 'plain'));
    expect((await store.list(query: '%')).map((a) => a.id), ['local:1']);
  });

  test('autosave survives until saved, then is cleared', () async {
    await store.create(_new('local:1', body: 'saved'));
    await store.putAutosave(_buffer('local:1', 'unsaved typing'));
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

  test('autosave is refused for an article that does not exist', () async {
    expect(await store.putAutosave(_buffer('local:ghost', 'typed')), isFalse);
    expect(await store.getAutosave('local:ghost'), isNull);
  });

  test('the new-draft slot holds a buffer with no row to belong to', () async {
    // The one id the row check is skipped for, and the reason it earns that:
    // an article that has never been written has nowhere else to keep its text.
    const slot = LocalArticleIds.newDraftSlot;
    expect(
      await store.getAutosave(slot),
      isNull,
      reason: 'nothing typed yet, so nothing to recover',
    );
    expect(await store.putAutosave(_buffer(slot, 'first characters')), isTrue);
    expect((await store.getAutosave(slot))?.body, 'first characters');
    expect(await store.list(), isEmpty, reason: 'a slot is not an article');
  });

  test('an empty slot write is a delete, not a stored nothing', () async {
    const slot = LocalArticleIds.newDraftSlot;
    await store.putAutosave(_buffer(slot, 'typed then erased'));
    await store.putAutosave(
      LocalAutosave(
        articleId: slot,
        title: '',
        body: '   ',
        baseRevision: 0,
        savedAt: _t0,
      ),
    );
    expect(await store.getAutosave(slot), isNull);

    // The asymmetry is deliberate: an article that does have a row keeps its
    // blank buffer, because for it "the fields are empty" is a difference from
    // what is stored, and a difference is what a buffer records.
    await store.create(_new('local:1', body: 'saved'));
    await store.putAutosave(_buffer('local:1', ''));
    expect((await store.getAutosave('local:1'))?.body, isEmpty);
  });

  test('a create hands the slot over to the row it inserts', () async {
    const slot = LocalArticleIds.newDraftSlot;
    await store.putAutosave(_buffer(slot, 'the draft'));
    await store.create(_new('local:2', body: 'the draft'));
    expect(await store.getAutosave(slot), isNull, reason: 'the row holds it');
  });

  test('a create leaves a slot buffer the row does not hold', () async {
    // Another window kept typing: that text is not in this insert, and dropping
    // it would be the silent loss the two-part fence exists to prevent.
    const slot = LocalArticleIds.newDraftSlot;
    await store.putAutosave(
      LocalAutosave(
        articleId: slot,
        title: 'T',
        body: 'newer than the insert',
        baseRevision: 0,
        savedAt: _t0.add(const Duration(minutes: 5)),
      ),
    );
    await store.create(_new('local:2', body: 'the draft'));
    expect((await store.getAutosave(slot))?.body, 'newer than the insert');
  });

  test('a slot buffer written later survives the handover', () async {
    // Same text, later instant: another window typed the very same thing after
    // this create began. Deleting the slot then would assume that editor's save
    // is in this row too, and it is not. The fence is two conditions and both
    // have to hold, so this pins the half the text match cannot carry.
    const slot = LocalArticleIds.newDraftSlot;
    await store.putAutosave(
      LocalAutosave(
        articleId: slot,
        title: 'T',
        body: '同一句话',
        baseRevision: 0,
        savedAt: _t0.add(const Duration(minutes: 5)),
      ),
    );
    await store.create(_new('local:3', body: '同一句话'));
    expect(
      (await store.getAutosave(slot))?.body,
      '同一句话',
      reason: 'saved_at is after created_at, so nothing may be deleted',
    );
  });

  test('the slot never names a row', () async {
    // `ensureLocalId` accepts it - it is a Local id - so each row write has to
    // say no for itself, or a bug could put an article where a draft lives.
    const slot = LocalArticleIds.newDraftSlot;
    expect(() => store.create(_new(slot)), throwsArgumentError);
    expect(
      () => store.update(_new(slot), expectedRevision: 0),
      throwsArgumentError,
    );
    expect(() => store.delete(slot), throwsArgumentError);
    expect(
      LocalArticleIds.newDraftSlot,
      isNot(matches(r'^local:[0-9a-f]{32}$')),
    );
  });

  test('autosave keeps only the latest buffer per article', () async {
    await store.create(_new('local:1'));
    await store.putAutosave(_buffer('local:1', 'a'));
    await store.putAutosave(_buffer('local:1', 'ab'));
    await store.putAutosave(_buffer('local:1', 'abc'));
    expect((await store.getAutosave('local:1'))!.body, 'abc');
  });

  test('deleting an article also removes its autosave buffer', () async {
    await store.create(_new('local:1'));
    await store.putAutosave(_buffer('local:1', 'x'));
    await store.delete('local:1');
    expect(await store.get('local:1'), isNull);
    expect(await store.getAutosave('local:1'), isNull);
  });

  test('articles and buffers persist across a restart of the file', () async {
    final dir = await Directory.systemTemp.createTemp('local_library_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/belog.sqlite';

    final first = AppDatabase(NativeDatabase(File(path)));
    final firstStore = SqliteLocalArticleStore(first);
    await firstStore.create(_new('local:keep', body: 'kept'));
    expect(
      await firstStore.putAutosave(_buffer('local:keep', 'typed')),
      isTrue,
    );
    await first.close();

    final second = AppDatabase(NativeDatabase(File(path)));
    addTearDown(second.close);
    final reopened = SqliteLocalArticleStore(second);
    expect((await reopened.get('local:keep'))!.body, 'kept');
    expect((await reopened.getAutosave('local:keep'))!.body, 'typed');
  });

  test('a fresh database has the Local tables at the current schema', () async {
    final version = await db.customSelect('PRAGMA user_version').get();
    expect(version.single.read<int>('user_version'), db.schemaVersion);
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

  test('the raw layer sees the columns the store writes', () async {
    final dir = await Directory.systemTemp.createTemp('local_schema_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/s.sqlite';
    final file = AppDatabase(NativeDatabase(File(path)));
    await SqliteLocalArticleStore(file).create(_new('local:1', folder: 'f'));
    await file.close();

    final handle = raw.sqlite3.open(path);
    addTearDown(handle.close);
    final columns = handle
        .select('PRAGMA table_info(local_articles)')
        .map((r) => r['name'] as String)
        .toSet();
    expect(columns, containsAll(['id', 'title', 'body', 'folder', 'revision']));
  });
}
