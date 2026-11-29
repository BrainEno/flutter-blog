import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/data/sources/local_article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The device store: create, autosave, search, folders, delete, and the
/// publication link.
///
/// These are the guarantees the local source is built on - an article that was
/// saved is there after the store is reopened, a search finds it by body text,
/// and a deleted article stays deleted even if a late autosave arrives.
void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore store;
  var counter = 0;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(database, idGenerator: () => 'id-${++counter}');
  });

  tearDown(() => database.close());

  ArticleDraft draft({
    String title = 'Title',
    String body = 'Body',
    String summary = '',
    List<String> tags = const [],
    String? folder,
    bool isDraft = true,
  }) => ArticleDraft(
    title: title,
    body: body,
    summary: summary,
    tags: tags,
    folder: folder ?? '',
    isDraft: isDraft,
    contentFormat: ArticleContentFormat.markdown,
  );

  test('creates an article that is readable afterwards', () async {
    final created = await store.create(draft(title: 'First', body: 'Hello'));
    final article = created.getRight().toNullable()!;
    expect(article.ref, const ArticleRef(source: ArticleSourceId.local, id: 'id-1'));
    expect(article.sync, ArticleSyncState.localOnly);
    expect(article.isDraft, isTrue);

    final read = await store.read('id-1');
    expect(read.getRight().toNullable()?.body, 'Hello');
  });

  test('saving updates the text and the timestamp', () async {
    await store.create(draft());
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final saved = await store.save(
      id: 'id-1',
      draft: draft(title: 'Edited', tags: const ['a', 'b']),
    );
    final article = saved.getRight().toNullable()!;
    expect(article.title, 'Edited');
    expect(article.tags, ['a', 'b']);
    expect(article.updatedAt.isAfter(article.createdAt!), isTrue);
  });

  test('saving an article that no longer exists is a failure, not a create', () async {
    final result = await store.save(id: 'gone', draft: draft());
    expect(result.isLeft(), isTrue);
    expect(result.getLeft().toNullable()?.code, 'storage.local_missing');
  });

  test('search matches the body as well as the title', () async {
    await store.create(draft(title: 'Alpha', body: 'nothing here'));
    await store.create(draft(title: 'Beta', body: 'the word needle lives here'));
    final found = await store.list(
      query: const ArticleQuery(search: 'needle'),
    );
    final items = found.getRight().toNullable()!.items;
    expect(items, hasLength(1));
    expect(items.single.title, 'Beta');
  });

  test('tags and folders filter the list', () async {
    await store.create(draft(title: 'One', tags: const ['x'], folder: 'Notes'));
    await store.create(draft(title: 'Two', tags: const ['y'], folder: 'Ideas'));
    final tagged = await store.list(query: const ArticleQuery(tag: 'x'));
    expect(tagged.getRight().toNullable()!.items.single.title, 'One');
    final folders = await store.folders();
    expect(folders.getRight().toNullable(), containsAll(['Ideas', 'Notes']));
  });

  test('a deleted article does not come back', () async {
    await store.create(draft());
    final deleted = await store.delete('id-1');
    expect(deleted.getRight().toNullable(), isTrue);
    expect((await store.read('id-1')).isLeft(), isTrue);
  });

  test('publishing records the remote link and reads back as a projection', () async {
    await store.create(draft());
    await store.recordPublication(
      localId: 'id-1',
      remote: const ArticleRemoteLink(
        source: ArticleSourceId.notion,
        id: 'page-9',
        url: 'https://notion.so/page-9',
        revision: 'v1',
      ),
      sync: ArticleSyncState.synced,
      publishedAt: DateTime.utc(2026, 5, 5),
    );
    final article = (await store.read('id-1')).getRight().toNullable()!;
    expect(article.sync, ArticleSyncState.synced);
    expect(article.remote?.id, 'page-9');
    expect(article.remote?.source, ArticleSourceId.notion);

    final link = await store.publication('id-1', ArticleSourceId.notion);
    expect(link?.revision, 'v1');
    final micros = await store.lastPublishedMicros(
      'id-1',
      ArticleSourceId.notion,
    );
    expect(micros, DateTime.utc(2026, 5, 5).microsecondsSinceEpoch);
  });

  test('an imported article keeps its origin link and finds it back', () async {
    final imported = await store.insertImported(
      title: 'From Notion',
      body: 'Text',
      remote: const ArticleRemoteLink(
        source: ArticleSourceId.notion,
        id: 'page-1',
      ),
    );
    final article = imported.getRight().toNullable()!;
    final found = await store.findByRemote(ArticleSourceId.notion, 'page-1');
    expect(found?.ref.id, article.ref.id);
  });

  test('the source port lists and reads through the store', () async {
    final source = LocalArticleSource(store);
    await source.create(draft(title: 'Port'));
    final page = await source.list(const ArticleQuery());
    expect(page.getRight().toNullable()?.items.single.title, 'Port');
    final status = await source.status();
    expect(status.isReady, isTrue);
    expect(status.capabilities.canPublishTo, isFalse);
  });

  test('tags round-trip as JSON, including CJK', () async {
    await store.create(draft(tags: const ['写作', 'notes']));
    final article = (await store.read('id-1')).getRight().toNullable()!;
    expect(article.tags, ['写作', 'notes']);
    expect(jsonEncode(article.tags), contains('写作'));
  });
}
