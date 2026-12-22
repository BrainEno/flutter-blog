import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/di/notion_scope.dart';
import 'package:belog/di/scope_names.dart';
import 'package:belog/features/blog/data/repositories/notion_blog_repository.dart';
import 'package:belog/features/blog/data/notion/notion_write_repository_impl.dart';
import 'package:belog/features/blog/data/notion/notion_article_writer_impl.dart';
import 'package:belog/features/blog/data/notion/notion_block_mapper_impl.dart';
import 'package:belog/features/blog/domain/repositories/notion_block_mapper.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

class _MockBlogRepository extends Mock implements BlogRepository {}

/// The Notion scope: one workspace's registrations, on top of the backend's.
///
/// The mechanism is GetIt's: a scope pushed last is the one whose
/// registrations win, and closing it brings the ones underneath back. That
/// is the whole reason a source switch does not have to sign the reader out
/// of the backend - the backend's registrations are still there, underneath,
/// with their session.
void main() {
  late GetIt locator;
  late ContentSourceRegistry registry;
  late NotionCredentialStore credentials;
  late _MockBlogRepository backendRepository;

  setUp(() {
    locator = GetIt.asNewInstance();
    registry = ContentSourceRegistry.forLaunch(
      apiOrigin: Uri.parse('https://api.example.com'),
    );
    final storage = _MockSecureStorage();
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((_) async => null);
    credentials = NotionCredentialStore(storage: storage);
    backendRepository = _MockBlogRepository();
    // The remote scope, which is what the workspace scope has to sit on.
    // The backend's own repository is registered in it, the way the remote
    // module registers it.
    locator.pushNewScope(scopeName: kRemoteScopeName);
    locator.registerFactory<BlogRepository>(() => backendRepository);
  });

  tearDown(() async => locator.reset());

  void openWorkspace({
    String dataSourceId = 'ds-1',
    NotionPropertyMap properties = const NotionPropertyMap(),
  }) {
    openNotionScope(
      locator: locator,
      registry: registry,
      dataSourceId: dataSourceId,
      credentialStore: credentials,
      properties: properties,
    );
  }

  /// The repository the live scope answers with, so its mapper can be read.
  ///
  /// A function rather than a getter: these helpers live inside `main()`, and a
  /// local getter is not a thing Dart allows.
  NotionBlogRepository workspaceRepository() =>
      locator<BlogRepository>() as NotionBlogRepository;

  test('the scope holds the workspace source', () async {
    openWorkspace();

    expect(locator.hasScope(kNotionScopeName), isTrue);
    final source = registry.source(ContentSourceId.notion);
    expect(source, isNotNull);
    expect(source!.namespace, 'notion:ds-1');
  });

  test('the workspace registrations win over the ones underneath', () async {
    // Before: the backend's own repository.
    expect(locator<BlogRepository>(), same(backendRepository));

    openWorkspace();

    expect(locator<BlogRepository>(), isA<NotionBlogRepository>());
  });

  test('the writer comes with the scope it borrows', () async {
    // The write-back is registered here rather than in a module of its own because it
    // is not a second owner of anything: it asks the same client, which reads the same
    // token, and the scope is what releases that client. A registration outside the
    // scope would outlive the workspace it writes into.
    openWorkspace();

    expect(locator<NotionWriteRepository>(), isA<NotionWriteRepositoryImpl>());
    // The watchable write-back rides along with the ledger it drives, so it is in the
    // scope too - and this is the positive half of the `_Row.scopeOnly` excuse the DI
    // contract test makes: the type is resolvable *while the workspace is open*.
    expect(locator<NotionArticleWriter>(), isA<NotionArticleWriterImpl>());
    // The body mapping, which the confirmation screen needs in order to count the same
    // blocks the sender will send. Held as a port so nothing in `presentation` has to
    // reach into `data/notion` for it, and registered as a singleton because the mapping
    // reads its arguments and no workspace state - two resolutions are the same object.
    expect(locator<NotionBlockMapper>(), isA<NotionBlockMapperImpl>());
    expect(locator<NotionBlockMapper>(), same(locator<NotionBlockMapper>()));
    // A factory, like the reader's repository: the writer holds no state between calls,
    // so two resolutions being different objects is the promise, not an accident.
    expect(
      locator<NotionWriteRepository>(),
      isNot(same(locator<NotionWriteRepository>())),
    );

    await dropNotionScope(locator);

    expect(locator.isRegistered<NotionWriteRepository>(), isFalse);
    expect(locator.isRegistered<NotionArticleWriter>(), isFalse);
    expect(locator.isRegistered<NotionBlockMapper>(), isFalse);
  });

  test('closing the scope brings the backend back', () async {
    openWorkspace();
    expect(locator<BlogRepository>(), isA<NotionBlogRepository>());

    await dropNotionScope(locator);

    expect(locator.hasScope(kNotionScopeName), isFalse);
    // The backend's registrations were never touched: they are still there,
    // with their session, under the workspace that was.
    expect(locator<BlogRepository>(), same(backendRepository));
  });

  test('a second workspace scope is refused', () async {
    openWorkspace();

    expect(openWorkspace, throwsA(isA<StateError>()));
  });

  test(
    'the scope can open directly on root when no remote scope exists',
    () async {
      // A launch without API_BASE_URL has no remote scope, and Notion must still
      // open cleanly with its own accountless AppUserCubit.
      await locator.dropScope(kRemoteScopeName);

      openWorkspace();

      expect(locator.hasScope(kNotionScopeName), isTrue);
      expect(locator<BlogRepository>(), isA<NotionBlogRepository>());
      expect(locator.isRegistered<AppUserCubit>(), isTrue);

      await dropNotionScope(locator);
      expect(locator.isRegistered<AppUserCubit>(), isFalse);
    },
  );

  test(
    'the scope refuses to open underneath another scope above remote',
    () async {
      // When a remote scope exists, the workspace scope must sit directly on top
      // of it rather than above some unrelated intermediate scope.
      locator.pushNewScope(scopeName: 'other');

      expect(openWorkspace, throwsA(isA<StateError>()));
    },
  );

  test('closing a scope that is not there is not an error', () async {
    await expectLater(dropNotionScope(locator), completes);
  });
  group('the column names a scope reads with', () {
    test('the map handed to the scope reaches the repository', () {
      // This is the whole reason the map is an argument: a workspace whose date
      // column is called something else has to be read with that name from the
      // first list page, and the only place it can be attached is here.
      openWorkspace(properties: const NotionPropertyMap(date: 'Date'));

      expect(workspaceRepository().mapper.properties.date, 'Date');
      expect(workspaceRepository().mapper.properties.tags, 'Tags');
    });

    test('a scope opened without one reads by the template names', () {
      openWorkspace();

      expect(workspaceRepository().mapper.properties.date, 'Published');
    });

    test('names the device was given come back from the store', () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final settings = NotionSourceSettings(database);
      await settings.writePropertyMap({'date': 'Date', 'summary': ''});
      locator.registerLazySingleton<NotionSourceSettings>(() => settings);

      final map = await notionPropertyMapForDevice(locator);

      expect(map.date, 'Date');
      // Written empty is a decision to stop reading, and it survives this trip:
      // the fallback for "never configured" must not swallow it.
      expect(map.summary, '');
    });

    test('a container without the store still opens', () async {
      // Slices of the app register a container piecewise, and a missing settings
      // store is a reason to use the template names, not a reason to fail a switch.
      final map = await notionPropertyMapForDevice(locator);

      expect(map.date, 'Published');
      expect(map.title, isNull);
    });

    test('a store that throws does not take the switch down', () async {
      locator.registerLazySingleton<NotionSourceSettings>(
        () => throw StateError('storage is busy'),
      );

      final map = await notionPropertyMapForDevice(locator);

      expect(map.date, 'Published');
    });
  });
}
