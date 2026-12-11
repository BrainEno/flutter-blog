// The provider tree, for real: a source switch takes the widgets away,
// replaces the registrations they held, and builds them again.
//
// The unit tests around the container rebuild use hand-made scopes, and the
// integration matrix uses real ones without any widgets. Neither answers the
// question the reader's screen actually asks: when the app changes what it
// reads from, are the widgets holding the *new* source, or are they still
// holding the old one?
//
// The tree here is the app's own: `NoWaveBootApp` is what takes the subtree
// away while the container is being replaced, and the providers below
// resolve from the container the way the real root's do. The container is a
// real one - a real remote scope over a real database - so the registrations
// that change are the ones the app would really replace.
import 'dart:io';

import 'package:belog/boot/no_wave_boot_app.dart';
import 'package:belog/boot/no_wave_splash_screen.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/app_preferences_module.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/di/container_rebuild.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:belog/di/remote_scope.dart';
import 'package:belog/di/source_switch.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  final primary = Uri.parse('https://api.example.com');
  final staging = Uri.parse('https://api-staging.example.com');

  late AppDatabase database;
  late Directory documents;
  late GetIt locator;
  late ContentSourceRegistry registry;
  late _MockSecureStorage secureStorage;

  setUp(() {
    NoWaveSplashScreen.resetForTest();
    database = AppDatabase(NativeDatabase.memory());
    documents = Directory.systemTemp.createTempSync('provider_tree');
    locator = GetIt.asNewInstance();
    registry = ContentSourceRegistry.forLaunch(apiOrigin: primary);
    secureStorage = _MockSecureStorage();
    when(
      () => secureStorage.read(key: any(named: 'key')),
    ).thenAnswer((_) async => 'notion-token');
    registerLaunchStorage(locator, database);
    locator.registerSingleton<ContentSourceRegistry>(registry);
    // The device preferences the origin's stores read (the content locale
    // among them), the way the composition root registers them.
    registerAppPreferences(locator, database);
    registerCoreModule(
      locator,
      database,
      notionCredentials: NotionCredentialStore(storage: secureStorage),
    );
    containerStatus.value = const ContainerStatus(
      generation: 0,
      rebuilding: false,
    );
  });

  tearDown(() async {
    containerStatus.value = const ContainerStatus(
      generation: 0,
      rebuilding: false,
    );
    await locator.reset();
    await database.close();
    documents.deleteSync(recursive: true);
  });

  /// Opens the remote scope for [apiOrigin].
  Future<void> openScope(Uri apiOrigin) => registerRemoteScope(
    locator: locator,
    remote: _layerFor(apiOrigin),
    apiOrigin: apiOrigin,
    database: database,
    documentsDirectory: documents,
    registry: registry,
    webBaseUrl: null,
  );

  /// The switcher the app wires. The frame it waits for is the real one:
  /// taking the tree away is the point of that frame.
  SourceSwitchService switcher() => SourceSwitchService(
    registry: registry,
    applyTarget: (target) => applySourceTarget(locator, target),
    persistTarget: (target) async {},
  );

  /// The tree: a provider that resolves from the container, the way the
  /// real root's do. It names the repository it got, so a tree that was not
  /// rebuilt says so.
  Widget sourceTree() => MaterialApp(
    home: Scaffold(
      body: Text('repository ${locator<BlogRepository>().runtimeType}'),
    ),
  );

  /// The tree for a backend switch: the origin's session manager, which the
  /// rebuild replaces.
  Widget sessionTree() => MaterialApp(
    home: Scaffold(
      body: Text(
        'session ${identityHashCode(locator<NowaveSessionManager>())}',
      ),
    ),
  );

  /// The tree that asks what the app's own routes would be built against.
  ///
  /// The router reads the source's capabilities when it is created, and the
  /// router is created inside the tree - so the tree that comes back after a
  /// switch has to be built around the source that is *now* active. A tree
  /// built around the source that was left would offer the backend's
  /// entry points under the workspace's articles.
  Widget capabilityTree() => MaterialApp(
    home: Scaffold(
      body: Text('comments ${registry.activeSource.capabilities.comments}'),
    ),
  );

  testWidgets('the tree is taken away while the source is switched', (
    tester,
  ) async {
    await openScope(primary);
    await tester.pumpWidget(
      NoWaveBootApp(boot: () async {}, appBuilder: sourceTree),
    );
    await tester.pumpAndSettle();
    expect(find.text('repository BlogRepositoryImpl'), findsOneWidget);

    // The switch waits for a frame before it touches the scopes, so the tree
    // is really gone while the registrations change.
    final pending = switcher().switchTo(ContentSourceTarget.notion('ds-1'));
    await tester.pump();
    expect(
      find.textContaining('repository'),
      findsNothing,
      reason: 'the widgets below hold registrations that are about to go',
    );

    await tester.pump();
    final outcome = await pending;
    await tester.pumpAndSettle();

    expect(outcome, SourceSwitchOutcome.switched);
    expect(
      find.text('repository NotionBlogRepository'),
      findsOneWidget,
      reason: 'the tree was built again around the new source',
    );
  });

  testWidgets('the tree that comes back is built around the new source', (
    tester,
  ) async {
    await openScope(primary);
    await tester.pumpWidget(
      NoWaveBootApp(boot: () async {}, appBuilder: capabilityTree),
    );
    await tester.pumpAndSettle();
    expect(find.text('comments true'), findsOneWidget);

    final pending = switcher().switchTo(ContentSourceTarget.notion('ds-1'));
    await tester.pump();
    await tester.pump();
    final outcome = await pending;
    await tester.pumpAndSettle();

    expect(outcome, SourceSwitchOutcome.switched);
    // The tree is built while the registry still named the backend, it would
    // have been built around the backend - and the router inside it would
    // have answered with the backend's routes under the workspace's
    // articles.
    expect(find.text('comments false'), findsOneWidget);
  });

  testWidgets('a switch that did not happen leaves the tree where it was', (
    tester,
  ) async {
    await openScope(primary);
    await tester.pumpWidget(
      NoWaveBootApp(boot: () async {}, appBuilder: sourceTree),
    );
    await tester.pumpAndSettle();
    expect(find.text('repository BlogRepositoryImpl'), findsOneWidget);

    // The token is gone: the workspace cannot be read, so the switch is
    // refused and the app stays on the backend.
    when(
      () => secureStorage.read(key: any(named: 'key')),
    ).thenAnswer((_) async => null);

    final pending = switcher().switchTo(ContentSourceTarget.notion('ds-1'));
    await tester.pump();
    expect(find.textContaining('repository'), findsNothing);

    await tester.pump();
    final outcome = await pending;
    await tester.pumpAndSettle();

    expect(outcome, SourceSwitchOutcome.notConfigured);
    expect(registry.activeSource.id, ContentSourceId.nowave);
    expect(
      find.text('repository BlogRepositoryImpl'),
      findsOneWidget,
      reason: 'the tree was built again around the source that is still live',
    );
  });

  testWidgets('a rebuild that is rolled back brings the tree back', (
    tester,
  ) async {
    await openScope(primary);
    await tester.pumpWidget(
      NoWaveBootApp(boot: () async {}, appBuilder: sessionTree),
    );
    await tester.pumpAndSettle();
    final before = identityHashCode(locator<NowaveSessionManager>());
    expect(find.text('session $before'), findsOneWidget);

    // The new origin cannot be built, so the rebuild rolls back to the one
    // the app was on.
    final pending = rebuildContainerFor(
      staging,
      previousOrigin: primary,
      drop: () => dropRemoteScope(locator),
      build: (origin) async {
        if (origin == staging) {
          throw StateError('the new origin is unusable');
        }
        await openScope(origin);
      },
    );
    // The expectation is registered *before* the rebuild can fail, not
    // after: a future that fails with nobody listening is an unhandled
    // error, and the test would fail on the error itself rather than on
    // what it is about - the rollback.
    final rolledBack = expectLater(
      pending,
      throwsA(
        isA<BackendSwitchFailure>().having(
          (failure) => failure.rolledBack,
          'rolledBack',
          isTrue,
        ),
      ),
    );
    await tester.pump();
    expect(
      find.textContaining('session'),
      findsNothing,
      reason: 'the widgets below hold registrations that are about to go',
    );

    await tester.pump();
    await rolledBack;
    await tester.pumpAndSettle();

    expect(registry.source(ContentSourceId.nowave)!.origin, primary);
    expect(containerStatus.value.failure, isNull);
    // The tree was built again, and it is bound to the origin that is back.
    final after = identityHashCode(locator<NowaveSessionManager>());
    expect(find.text('session $after'), findsOneWidget);
  });
}

/// A remote layer that needs no device: the session store is in memory and
/// the client never leaves the process.
RemoteLayer _layerFor(Uri apiOrigin) {
  final httpClient = MockClient((_) async => http.Response('{}', 503));
  final sessionManager = NowaveSessionManager(
    client: NowaveApiClient(baseUrl: apiOrigin, httpClient: httpClient),
    store: _MemoryStore(),
  );
  return RemoteLayer(
    apiOrigin: apiOrigin,
    sessionStore: ResilientNowaveSessionStore(
      secure: _MemoryStore(),
      sqlite: _MemoryStore(),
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

class _MemoryStore implements NowaveSessionStore {
  NowaveSessionData? stored;

  @override
  Future<void> clear() async => stored = null;

  @override
  Future<NowaveSessionData?> read() async => stored;

  @override
  Future<void> write(NowaveSessionData session) async => stored = session;
}

class _MemoryAuthority implements SessionAuthorityStore {
  String? marker;

  @override
  Future<String?> readMarker() async => marker;

  @override
  Future<void> writeMarker(String value) async => marker = value;
}
