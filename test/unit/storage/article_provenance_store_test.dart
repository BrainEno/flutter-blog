import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/sqlite_article_provenance_store.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/local_test_database.dart';

/// The records of copied articles, on a real file.
///
/// `article_provenance` is small, and everything that could go wrong with it is a
/// constraint: one record per device row, one device row per origin article, and
/// no record outliving the row it explains. A unit test with a fake store can
/// check what the code asks for; only SQLite can check what it *allows*, which is
/// why the two keys below are asserted against the database rather than against
/// the Dart that writes to it.
void main() {
  const workspace = 'notion:ds-1';
  const otherWorkspace = 'notion:ds-2';

  ArticleRef ref(String id) =>
      ArticleRef(source: ContentSourceId.notion, id: id);

  ArticleProvenance recordOf({
    required String row,
    required String originId,
    String namespace = workspace,
    int revision = 0,
  }) {
    return ArticleProvenance(
      localArticleId: row,
      origin: ref(originId),
      originNamespace: namespace,
      originTitle: '工作区标题 $originId',
      copiedAt: DateTime.utc(2026, 3, 1, 9),
      originUpdatedAt: DateTime.utc(2026, 3, 1, 8),
      localRevision: revision,
    );
  }

  Future<void> addRow(AppDatabase database, String id) async {
    await SqliteLocalArticleStore(database).create(
      LocalArticle(
        id: id,
        title: '本机 $id',
        body: '正文',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
  }

  test('a launch builds the table with both keys', () async {
    final harness = await LocalTestDatabase.create('provenance-shape');
    final database = await harness.open();

    expect(await harness.hasObject('article_provenance'), isTrue);
    expect(
      await harness.columnNames('article_provenance'),
      containsAll(const [
        'local_article_id',
        'origin_source',
        'origin_id',
        'origin_namespace',
        'origin_title',
        'copied_at',
        'origin_updated_at',
        'local_revision',
      ]),
    );
    // The primary key is a row, so the second rule has to be an index - and an
    // index that was never created is a rule nobody enforces.
    expect(
      await harness.uniqueIndexNames('article_provenance'),
      contains('article_provenance_origin'),
      reason: '一来源一副本要靠唯一索引挡住，不是靠调用方自觉',
    );
    await database.close();
  });

  test('the unique index refuses a second record for one origin', () async {
    final harness = await LocalTestDatabase.create('provenance-unique');
    final database = await harness.open();
    final store = SqliteArticleProvenanceStore(database);
    await addRow(database, 'local:aaaa');
    await addRow(database, 'local:bbbb');
    await store.record(recordOf(row: 'local:aaaa', originId: 'page-1'));

    // Straight DDL, not the store: the store is allowed to resolve a clash by
    // moving the record, and this test is about whether the database would have
    // caught a caller that did not.
    await expectLater(
      database.customStatement(
        'INSERT INTO article_provenance (local_article_id, origin_source, '
        "origin_id, origin_namespace, origin_title, copied_at, "
        'origin_updated_at, local_revision) '
        "VALUES ('local:bbbb', 'notion', 'page-1', 'notion:ds-1', "
        "'', 1, 1, 0)",
      ),
      throwsA(
        predicate<Object>(
          (error) => '$error'.contains('UNIQUE constraint failed'),
        ),
      ),
    );
    await database.close();
  });

  test('re-recording moves the claim and keeps both rows', () async {
    final harness = await LocalTestDatabase.create('provenance-move');
    final database = await harness.open();
    final store = SqliteArticleProvenanceStore(database);
    final library = SqliteLocalArticleStore(database);
    await addRow(database, 'local:aaaa');
    await addRow(database, 'local:bbbb');
    await store.record(recordOf(row: 'local:aaaa', originId: 'page-1'));
    await store.record(recordOf(row: 'local:bbbb', originId: 'page-1'));

    final found = await store.copyRecordOf(
      origin: ref('page-1'),
      originNamespace: workspace,
    );
    expect(found?.localArticleId, 'local:bbbb');
    // One origin, one copy: the older row stops being a copy...
    expect(await store.listForNamespace(workspace), hasLength(1));
    // ...but it is still the reader's article. Nothing about a copy record
    // entitles the app to delete a row the reader can see on screen.
    expect(await library.get('local:aaaa'), isNotNull);
    expect(await library.get('local:bbbb'), isNotNull);
    await database.close();
  });

  test('the same page id in another workspace is another article', () async {
    final harness = await LocalTestDatabase.create('provenance-namespace');
    final database = await harness.open();
    final store = SqliteArticleProvenanceStore(database);
    await addRow(database, 'local:aaaa');
    await addRow(database, 'local:bbbb');
    await store.record(recordOf(row: 'local:aaaa', originId: 'page-1'));
    await store.record(
      recordOf(
        row: 'local:bbbb',
        originId: 'page-1',
        namespace: otherWorkspace,
      ),
    );

    // Both fit, which is the whole reason the namespace is part of the key:
    // every workspace answers on api.notion.com (ADR 0013).
    final first = await store.copyRecordOf(
      origin: ref('page-1'),
      originNamespace: workspace,
    );
    final second = await store.copyRecordOf(
      origin: ref('page-1'),
      originNamespace: otherWorkspace,
    );
    expect(first?.localArticleId, 'local:aaaa');
    expect(second?.localArticleId, 'local:bbbb');
    expect(await store.listForNamespace(workspace), hasLength(1));
    await database.close();
  });

  test('deleting the row deletes the record with it', () async {
    final harness = await LocalTestDatabase.create('provenance-delete');
    final database = await harness.open();
    final store = SqliteArticleProvenanceStore(database);
    final library = SqliteLocalArticleStore(database);
    await addRow(database, 'local:aaaa');
    await store.record(recordOf(row: 'local:aaaa', originId: 'page-1'));

    await library.delete('local:aaaa');

    final stale = await store.copyRecordOf(
      origin: ref('page-1'),
      originNamespace: workspace,
    );
    expect(stale, isNull, reason: '留着它就会说「已经复制过了」，而那篇文章是读者自己删掉的');
    expect(await harness.countRows('article_provenance'), 0);
    await database.close();
  });

  test('a record naming a source this build lacks is left out', () async {
    final harness = await LocalTestDatabase.create('provenance-unknown');
    final database = await harness.open();
    final store = SqliteArticleProvenanceStore(database);
    await addRow(database, 'local:aaaa');
    // Written by hand: a future build may know a source this one does not, and
    // what it leaves behind has to be readable by the build after that.
    await database.customStatement(
      'INSERT INTO article_provenance (local_article_id, origin_source, '
      "origin_id, origin_namespace, origin_title, copied_at, "
      'origin_updated_at, local_revision) '
      "VALUES ('local:aaaa', 'supabase', 'row-9', 'supabase:old', '', 1, 1, 0)",
    );

    expect(await store.listForNamespace('supabase:old'), isEmpty);
    final nowaveRow9 = ArticleRef(source: ContentSourceId.nowave, id: 'row-9');
    expect(
      await store.copyRecordOf(
        origin: nowaveRow9,
        originNamespace: 'supabase:old',
      ),
      isNull,
      reason: '猜成 nowave 会把读者指到一篇不是他复制过的文章',
    );
    await database.close();
  });

  test('a file stamped 24 gains the table and keeps its library', () async {
    final harness = await LocalTestDatabase.create('provenance-v25');
    var database = await harness.open();
    await addRow(database, 'local:cccc');
    await database.close();

    // Restamped rather than re-forged: the step under test is `from < 25`, and a
    // file at 24 carrying today's other tables is exactly what an installed app
    // has. Everything before that step has already run on this file.
    harness.writeRaw((raw) {
      raw.execute('DROP TABLE article_provenance');
      raw.execute('PRAGMA user_version = 24');
    });
    expect(await harness.hasObject('article_provenance'), isFalse);

    database = await harness.open();
    // The current stamp, not today's number: what this case owns is that a file at
    // 24 gains the table, and the ladder has since grown one more step (v26's
    // `authored_at`, which also runs here - `local_articles` is older than both).
    // Pinning `25` would make the file fail every time a version is added, which is
    // the opposite of what the assertion is for.
    expect(await harness.userVersion(), database.schemaVersion);
    expect(await harness.hasObject('article_provenance'), isTrue);
    expect(await harness.countRows('local_articles'), 1);
    expect(
      await SqliteLocalArticleStore(database).get('local:cccc'),
      isNotNull,
      reason: '加表不能动读者的文章',
    );
    expect(
      await SqliteArticleProvenanceStore(database).listForNamespace(workspace),
      isEmpty,
    );
    await database.close();
  });
}
