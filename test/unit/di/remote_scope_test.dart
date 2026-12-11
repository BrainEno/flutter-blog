import 'dart:io';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:belog/di/remote_scope.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/viewer/reader_text_size_controller.dart';
import 'package:belog/features/blog/presentation/viewer/reading_marks.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The account audiences these tests file their rows under.
final _ann = ReadingAudience.account('ann');

/// ADR 0012's disposable remote scope, and the one fact the whole program
/// rests on: a runtime backend switch replaces the origin's layer and
/// nothing else.
///
/// The device half - the database, the reader's own choices, the registry of
/// unsaved buffers, the reading history - belongs to the device and not to an
/// origin, so it stays in the root container. The origin's half - the client,
/// the session, the signed-in user - is thrown away with the scope and built
/// again for the new origin.
void main() {
  final origin = Uri.parse('https://api.example.com');
  final other = Uri.parse('https://api-staging.example.com');

  late AppDatabase database;
  late Directory documents;
  late GetIt locator;
  late ContentSourceRegistry registry;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    documents = Directory.systemTemp.createTempSync('remote_scope_test');
    locator = GetIt.asNewInstance();
    registry = ContentSourceRegistry.forLaunch(apiOrigin: origin);
    // The root container: the launch's own storage and the device half.
    registerLaunchStorage(locator, database);
    // The registry is the one owner of the namespace the device's rows are
    // filed under, so it is registered before the device modules - which is
    // the order the composition root uses.
    locator.registerSingleton<ContentSourceRegistry>(registry);
    // The compiled-in allowlist sits next to the registry in the root
    // container (see `registerContentSources`), and the switch service reads
    // it the first time it is resolved.
    locator.registerSingleton<ApiOriginAllowlist>(
      ApiOriginAllowlist(origins: [origin, other], defaultOrigin: origin),
    );
    registerCoreModule(locator, database);
  });

  tearDown(() async {
    await locator.reset();
    await database.close();
    documents.deleteSync(recursive: true);
  });

  /// A remote layer that needs no device: the session store is in memory and
  /// the client never leaves the process.
  RemoteLayer layerFor(Uri apiOrigin) {
    final httpClient = MockClient((request) async => http.Response('{}', 503));
    final sessionManager = NowaveSessionManager(
      client: NowaveApiClient(baseUrl: apiOrigin, httpClient: httpClient),
      store: _MemoryStore(),
    );
    final connectivity = ApiConnectionChecker(
      apiOrigin,
      probePath: '',
      clientFactory: () => httpClient,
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
        connectivityEvidence: connectivity,
      ),
      connectivity: connectivity,
      httpClient: httpClient,
    );
  }

  /// Opens the remote scope for [apiOrigin].
  Future<void> openScope(Uri apiOrigin) => registerRemoteScope(
    locator: locator,
    remote: layerFor(apiOrigin),
    apiOrigin: apiOrigin,
    database: database,
    documentsDirectory: documents,
    registry: registry,
    webBaseUrl: null,
  );

  test(
    'the scope holds the origin layer and the root holds the device half',
    () async {
      await openScope(origin);

      // The origin's half.
      expect(locator.isRegistered<NowaveApiClient>(), isTrue);
      expect(locator.isRegistered<NowaveSessionManager>(), isTrue);
      expect(locator.isRegistered<AppUserCubit>(), isTrue);
      // The device's half, in the root container: the reading history is
      // device-local, so it is the root's and not the scope's (ADR 0012).
      expect(locator.isRegistered<ReadingMarks>(), isTrue);
      expect(locator.isRegistered<ReadingHistoryStore>(), isTrue);
      expect(locator.isRegistered<ReaderTextSizeController>(), isTrue);
      expect(locator.isRegistered<AppDatabase>(), isTrue);
    },
  );

  test('the remote scope can still reach the device half', () async {
    // The device's reading history, taken before the scope exists.
    final history = locator<ReadingHistoryStore>();

    await openScope(origin);

    // A resolution from inside the scope finds the scope's own registration
    // first and the root's second - which is how the origin's stores reach
    // the launch's database and the reader's own choices.
    expect(identical(locator<AppDatabase>(), database), isTrue);
    expect(locator.isRegistered<ReaderTextSizeController>(), isTrue);
    // The reading history is the device's, so the scope has no registration of
    // its own and the origin's modules still reach the device's rows - which
    // is how the auth module clears the history when the account signs out.
    expect(identical(locator<ReadingHistoryStore>(), history), isTrue);
  });

  test(
    'dropping the scope removes the origin layer and keeps the device one',
    () async {
      await openScope(origin);
      await dropRemoteScope(locator);

      expect(locator.isRegistered<NowaveApiClient>(), isFalse);
      expect(locator.isRegistered<NowaveSessionManager>(), isFalse);
      expect(locator.isRegistered<AppUserCubit>(), isFalse);
      // The device half is untouched: the theme, the language, the Local
      // library, the reader's own choices and the reading history are the same
      // before and after a switch - the history is device-local, and only the
      // namespace it is filed under follows the origin.
      expect(locator.isRegistered<ReadingMarks>(), isTrue);
      expect(locator.isRegistered<ReadingHistoryStore>(), isTrue);
      expect(locator.isRegistered<ReaderTextSizeController>(), isTrue);
      expect(locator.isRegistered<AppDatabase>(), isTrue);
    },
  );

  test(
    'the device identity follows the origin, and is cleared with it',
    () async {
      await openScope(origin);

      // The device half keeps its own copy of the account; it does not hold
      // the origin's cubit, which a switch throws away.
      final identity = locator<DeviceIdentity>();
      expect(identity.userId, isNull);

      locator<AppUserCubit>().updateUser(
        User(
          id: 'ann',
          email: 'ann@example.com',
          name: 'Ann',
          updatedAt: DateTime.utc(2025),
        ),
      );
      expect(identity.userId, 'ann');

      // A runtime backend switch throws the origin away, and the account goes
      // with it: the device half must not keep answering for an account the
      // new origin does not know.
      await dropRemoteScope(locator);
      expect(identity.userId, isNull);
    },
  );

  test(
    'the reading history follows the origin, and not the one it left',
    () async {
      await openScope(origin);
      final history = locator<ReadingHistoryStore>();

      await history.record(
        audience: _ann,
        blog: Blog(
          id: 'night-city',
          title: 'Night City',
          content: '正文',
          posterId: 'author',
          imageUrl: 'https://api.example.com/night-city.webp',
          tags: const ['诗歌'],
          updatedAt: DateTime.utc(2025),
        ),
      );
      expect((await history.list(audience: _ann)).single.blogId, 'night-city');

      // A runtime backend switch moves the namespace the rows are filed under:
      // the rows the new backend may show are not the rows the old one wrote
      // (ADR 0002). The history itself is the device's and stays - only what
      // it shows changes.
      await dropRemoteScope(locator);
      await openScope(other);
      expect(await history.list(audience: _ann), isEmpty);
    },
  );

  test('dropping a scope that is not there is not an error', () async {
    // A launch without a backend has no remote scope, and a rollback that
    // has already dropped it must not fail on the second drop.
    await expectLater(dropRemoteScope(locator), completes);
  });

  test('the registry follows the origin the scope was built for', () async {
    await openScope(origin);
    expect(
      registry.source(ContentSourceId.nowave)!.namespace,
      ContentSourceRegistry.forLaunch(
        apiOrigin: origin,
      ).source(ContentSourceId.nowave)!.namespace,
    );

    // The next scope is built for another origin, and the registry's remote
    // entry moves with it: the namespace the source line prints is the
    // namespace the new stores are filed under.
    await dropRemoteScope(locator);
    await openScope(other);
    expect(
      registry.source(ContentSourceId.nowave)!.namespace,
      ContentSourceRegistry.forLaunch(
        apiOrigin: other,
      ).source(ContentSourceId.nowave)!.namespace,
    );
    // The device sources do not move.
    expect(registry.source(ContentSourceId.local), isNotNull);
  });

  test('a second remote scope is refused', () async {
    // Two scopes at once would mean two origins live at the same time - two
    // sessions, two clients, two namespaces - and ADR 0012 allows one.
    // GetIt only guards the duplicate name with an assertion, which a
    // release build does not run.
    await openScope(origin);

    await expectLater(openScope(other), throwsStateError);

    // The scope that was already there is untouched.
    expect(locator.isRegistered<NowaveSessionManager>(), isTrue);
    expect(
      registry.source(ContentSourceId.nowave)!.origin,
      origin,
      reason: 'the refused scope did not move the registry',
    );
  });

  test('the coordinator is the root`s, and outlives the scope', () async {
    await openScope(origin);
    // The switch service lives in the scope it replaces, so the "one switch
    // at a time" rule cannot live there: a successful switch throws the
    // scope away, and the rule has to outlive it.
    final coordinator = locator<BackendSwitchCoordinator>();
    expect(
      identical(
        locator<BackendSwitchService>(),
        locator<BackendSwitchService>(),
      ),
      isTrue,
      reason: 'the service is one instance inside the scope',
    );

    await dropRemoteScope(locator);
    await openScope(other);

    expect(
      identical(locator<BackendSwitchCoordinator>(), coordinator),
      isTrue,
      reason:
          'the coordinator is the root`s, so the next scope finds the '
          'same one',
    );
    expect(
      identical(
        locator<BackendSwitchService>(),
        locator<BackendSwitchService>(),
      ),
      isTrue,
    );
  });

  test('the coordinator knows which origin the app is on', () async {
    await openScope(origin);
    expect(locator<BackendSwitchCoordinator>().currentOrigin, origin);

    // A switch that was rolled back leaves the app on the previous origin,
    // and the rebuild tells the coordinator about it.
    await dropRemoteScope(locator);
    await openScope(other);
    expect(locator<BackendSwitchCoordinator>().currentOrigin, other);
  });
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
