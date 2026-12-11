// The device-level multi-source matrix: launch, sign-out, switch, offline
// recovery and the isolation between namespaces.
//
// These run against a real SQLite database (in memory, or a temp file where
// persistence matters), so the migration ladder, the namespace scoping and
// the session binding are all exercised for real rather than described.
import 'dart:io';

import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/pending_buffer_writer.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/di/container_rebuild.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:belog/di/remote_scope.dart';
import 'package:belog/di/scope_names.dart';
import 'package:belog/di/source_switch.dart';
import 'package:belog/features/blog/data/datasources/sqlite_reading_history_store.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

import '../support/local_test_database.dart';

/// The account audiences these tests file their rows under.
final _u1 = ReadingAudience.account('u1');

final _primary = Uri.parse('https://api.example.com');
final _staging = Uri.parse('https://api-staging.example.com');
final _foreign = Uri.parse('https://evil.example.com');

Blog _blog(String id, {String title = 'Title'}) => Blog(
  id: id,
  title: title,
  content: 'body',
  posterId: 'u1',
  imageUrl: '',
  tags: const [],
  updatedAt: DateTime.utc(2026, 12, 6),
);

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

class _MemorySessionStore implements NowaveSessionStore {
  NowaveSessionData? stored;
  int clears = 0;

  @override
  Future<NowaveSessionData?> read() async => stored;

  @override
  Future<void> write(NowaveSessionData session) async {
    stored = session;
  }

  @override
  Future<void> clear() async {
    clears++;
    stored = null;
  }
}

