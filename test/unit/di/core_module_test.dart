import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

/// The account audiences these tests file their rows under.
final _u1 = ReadingAudience.account('u1');

/// The reading history's namespace, as the composition root hands it down.
///
/// The history is device-local and outlives the origin it was written
/// against (ADR 0012), so the namespace is asked for on every call rather
/// than captured once. What it has to follow is the **source the app reads
/// from**, not the backend: a Notion workspace's rows belong to that
/// workspace's namespace (`notion:<data source id>`), and filing them under
/// the backend's namespace would put two workspaces' rows under one key.
///
/// These are checked against the rows themselves rather than against a
/// getter, because the getter is not the contract: the contract is which
/// rows a reader can see.
void main() {
  late AppDatabase database;
  late GetIt locator;
  late ContentSourceRegistry registry;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    locator = GetIt.asNewInstance();
    registry = ContentSourceRegistry.forLaunch(
      apiOrigin: Uri.parse('https://api.example.com'),
    );
    locator.registerSingleton<ContentSourceRegistry>(registry);
    registerCoreModule(locator, database);
  });

  tearDown(() async {
    await locator.reset();
    await database.close();
  });

  /// The namespaces the rows are actually filed under.
  Future<List<String>> namespaces() async {
    final rows = await database
        .customSelect('SELECT DISTINCT backend FROM reading_history')
        .get();
    return [for (final row in rows) row.read<String>('backend')];
  }

  Blog blog(String id, {ContentSourceId source = ContentSourceId.nowave}) =>
      Blog(
        id: id,
        title: 'Title',
        content: 'body',
        posterId: 'u1',
        imageUrl: '',
        tags: const [],
        updatedAt: DateTime.utc(2026, 12, 6),
        source: source,
      );

  test(
    'the backend is the namespace while the backend is the source',
    () async {
      await locator<ReadingHistoryStore>().record(
        audience: _u1,
        blog: blog('poetry-1a2b'),
      );

      expect(await namespaces(), ['https://api.example.com']);
    },
  );

  test(
    'a workspace as the source files the rows under its namespace',
    () async {
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
      registry.activate(ContentSourceTarget.notion('ds-1'));

      await locator<ReadingHistoryStore>().record(
        audience: _u1,
        blog: blog('page-1', source: ContentSourceId.notion),
      );

      expect(await namespaces(), [
        'notion:ds-1',
      ], reason: 'two workspaces must never share one key');
    },
  );

  test('the two sources keep their own rows', () async {
    await locator<ReadingHistoryStore>().record(
      audience: _u1,
      blog: blog('poetry-1a2b'),
    );

    registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
    registry.activate(ContentSourceTarget.notion('ds-1'));
    await locator<ReadingHistoryStore>().record(
      audience: _u1,
      blog: blog('page-1', source: ContentSourceId.notion),
    );

    // The reader of the workspace sees the workspace's rows and not the
    // backend's.
    final entries = await locator<ReadingHistoryStore>().list(audience: _u1);
    expect(entries.map((entry) => entry.blogId), ['page-1']);

    // And the backend's rows are still there, under their own namespace.
    registry.activate(registry.source(ContentSourceId.nowave)!.target);
    final backendEntries = await locator<ReadingHistoryStore>().list(
      audience: _u1,
    );
    expect(backendEntries.map((entry) => entry.blogId), ['poetry-1a2b']);
    expect((await namespaces()).toSet(), {
      'https://api.example.com',
      'notion:ds-1',
    });
  });

  test(
    'a launch without a backend files the rows under the local one',
    () async {
      await locator.reset();
      await database.close();
      database = AppDatabase(NativeDatabase.memory());
      locator = GetIt.asNewInstance();
      final local = ContentSourceRegistry.forLaunch(apiOrigin: null);
      locator.registerSingleton<ContentSourceRegistry>(local);
      registerCoreModule(locator, database);

      await locator<ReadingHistoryStore>().record(
        audience: _u1,
        blog: blog('poetry-1a2b'),
      );

      expect(await namespaces(), [localSourceNamespace]);
    },
  );
}
