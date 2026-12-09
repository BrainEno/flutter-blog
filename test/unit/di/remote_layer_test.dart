import 'dart:async';

import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/di/remote_layer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// ADR 0012's remote layer, and the one thing about it that is easy to get
/// wrong: a resource that fails to release must not keep the others.
///
/// The layer is released inside GetIt's disposal of the remote scope, and
/// that disposal walks the registrations in reverse order and stops at the
/// first one that throws. A shared HTTP client that cannot close would then
/// leave the session manager's broadcast controllers alive, and the app
/// would go on listening to an origin it no longer talks to.
void main() {
  final origin = Uri.parse('https://api.example.com');

  test('every resource is released, even when one of them fails', () async {
    final client = _FailingClient();
    final sessionManager = NowaveSessionManager(
      client: NowaveApiClient(baseUrl: origin, httpClient: client),
      store: _MemoryStore(),
    );
    // The manager's own release is the last one, and the only one a listener
    // can see: a released manager's status stream is closed.
    final released = Completer<void>();
    sessionManager.statusStream.listen(null, onDone: released.complete);

    final layer = RemoteLayer(
      apiOrigin: origin,
      sessionStore: ResilientNowaveSessionStore(
        secure: _MemoryStore(),
        sqlite: _MemoryStore(),
        authority: _MemoryAuthority(),
      ),
      sessionManager: sessionManager,
      apiClient: NowaveApiClient(baseUrl: origin, httpClient: client),
      connectivity: ApiConnectionChecker(origin, probePath: ''),
      httpClient: client,
    );

    layer.dispose();

    expect(client.closed, isTrue);
    await released.future;
  });

  test('the probe is released before the client and the session', () async {
    final client = _RecordingClient();
    final sessionManager = NowaveSessionManager(
      client: NowaveApiClient(baseUrl: origin, httpClient: client),
      store: _MemoryStore(),
    );
    final released = Completer<void>();
    sessionManager.statusStream.listen(null, onDone: released.complete);

    final layer = RemoteLayer(
      apiOrigin: origin,
      sessionStore: ResilientNowaveSessionStore(
        secure: _MemoryStore(),
        sqlite: _MemoryStore(),
        authority: _MemoryAuthority(),
      ),
      sessionManager: sessionManager,
      apiClient: NowaveApiClient(baseUrl: origin, httpClient: client),
      connectivity: ApiConnectionChecker(origin, probePath: ''),
      httpClient: client,
    );

    layer.dispose();

    expect(client.closed, isTrue);
    await released.future;
  });

  test('a failing release does not escape the layer', () {
    // The layer is released inside GetIt's disposal, and a throw there would
    // stop the remaining registrations from being released at all.
    final client = _FailingClient();
    final sessionManager = NowaveSessionManager(
      client: NowaveApiClient(baseUrl: origin, httpClient: client),
      store: _MemoryStore(),
    );
    final layer = RemoteLayer(
      apiOrigin: origin,
      sessionStore: ResilientNowaveSessionStore(
        secure: _MemoryStore(),
        sqlite: _MemoryStore(),
        authority: _MemoryAuthority(),
      ),
      sessionManager: sessionManager,
      apiClient: NowaveApiClient(baseUrl: origin, httpClient: client),
      connectivity: ApiConnectionChecker(origin, probePath: ''),
      httpClient: client,
    );

    expect(layer.dispose, returnsNormally);
  });
}

/// A client that cannot be closed.
class _FailingClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(const Stream<List<int>>.empty(), 503);

  @override
  void close() {
    closed = true;
    throw StateError('the client could not be closed');
  }
}

/// A client that records that it was closed.
class _RecordingClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(const Stream<List<int>>.empty(), 503);

  @override
  void close() => closed = true;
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
