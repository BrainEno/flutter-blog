import 'dart:io';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:belog/di/remote_scope.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Who owns the bridge between the origin's identity and the device's.
///
/// The bridge is the one thing that crosses the line between the two halves
/// of the container (ADR 0012). The account belongs to the origin, but the
/// rows it files - the reading history and the marks that go with it - belong
/// to the device, and the device half outlives the origin.
///
/// So the bridge is registered **once, in the root container**, and the
/// remote scope resolves that instance. If the remote scope registered a
/// bridge of its own, it would shadow the root's: the origin's cubit would
/// publish into a port the device half never sees, the account would appear
/// to arrive, and the device's own copy would never learn of it.
///
/// GetIt has no public API that asks which scope owns an instance, so this
/// test asserts ownership by what it can observe: the instance a resolution
/// finds, and whether a scope rebuild replaces it.
void main() {
  final origin = Uri.parse('https://api.example.com');
  final other = Uri.parse('https://api-staging.example.com');

  late AppDatabase database;
  late Directory documents;
  late GetIt locator;
  late ContentSourceRegistry registry;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    documents = Directory.systemTemp.createTempSync('bridge_scope_test');
    locator = GetIt.asNewInstance();
    registry = ContentSourceRegistry.forLaunch(apiOrigin: origin);
    registerLaunchStorage(locator, database);
    locator.registerSingleton<ContentSourceRegistry>(registry);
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

  test('the bridge is the root container\'s, before any scope exists', () {
    // The port is the device half's, so the device half registers it.
    expect(locator.isRegistered<DeviceIdentityBridge>(), isTrue);

    // And it publishes into the device's own copy of the identity - the one
    // the reading history is filed under.
    final identity = locator<DeviceIdentity>();
    expect(identity.userId, isNull);
    locator<DeviceIdentityBridge>().onAccountChanged('ann');
    expect(identity.userId, 'ann');
  });

  test(
    'the remote scope resolves the root bridge, not one of its own',
    () async {
      // The instance the root holds.
      final rootBridge = locator<DeviceIdentityBridge>();

      await openScope(origin);

      // A resolution from inside the scope walks outwards, and finds the
      // root's instance: the scope registered no bridge of its own. Were it to
      // register one, this would be a *different* instance - the shadowing
      // that would leave the device's copy of the identity empty.
      expect(identical(locator<DeviceIdentityBridge>(), rootBridge), isTrue);
    },
  );

  test(
    'the origin publishes through the root bridge into the device copy',
    () async {
      await openScope(origin);

      final identity = locator<DeviceIdentity>();
      expect(identity.userId, isNull);

      // The origin's cubit is the publisher; the bridge it holds is the root's.
      locator<AppUserCubit>().updateUser(
        User(
          id: 'ann',
          email: 'ann@example.com',
          name: 'Ann',
          updatedAt: DateTime.utc(2025),
        ),
      );

      // The device's own copy learned the account, so the reading history
      // filed under it follows the account.
      expect(identity.userId, 'ann');
    },
  );

  test(
    'dropping the scope leaves no bridge behind, and keeps the root one',
    () async {
      final rootBridge = locator<DeviceIdentityBridge>();
      await openScope(origin);

      await dropRemoteScope(locator);

      // The bridge is the device's, so the scope's disposal cannot take it
      // away - and it is still the very same instance.
      expect(locator.isRegistered<DeviceIdentityBridge>(), isTrue);
      expect(identical(locator<DeviceIdentityBridge>(), rootBridge), isTrue);
    },
  );

  test('a rebuilt scope resolves the same bridge, not a fresh one', () async {
    final rootBridge = locator<DeviceIdentityBridge>();

    await openScope(origin);
    await dropRemoteScope(locator);
    await openScope(other);

    // The new origin publishes into the same port the old one did. A bridge
    // built per scope would make this a different instance, and the device
    // half would have no single port to read.
    expect(identical(locator<DeviceIdentityBridge>(), rootBridge), isTrue);
  });

  test(
    'the account is cleared with the origin, through the root bridge',
    () async {
      await openScope(origin);

      final identity = locator<DeviceIdentity>();
      locator<AppUserCubit>().updateUser(
        User(
          id: 'ann',
          email: 'ann@example.com',
          name: 'Ann',
          updatedAt: DateTime.utc(2025),
        ),
      );
      expect(identity.userId, 'ann');

      // The origin is gone, so the account goes with it: the device half must
      // not keep answering for an account the new origin does not know.
      await dropRemoteScope(locator);
      expect(identity.userId, isNull);
      // And the port is still the device's.
      expect(locator.isRegistered<DeviceIdentityBridge>(), isTrue);
    },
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
