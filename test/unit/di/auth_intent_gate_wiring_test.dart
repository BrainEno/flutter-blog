import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/launch_storage.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:belog/di/remote_scope.dart';
import 'package:belog/features/auth/domain/auth_intent_gate.dart';
import 'package:belog/features/auth/domain/repositories/account_security_repository.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One intent gate for the whole app, and the boundary it draws.
///
/// The gate orders the intents that decide *who is signed in*: sign-in,
/// sign-up, sign-out. Two things have to agree about it, and neither can be
/// left to a comment:
///
/// * the sign-in path and the password path must use the **same** gate, or a
///   password change would believe it owns an account that a sign-in has
///   already taken away;
/// * the password path must **observe** the gate rather than take an intent
///   of its own - a password change does not decide who is signed in, and
///   taking an intent would cancel the sign-in that is on its way.
///
/// This file builds the real container (a real remote scope over a real
/// database) so the wiring is the thing under test, not a hand-made
/// imitation of it.
void main() {
  final origin = Uri.parse('https://api.example.com');

  late AppDatabase database;
  late Directory documents;
  late GetIt locator;
  late ContentSourceRegistry registry;
  late List<String> requests;
  late Completer<http.Response> putReply;
  late Completer<void> putStarted;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    documents = Directory.systemTemp.createTempSync('auth_gate_wiring');
    locator = GetIt.asNewInstance();
    registry = ContentSourceRegistry.forLaunch(apiOrigin: origin);
    requests = <String>[];
    putReply = Completer<http.Response>();
    putStarted = Completer<void>();
    registerLaunchStorage(locator, database);
    locator.registerSingleton<ContentSourceRegistry>(registry);
    registerCoreModule(locator, database);
  });

  tearDown(() async {
    await locator.reset();
    await database.close();
    documents.deleteSync(recursive: true);
  });

  /// The layer the remote scope is built on. The client answers the two
  /// calls the password flow makes - the identity preflight and the write -
  /// and refuses everything else.
  RemoteLayer layer() {
    final httpClient = MockClient((request) async {
      final path = request.url.path;
      requests.add('${request.method} $path');
      if (path == '/api/v1/health') {
        return http.Response('{}', 200);
      }
      if (path == '/api/v1/me') {
        return http.Response(
          jsonEncode({
            'data': {'id': 'user-a'},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (path == '/api/v1/me/password') {
        if (!putStarted.isCompleted) putStarted.complete();
        return putReply.future;
      }
      return http.Response(
        jsonEncode({
          'error': {'code': 'UNAUTHENTICATED', 'message': 'refused'},
        }),
        401,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final sessionManager = NowaveSessionManager(
      client: NowaveApiClient(baseUrl: origin, httpClient: httpClient),
      store: _MemoryStore(),
    );
    final connectivity = ApiConnectionChecker(
      origin,
      probePath: '/api/v1/health',
      clientFactory: () => httpClient,
    );
    return RemoteLayer(
      apiOrigin: origin,
      sessionStore: ResilientNowaveSessionStore(
        secure: _MemoryStore(),
        sqlite: _MemoryStore(),
        authority: _MemoryAuthority(),
      ),
      sessionManager: sessionManager,
      apiClient: NowaveApiClient(
        baseUrl: origin,
        authenticator: sessionManager,
        httpClient: httpClient,
      ),
      connectivity: connectivity,
      httpClient: httpClient,
    );
  }

  /// Opens the remote scope and signs an account in, so the account-bound
  /// writes have a session to be bound to.
  Future<int> openScopeWithSession() async {
    await registerRemoteScope(
      locator: locator,
      remote: layer(),
      apiOrigin: origin,
      database: database,
      documentsDirectory: documents,
      registry: registry,
      webBaseUrl: null,
    );
    final manager = locator<NowaveSessionManager>();
    await manager.adoptSession(
      NowaveTokenPair(
        accessToken: 'access-a',
        refreshToken: 'refresh-a',
        accessExpiresAt: DateTime.utc(2031),
        refreshExpiresAt: DateTime.utc(2031),
      ),
      email: 'a@example.invalid',
    );
    await manager.updateUserId('user-a');
    return manager.sessionGeneration;
  }

  test('the container holds exactly one intent gate', () async {
    await openScopeWithSession();

    expect(locator.isRegistered<AuthIntentGate>(), isTrue);
    expect(
      identical(locator<AuthIntentGate>(), locator<AuthIntentGate>()),
      isTrue,
    );
  });

  test('the sign-in path takes its intent on that gate', () async {
    await openScopeWithSession();
    final gate = locator<AuthIntentGate>();
    final bloc = locator<AuthBloc>();
    expect(gate.current, 0, reason: 'nothing has been tried yet');

    bloc.add(AuthLogin(email: 'b@example.invalid', password: 'secret'));
    await bloc.stream.firstWhere(
      (state) => state is AuthFailure || state is AuthSuccess,
    );

    expect(
      gate.current,
      greaterThan(0),
      reason:
          'the bloc took an intent on the app-wide gate, so the password '
          'path and the sign-in path are talking about the same account',
    );
    await bloc.close();
  });

  test(
    'a sign-in that starts during a password change stops the write',
    () async {
      final generation = await openScopeWithSession();
      final repository = locator<AccountSecurityRepository>();
      final gate = locator<AuthIntentGate>();

      final pending = repository.changePassword(
        expectedUserId: 'user-a',
        expectedSessionGeneration: generation,
        currentPassword: 'current password',
        newPassword: 'a new password',
      );
      await putStarted.future;

      // The sign-in starts while the write is in flight. The session has not
      // changed yet, so the generation alone would let the write land on the
      // account the reader is already leaving.
      gate.begin();
      putReply.complete(
        http.Response(
          jsonEncode({
            'data': {'ok': true},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );

      final failure = (await pending).fold<Failure?>(
        (error) => error,
        (_) => null,
      );
      expect(
        failure?.code,
        'auth.sessionChanged',
        reason: 'the write was made for an account the app is leaving',
      );
    },
  );

  test('a password change does not cancel a sign-in on its way', () async {
    final generation = await openScopeWithSession();
    final repository = locator<AccountSecurityRepository>();
    final gate = locator<AuthIntentGate>();

    // A sign-in is on its way: it has taken an intent of its own.
    gate.begin();
    final before = gate.current;

    final pending = repository.changePassword(
      expectedUserId: 'user-a',
      expectedSessionGeneration: generation,
      currentPassword: 'current password',
      newPassword: 'a new password',
    );
    await putStarted.future;
    putReply.complete(
      http.Response(
        jsonEncode({
          'data': {'ok': true},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    );

    expect((await pending).isRight(), isTrue);
    expect(
      gate.current,
      before,
      reason:
          'the change observed the gate instead of taking an intent: a '
          'password change must not cancel a sign-in',
    );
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