NowaveSessionManager _manager(_MemorySessionStore store, {String? origin}) =>
    NowaveSessionManager(
      client: NowaveApiClient(
        baseUrl: _primary,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      store: store,
      origin: origin,
    );

void main() {
  group('launch', () {
    test('a launch with an origin publishes the remote source', () {
      final registry = ContentSourceRegistry.forLaunch(apiOrigin: _primary);

      expect(registry.isActivated(ContentSourceId.nowave), isTrue);
      expect(registry.isActivated(ContentSourceId.local), isTrue);
      expect(registry.activeSource.id, ContentSourceId.nowave);
      expect(registry.requiresSessionRestore, isTrue);
    });

    test('a launch without an origin publishes only the device source', () {
      final registry = ContentSourceRegistry.forLaunch(apiOrigin: null);

      expect(registry.isActivated(ContentSourceId.nowave), isFalse);
      expect(registry.activeSource.id, ContentSourceId.local);
      expect(registry.requiresSessionRestore, isFalse);
    });
  });

  group('sign-out', () {
    test('the session leaves the store, and the store says so', () async {
      final store = _MemorySessionStore();
      final manager = _manager(store, origin: _primary.toString());

      await manager.restore();
      await manager.adoptSession(
        NowaveTokenPair(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          accessExpiresAt: DateTime.utc(2031),
          refreshExpiresAt: DateTime.utc(2031),
        ),
        email: 'user@example.invalid',
      );
      expect(store.stored, isNotNull);

      final result = await manager.clearForSignOut();

      expect(result, SessionClearResult.cleared);
      expect(store.stored, isNull);
      expect(manager.currentSession, isNull);
    });
  });

  group('switch', () {
    test('an origin outside the allowlist changes nothing', () async {
      final store = _MemorySessionStore();
      final manager = _manager(store, origin: _primary.toString());
      await manager.restore();
      final applied = <Uri>[];

      final switcher = BackendSwitchService(
        allowlist: ApiOriginAllowlist.parse(
          raw: '$_primary,$_staging',
          defaultOrigin: _primary,
        ),
        flushPendingBuffers: () async => true,
        signOut: () async => true,
        applyOrigin: (origin) async => applied.add(origin),
        coordinator: BackendSwitchCoordinator(),
      );

      expect(
        await switcher.switchTo(_foreign),
        BackendSwitchOutcome.notAllowed,
      );
      expect(applied, isEmpty);
    });

    test(
      'the text reaches the disk and the session goes before the switch',
      () async {
        final store = _MemorySessionStore();
        final manager = _manager(store, origin: _primary.toString());
        await manager.restore();
        await manager.adoptSession(
          NowaveTokenPair(
            accessToken: 'access-1',
            refreshToken: 'refresh-1',
            accessExpiresAt: DateTime.utc(2031),
            refreshExpiresAt: DateTime.utc(2031),
          ),
          email: 'user@example.invalid',
        );

        final buffers = PendingBufferWriters();
        var flushed = false;
        buffers.register(_RecordingWriter(() => flushed = true));
        final applied = <Uri>[];

        final switcher = BackendSwitchService(
          allowlist: ApiOriginAllowlist.parse(
            raw: '$_primary,$_staging',
            defaultOrigin: _primary,
          ),
          flushPendingBuffers: buffers.flushAll,
          signOut: () async {
            final result = await manager.clearForSignOut();
            return result != SessionClearResult.failed;
          },
          applyOrigin: (origin) async => applied.add(origin),
          coordinator: BackendSwitchCoordinator(),
        );

        expect(
          await switcher.switchTo(_staging),
          BackendSwitchOutcome.switched,
        );
        expect(
          flushed,
          isTrue,
          reason: 'the unsaved text goes to the disk first',
        );
        expect(store.stored, isNull, reason: 'the session leaves the store');
        expect(applied, [_staging]);
      },
    );

    test('a text that could not be saved stops the switch', () async {
      final applied = <Uri>[];

      final switcher = BackendSwitchService(
        allowlist: ApiOriginAllowlist.parse(
          raw: '$_primary,$_staging',
          defaultOrigin: _primary,
        ),
        flushPendingBuffers: () async => false,
        signOut: () async => true,
        applyOrigin: (origin) async => applied.add(origin),
        coordinator: BackendSwitchCoordinator(),
      );

      expect(
        await switcher.switchTo(_staging),
        BackendSwitchOutcome.bufferNotSaved,
      );
      expect(applied, isEmpty);
    });

    test(
      'a session from the old origin is not restored after the switch',
      () async {
        final store = _MemorySessionStore();
        final before = _manager(store, origin: _primary.toString());
        await before.restore();
        await before.adoptSession(
          NowaveTokenPair(
            accessToken: 'access-1',
            refreshToken: 'refresh-1',
            accessExpiresAt: DateTime.utc(2031),
            refreshExpiresAt: DateTime.utc(2031),
          ),
          email: 'user@example.invalid',
        );

        // The switch signs the old origin out, and the next launch against the
        // new origin refuses the record even if one survived.
        await before.clearForSignOut();

        final after = _manager(store, origin: _staging.toString());
        await after.restore();

        expect(after.currentSession, isNull);
      },
    );
  });

  group('offline recovery', () {
    test('the reading position survives a restart', () async {
      final harness = await LocalTestDatabase.create('multi-source-history');
      var database = await harness.open();
      final namespace = 'https://api.example.com';

      final store = SqliteReadingHistoryStore(
        database,
        namespace: () => namespace,
      );
      await store.record(audience: _u1, blog: _blog('poetry-1a2b'));
      await store.saveProgress(
        audience: _u1,
        blogId: 'poetry-1a2b',
        progress: 0.42,
      );

      // The app goes away and comes back: a new handle on the same file.
      await harness.closeAll();
      database = await harness.open();
      final reopened = SqliteReadingHistoryStore(
        database,
        namespace: () => namespace,
      );

      expect(
        await reopened.progressOf(audience: _u1, blogId: 'poetry-1a2b'),
        0.42,
      );
      final entries = await reopened.list(audience: _u1);
      expect(entries, hasLength(1));
      expect(entries.single.source, ContentSourceId.nowave);
      expect(entries.single.ref.id, 'poetry-1a2b');
    });
  });

  group('namespaces never mix', () {
    late AppDatabase database;

    setUp(() {
      database = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await database.close();
    });

    test('two backends keep their own rows', () async {
      final first = SqliteReadingHistoryStore(
        database,
        namespace: () => 'https://api.example.com',
      );
      final second = SqliteReadingHistoryStore(
        database,
        namespace: () => 'https://api-staging.example.com',
      );

      await first.record(audience: _u1, blog: _blog('poetry-1a2b'));
      await second.record(audience: _u1, blog: _blog('other-9z'));

      expect((await first.list(audience: _u1)).single.blogId, 'poetry-1a2b');
      expect((await second.list(audience: _u1)).single.blogId, 'other-9z');
    });

    test('the same article id in two sources is two entries', () async {
      final store = SqliteReadingHistoryStore(
        database,
        namespace: () => 'https://api.example.com',
      );

      await store.record(audience: _u1, blog: _blog('shared-id'));
      // A device article with the same id, written under the same namespace.
      await database.customStatement(
        'INSERT INTO reading_history(backend, source, user_id, blog_id, title, '
        "poster_name, image_url, read_at) VALUES ('https://api.example.com', "
        "'local', 'u1', 'shared-id', 'Device', '', '', 1)",
      );

      final entries = await store.list(audience: _u1);
      expect(entries, hasLength(2));
      expect(entries.map((entry) => entry.source).toSet(), {
        ContentSourceId.nowave,
        ContentSourceId.local,
      });
    });

    test('a device article and a remote article never share an identity', () {
      final remote = _blog('same-id').ref;
      final device = LocalArticle(
        id: 'local:same-id',
        title: 'Note',
        body: 'text',
        createdAt: DateTime.utc(2026, 12, 6),
        updatedAt: DateTime.utc(2026, 12, 6),
      ).ref;

      expect(remote.source, isNot(device.source));
      expect(remote.key, isNot(device.key));
    });
  });

  group('the remote scope, for real', () {
    late AppDatabase database;
    late Directory documents;
    late GetIt locator;
    late ContentSourceRegistry registry;

    setUp(() {
      database = AppDatabase(NativeDatabase.memory());
      documents = Directory.systemTemp.createTempSync('multi_source_scope');
      locator = GetIt.asNewInstance();
      registry = ContentSourceRegistry.forLaunch(apiOrigin: _primary);
      // The container the app builds: the launch's own storage and the
      // device half in the root, the origin's half in a scope that can be
      // thrown away.
      registerLaunchStorage(locator, database);
      locator.registerSingleton<ContentSourceRegistry>(registry);
      registerCoreModule(locator, database);
    });

    tearDown(() async {
      await locator.reset();
      await database.close();
      documents.deleteSync(recursive: true);
    });

    /// Opens the remote scope for [apiOrigin].
    ///
    /// The layer is built here rather than opened: the session store needs
    /// the platform's secure storage, and the scope's own behaviour does
    /// not.
    Future<void> openScope(Uri apiOrigin) => registerRemoteScope(
      locator: locator,
      remote: _layerFor(apiOrigin),
      apiOrigin: apiOrigin,
      database: database,
      documentsDirectory: documents,
      registry: registry,
      webBaseUrl: null,
    );

    test('a switch replaces the scope and moves the origin', () async {
      await openScope(_primary);
      final coordinator = locator<BackendSwitchCoordinator>();
      expect(locator.hasScope(kRemoteScopeName), isTrue);

      await rebuildContainerFor(
        _staging,
        previousOrigin: _primary,
        drop: () => dropRemoteScope(locator),
        build: (next) => openScope(next),
        // The frame the tree needs is not what this test is about.
        awaitFrame: () async {},
      );

      // One scope, for the new origin.
      expect(locator.hasScope(kRemoteScopeName), isTrue);
      expect(registry.source(ContentSourceId.nowave)!.origin, _staging);
      // The container was replaced, and the switch was not a failure.
      expect(containerStatus.value.generation, 1);
      expect(containerStatus.value.failure, isNull);
      // The rule that keeps one switch at a time is the root's, so the new
      // scope finds the same coordinator - not a second one.
      expect(
        identical(locator<BackendSwitchCoordinator>(), coordinator),
        isTrue,
      );
      expect(coordinator.currentOrigin, _staging);
    });

    test('the rows of the old origin do not follow the switch', () async {
      await openScope(_primary);
      final history = locator<ReadingHistoryStore>();
      await history.record(audience: _u1, blog: _blog('poetry-1a2b'));
      expect((await history.list(audience: _u1)).single.blogId, 'poetry-1a2b');

      await rebuildContainerFor(
        _staging,
        previousOrigin: _primary,
        drop: () => dropRemoteScope(locator),
        build: (next) => openScope(next),
        awaitFrame: () async {},
      );

      // The history is the device's and stays; what it shows is filed under
      // the namespace of the origin that is talking now (ADR 0002).
      expect(await history.list(audience: _u1), isEmpty);
    });

    test('the device half is the same before and after the switch', () async {
      await openScope(_primary);
      final database = locator<AppDatabase>();
      final buffers = locator<PendingBufferWriters>();
      final bridge = locator<DeviceIdentityBridge>();

      await rebuildContainerFor(
        _staging,
        previousOrigin: _primary,
        drop: () => dropRemoteScope(locator),
        build: (next) => openScope(next),
        awaitFrame: () async {},
      );

      expect(identical(locator<AppDatabase>(), database), isTrue);
      expect(identical(locator<PendingBufferWriters>(), buffers), isTrue);
      expect(identical(locator<DeviceIdentityBridge>(), bridge), isTrue);
      // The origin's half is new: the session belongs to the new origin.
      expect(locator.isRegistered<NowaveSessionManager>(), isTrue);
    });
  });

  group('the source switch, for real', () {
    late AppDatabase database;
    late Directory documents;
    late GetIt locator;
    late ContentSourceRegistry registry;
    late _MockSecureStorage secureStorage;

    setUp(() {
      database = AppDatabase(NativeDatabase.memory());
      documents = Directory.systemTemp.createTempSync('multi_source_switch');
      locator = GetIt.asNewInstance();
      registry = ContentSourceRegistry.forLaunch(apiOrigin: _primary);
      secureStorage = _MockSecureStorage();
      when(
        () => secureStorage.read(key: any(named: 'key')),
      ).thenAnswer((_) async => 'notion-token');
      registerLaunchStorage(locator, database);
      locator.registerSingleton<ContentSourceRegistry>(registry);
      // The credential store is handed in, the way the composition root
      // hands the remote layer in: the platform's keychain is not something
      // a test can open.
      registerCoreModule(
        locator,
        database,
        notionCredentials: NotionCredentialStore(storage: secureStorage),
      );
    });

    tearDown(() async {
      await locator.reset();
      await database.close();
      documents.deleteSync(recursive: true);
    });

    Future<void> openScope(Uri apiOrigin) => registerRemoteScope(
      locator: locator,
      remote: _layerFor(apiOrigin),
      apiOrigin: apiOrigin,
      database: database,
      documentsDirectory: documents,
      registry: registry,
      webBaseUrl: null,
    );

    /// The switcher the app wires, with the frame the tree needs replaced:
    /// the frame is not what this test is about.
    SourceSwitchService switcher() => SourceSwitchService(
      registry: registry,
      applyTarget: (target) =>
          applySourceTarget(locator, target, awaitFrame: () async {}),
      persistTarget: (target) async {},
    );

    test('a switch to a workspace leaves the backend signed in', () async {
      await openScope(_primary);
      final manager = locator<NowaveSessionManager>();
      await manager.adoptSession(
        NowaveTokenPair(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          accessExpiresAt: DateTime.utc(2031),
          refreshExpiresAt: DateTime.utc(2031),
        ),
        email: 'user@example.invalid',
      );

      final outcome = await switcher().switchTo(
        ContentSourceTarget.notion('ds-1'),
      );

      expect(outcome, SourceSwitchOutcome.switched);
      expect(locator.hasScope(kNotionScopeName), isTrue);
      expect(registry.activeSource.id, ContentSourceId.notion);
      expect(registry.activeSource.namespace, 'notion:ds-1');
      // The backend's session is untouched: two servers, two credentials,
      // and a source switch is not a sign-out.
      expect(manager.currentSession, isNotNull);
      expect(locator.isRegistered<NowaveSessionManager>(), isTrue);
    });

    test('switching back brings the backend back', () async {
      await openScope(_primary);
      await switcher().switchTo(ContentSourceTarget.notion('ds-1'));

      final backend = registry.source(ContentSourceId.nowave)!;
      final outcome = await switcher().switchTo(backend.target);

      expect(outcome, SourceSwitchOutcome.switched);
      expect(locator.hasScope(kNotionScopeName), isFalse);
      expect(registry.activeSource.id, ContentSourceId.nowave);
      // The workspace is still a source this launch holds: the reader comes
      // back to it without setting it up again.
      expect(registry.source(ContentSourceId.notion), isNotNull);
    });

    test('the reading history follows the source the app reads from', () async {
      await openScope(_primary);
      final history = locator<ReadingHistoryStore>();
      await history.record(audience: _u1, blog: _blog('poetry-1a2b'));
      expect((await history.list(audience: _u1)).single.blogId, 'poetry-1a2b');

      // The workspace becomes the source the app reads from, and the
      // namespace the history is filed under follows it: the backend's rows
      // are not the workspace's rows, and two workspaces would not share one
      // key either.
      await switcher().switchTo(ContentSourceTarget.notion('ds-1'));
      expect(registry.activeSource.namespace, 'notion:ds-1');
      expect(await history.list(audience: _u1), isEmpty);

      // And back to the backend, where its own rows still are.
      final backend = registry.source(ContentSourceId.nowave)!;
      await switcher().switchTo(backend.target);
      expect((await history.list(audience: _u1)).single.blogId, 'poetry-1a2b');
    });

    test('a workspace this device cannot read changes nothing', () async {
      await openScope(_primary);
      // The token is gone: the workspace was revoked on this device.
      when(
        () => secureStorage.read(key: any(named: 'key')),
      ).thenAnswer((_) async => null);
      final registryBefore = registry.activeTarget;

      final outcome = await switcher().switchTo(
        ContentSourceTarget.notion('ds-1'),
      );

      // A refusal, not a failure: the reader is told what is missing.
      expect(outcome, SourceSwitchOutcome.notConfigured);
      expect(locator.hasScope(kNotionScopeName), isFalse);
      expect(registry.activeTarget, registryBefore);
      expect(registry.activeSource.id, ContentSourceId.nowave);
    });
  });
}

/// A remote layer that needs no device: the session store is in memory and
/// the client never leaves the process.
RemoteLayer _layerFor(Uri apiOrigin) {
  final httpClient = MockClient((_) async => http.Response('{}', 503));
  final sessionManager = NowaveSessionManager(
    client: NowaveApiClient(baseUrl: apiOrigin, httpClient: httpClient),
    store: _MemorySessionStore(),
  );
  return RemoteLayer(
    apiOrigin: apiOrigin,
    sessionStore: ResilientNowaveSessionStore(
      secure: _MemorySessionStore(),
      sqlite: _MemorySessionStore(),
      authority: _MemoryAuthority(),
    ),
    sessionManager: sessionManager,
    apiClient: NowaveApiClient(
      baseUrl: apiOrigin,
      authenticator: sessionManager,
      httpClient: httpClient,
    ),
    connectivity: ApiConnectionChecker(
      apiOrigin,
      probePath: '',
      clientFactory: () => httpClient,
    ),
    httpClient: httpClient,
  );
}

class _MemoryAuthority implements SessionAuthorityStore {
  String? marker;

  @override
  Future<String?> readMarker() async => marker;

  @override
  Future<void> writeMarker(String value) async => marker = value;
}

/// A writer that only records that it was asked to flush.
class _RecordingWriter implements PendingBufferWriter {
  _RecordingWriter(this.onFlush);

  final void Function() onFlush;

  @override
  Future<bool> flushPendingBuffers() async {
    onFlush();
    return true;
  }
}
