// A persisted session belongs to the backend that issued it (ADR 0012).
//
// The bug this pins: the session record had no origin and lived under one
// global key, so a build pointed at another backend restored the previous
// backend's tokens and sent them there. Every case below is a way that record
// could be replayed, and each must end with no session loaded.

import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _origin = 'https://api.example.invalid';
const _otherOrigin = 'https://other.example.invalid';

class _Store implements NowaveSessionStore {
  _Store({this.stored});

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

class _FailingClearStore extends _Store {
  _FailingClearStore({super.stored});

  @override
  Future<void> clear() async => throw StateError('storage unavailable');
}

NowaveApiClient _clientFor(String base) => NowaveApiClient(
  baseUrl: Uri.parse(base),
  httpClient: MockClient((_) async => http.Response('{}', 200)),
);

NowaveSessionData _session({String? origin}) => NowaveSessionData(
  userId: 'u1',
  email: 'user@example.invalid',
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  accessExpiresAt: DateTime.utc(2030),
  refreshExpiresAt: DateTime.utc(2030),
  origin: origin,
);

void main() {
  group('restore is bound to the issuing backend', () {
    test('a session issued by this backend is restored', () async {
      final store = _Store(stored: _session(origin: _origin));
      final manager = NowaveSessionManager(
        client: _clientFor(_origin),
        store: store,
      );

      await manager.restore();

      expect(manager.currentSession?.userId, 'u1');
      expect(store.clears, 0);
    });

    test('a session from another backend is discarded and cleared', () async {
      final store = _Store(stored: _session(origin: _otherOrigin));
      final manager = NowaveSessionManager(
        client: _clientFor(_origin),
        store: store,
      );

      await manager.restore();

      expect(manager.currentSession, isNull);
      expect(store.stored, isNull);
      expect(store.clears, 1);
    });

    test('a legacy record without an origin is discarded', () async {
      final store = _Store(stored: _session());
      final manager = NowaveSessionManager(
        client: _clientFor(_origin),
        store: store,
      );

      await manager.restore();

      expect(manager.currentSession, isNull);
      expect(store.stored, isNull);
    });

    test('when the clear fails, the session stays unloaded', () async {
      final store = _FailingClearStore(stored: _session(origin: _otherOrigin));
      final manager = NowaveSessionManager(
        client: _clientFor(_origin),
        store: store,
      );

      await manager.restore();

      expect(manager.currentSession, isNull);
    });
  });

  test('signing in records this backend as the session origin', () async {
    final store = _Store();
    final manager = NowaveSessionManager(
      client: _clientFor(_origin),
      store: store,
    );

    final stored = await manager.adoptSession(
      NowaveTokenPair(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2030),
        refreshExpiresAt: DateTime.utc(2030),
      ),
      email: 'user@example.invalid',
    );

    expect(stored, isTrue);
    expect(store.stored?.origin, _origin);
  });

  test('the codec keeps the origin and reads a legacy record as unbound', () {
    final roundTripped = decodeNowaveSession(
      encodeNowaveSession(_session(origin: _origin)),
    );
    expect(roundTripped?.origin, _origin);

    final legacy = decodeNowaveSession(
      encodeNowaveSession(_session()).replaceAll(',"origin":null', ''),
    );
    expect(legacy, isNotNull);
    expect(legacy?.origin, isNull);
  });

  test('sessionOriginOf follows the storage namespace and never throws', () {
    expect(
      sessionOriginOf(Uri.parse('https://api.example.invalid/')),
      _origin,
    );
    expect(sessionOriginOf(Uri.parse('https://api.example.invalid')), _origin);
    // No scheme or authority: the namespace rule rejects it, the fallback
    // returns its text, and that text cannot equal a stored origin.
    final malformed = sessionOriginOf(Uri.parse('https//api.example.invalid'));
    expect(malformed, isNot(_origin));
  });
}
