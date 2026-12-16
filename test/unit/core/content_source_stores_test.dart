import 'dart:convert';

import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_target_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The two stores that carry a source's configuration across launches.
///
/// They are kept apart on purpose, and the tests below are what hold them
/// apart:
///
/// * the **active target** is a preference - a name and an identity, no
///   credential - so it lives in the app's own metadata table;
/// * the **data source id** is a table id, not a secret either, so it lives
///   there too;
/// * the **token** is a credential, and it lives in the platform's secure
///   storage instead. Neither of these two stores ever sees it.
///
/// A reader who copies this app's database off the device gets a table id
/// and a name - and no key.
void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() => database.close());

  group('ContentSourceTargetStore', () {
    test('nothing stored means nothing to restore', () async {
      final store = ContentSourceTargetStore(database);

      expect(await store.read(), isNull);
    });

    test('a target survives a round trip', () async {
      final store = ContentSourceTargetStore(database);
      final target = ContentSourceTarget.notion('ds-1');

      await store.write(target);

      expect(await store.read(), target);
    });

    test('the stored name carries no credential', () async {
      final store = ContentSourceTargetStore(database);
      await store.write(ContentSourceTarget.notion('ds-1'));

      final raw = await database.readMetadata(
        ContentSourceTargetStore.storageKey,
      );

      expect(raw, 'notion:ds-1');
      expect(raw, isNot(contains('secret')));
    });

    test('a name that means nothing is not restored', () async {
      // A build that carried a source this one does not wrote that name.
      // The launch then starts on the source it was built for, which is a
      // working app rather than a crash.
      await database.writeMetadata(ContentSourceTargetStore.storageKey, 'nope');
      final store = ContentSourceTargetStore(database);

      expect(await store.read(), isNull);
    });

    test('a target can be forgotten', () async {
      final store = ContentSourceTargetStore(database);
      await store.write(ContentSourceTarget.notion('ds-1'));

      await store.clear();

      expect(await store.read(), isNull);
    });
  });

  group('NotionSourceSettings', () {
    test('nothing configured means nothing to read', () async {
      final settings = NotionSourceSettings(database);

      expect(await settings.readDataSourceId(), isNull);
    });

    test('the data source id survives a round trip', () async {
      final settings = NotionSourceSettings(database);

      await settings.writeDataSourceId('ds-1');

      expect(await settings.readDataSourceId(), 'ds-1');
    });

    test('a blank id counts as none', () async {
      // It is what a half-typed paste leaves behind, and a target built from
      // it would name nothing.
      final settings = NotionSourceSettings(database);
      await settings.writeDataSourceId('   ');

      expect(await settings.readDataSourceId(), isNull);
    });

    test('the id is filed as it is, without a prefix', () async {
      // The namespace the rows are filed under is `notion:<id>`; the setting
      // is the id itself, so the two derivations cannot disagree.
      final settings = NotionSourceSettings(database);
      await settings.writeDataSourceId('ds-1');

      final raw = await database.readMetadata(
        NotionSourceSettings.dataSourceIdKey,
      );

      expect(raw, 'ds-1');
      expect(notionNamespaceFor(raw!), 'notion:ds-1');
    });

    test('the data source can be forgotten', () async {
      final settings = NotionSourceSettings(database);
      await settings.writeDataSourceId('ds-1');

      await settings.clearDataSourceId();

      expect(await settings.readDataSourceId(), isNull);
    });

    test('an unconfigured map reads back as nothing chosen', () async {
      final settings = NotionSourceSettings(database);

      expect(await settings.readPropertyMap(), isEmpty);
    });

    test('the column names survive a round trip', () async {
      final settings = NotionSourceSettings(database);

      await settings.writePropertyMap({'date': 'Date', 'summary': 'Excerpt'});

      expect(await settings.readPropertyMap(), {
        'date': 'Date',
        'summary': 'Excerpt',
      });
    });

    test('an emptied field stays emptied, instead of falling back', () async {
      // The distinction the settings screen depends on: clearing Summary has
      // to mean "stop reading it". A store that dropped blank values would
      // hand the field its default name back on the next launch, which is a
      // change the reader made and nobody recorded.
      final settings = NotionSourceSettings(database);

      await settings.writePropertyMap({'date': 'Date', 'summary': ''});

      final read = await settings.readPropertyMap();
      expect(read['summary'], '');
      expect(read.containsKey('summary'), isTrue);
    });

    test('one configuration is stored as one string', () async {
      // Keys are written sorted, so "did my save land?" is answerable from
      // the metadata row instead of from whether the map happened to be built
      // in the same order twice.
      final settings = NotionSourceSettings(database);

      await settings.writePropertyMap({'tags': '分类', 'date': 'Date'});
      final first = await database.readMetadata(
        NotionSourceSettings.propertyMapKey,
      );
      await settings.writePropertyMap({'date': 'Date', 'tags': '分类'});
      final second = await database.readMetadata(
        NotionSourceSettings.propertyMapKey,
      );

      expect(first, second);
      expect(first, contains('"date"'));
      expect(first!.indexOf('"date"'), lessThan(first.indexOf('"tags"')));
    });

    test('names are trimmed on the way in', () async {
      final settings = NotionSourceSettings(database);

      await settings.writePropertyMap({'date': '  Date  '});

      expect(await settings.readPropertyMap(), {'date': 'Date'});
    });

    test(
      'a metadata row that is not JSON falls back to the defaults',
      () async {
        // This value outlives a database restore, and a truncated one must
        // not take the source page down with it.
        final settings = NotionSourceSettings(database);
        await database.writeMetadata(
          NotionSourceSettings.propertyMapKey,
          '{"date"',
        );

        expect(await settings.readPropertyMap(), isEmpty);
      },
    );

    test('an entry that is not a name is ignored', () async {
      final settings = NotionSourceSettings(database);
      await database.writeMetadata(
        NotionSourceSettings.propertyMapKey,
        '{"date": 42, "tags": "分类", "": "x"}',
      );

      expect(await settings.readPropertyMap(), {'tags': '分类'});
    });

    test(
      'the map can be forgotten without touching the data source id',
      () async {
        final settings = NotionSourceSettings(database);
        await settings.writeDataSourceId('ds-1');
        await settings.writePropertyMap({'date': 'Date'});

        await settings.clearPropertyMap();

        expect(await settings.readPropertyMap(), isEmpty);
        expect(await settings.readDataSourceId(), 'ds-1');
      },
    );
  });

  // 第十四片：新建的一行「远端成了、设备没记下」时，页编号存在这张表里等下一次被认。
  // 这份 store 是那条恢复路径唯一的凭据，所以它要在**真的**数据库上测，而不是在 fake 上：
  // 一次写崩、一次读回坏 JSON、一次超额，都会决定作者是再建一行还是认下那一行。
  group('NotionSourceSettings 的待认清单', () {
    NotionPendingCreatedRow rowOf(
      String localId, {
      String page = 'page-1',
      String table = 'ds-1',
      DateTime? at,
    }) => NotionPendingCreatedRow(
      localArticleId: localId,
      pageId: page,
      tableId: table,
      at: at,
    );

    test('还没有待认的行时读出来是空，而不是抛', () async {
      final settings = NotionSourceSettings(database);

      expect(await settings.readPendingCreatedRow('local:aaaa'), isNull);
    });

    test('写了就读得回来，且带着表编号', () async {
      final settings = NotionSourceSettings(database);

      await settings.writePendingCreatedRow(rowOf('local:aaaa'));

      final found = await settings.readPendingCreatedRow('local:aaaa');
      expect(found?.pageId, 'page-1');
      expect(found?.tableId, 'ds-1');
    });

    test('认下之后划掉，另一篇的备忘不动', () async {
      final settings = NotionSourceSettings(database);
      await settings.writePendingCreatedRow(rowOf('local:aaaa'));
      await settings.writePendingCreatedRow(
        rowOf('local:bbbb', page: 'page-2'),
      );

      await settings.clearPendingCreatedRow('local:aaaa');

      expect(await settings.readPendingCreatedRow('local:aaaa'), isNull);
      expect(
        (await settings.readPendingCreatedRow('local:bbbb'))?.pageId,
        'page-2',
      );
    });

    test('清空最后一笔把这一行元数据一并删掉', () async {
      // 留着 `'{}'` 与留着没有这一行，对下一次读没有区别；但对「这台设备上到底有没有过
      // 未结的事」有区别——设置页读的是元数据的存在与否。
      final settings = NotionSourceSettings(database);
      await settings.writePendingCreatedRow(rowOf('local:aaaa'));

      await settings.clearPendingCreatedRow('local:aaaa');

      expect(
        await database.readMetadata(NotionSourceSettings.pendingCreatedRowsKey),
        isNull,
      );
    });

    test('同一篇再写一次是替换，不是排队', () async {
      // 一篇稿子最多只有一个待认的行：两条会让「认哪一条」变成猜测。
      final settings = NotionSourceSettings(database);
      await settings.writePendingCreatedRow(
        rowOf('local:aaaa', page: 'page-1'),
      );

      await settings.writePendingCreatedRow(
        rowOf('local:aaaa', page: 'page-9'),
      );

      expect(
        (await settings.readPendingCreatedRow('local:aaaa'))?.pageId,
        'page-9',
      );
    });

    test('清单有上限，留下的是最近的那几笔', () async {
      final settings = NotionSourceSettings(database);
      for (var i = 0; i < NotionSourceSettings.pendingCreatedRowsCap + 5; i++) {
        await settings.writePendingCreatedRow(
          rowOf('local:old-$i', at: DateTime.utc(2026, 1, 1)),
        );
      }
      await settings.writePendingCreatedRow(
        rowOf('local:new', at: DateTime.utc(2026, 6, 1)),
      );

      final raw = await database.readMetadata(
        NotionSourceSettings.pendingCreatedRowsKey,
      );
      expect(raw, isNotNull);
      final entries = (jsonDecode(raw!) as Map).cast<String, dynamic>();
      expect(entries.length, NotionSourceSettings.pendingCreatedRowsCap);
      expect(entries.containsKey('local:new'), isTrue, reason: '最新的那一笔不许被挤掉');
    });

    test('这一行存的不是 JSON：读成空清单，不抛', () async {
      final settings = NotionSourceSettings(database);
      await database.writeMetadata(
        NotionSourceSettings.pendingCreatedRowsKey,
        '{"local:aaaa"',
      );

      expect(await settings.readPendingCreatedRow('local:aaaa'), isNull);
    });

    test('没有页编号的一笔等于没有那一行', () async {
      // 一个说不出编号的备忘比没有备忘更糟：它会让应用声称自己知道该认哪一行。
      final settings = NotionSourceSettings(database);
      await database.writeMetadata(
        NotionSourceSettings.pendingCreatedRowsKey,
        jsonEncode({
          'local:aaaa': {'pageId': '  ', 'tableId': 'ds-1'},
        }),
      );

      expect(await settings.readPendingCreatedRow('local:aaaa'), isNull);
    });
  });
}
