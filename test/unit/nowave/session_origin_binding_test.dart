import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A session that names the origin that issued it (ADR 0012).
///
/// The bug this closes is not hypothetical: a build with a different
/// `API_BASE_URL`, installed over an older one, restored the old account's
/// tokens and sent them to the new server. The record now says where it
/// belongs, and a record that belongs somewhere else is refused.
class _Store implements NowaveSessionStore {
  _Store(this.stored);

  NowaveSessionData? stored;
  int clears = 0;
  int writes = 0;

  @override
  Future<NowaveSessionData?> read() async => stored;

  @override
  Future<void> write(NowaveSessionData session) async {
    writes++;
    stored = session;
  }

  @override
  Future<void> clear() async {
    clears++;
    stored = null;
  }
}

NowaveSessionData _session({String? origin}) => NowaveSessionData(
  userId: 'u1',
  email: 'user@example.invalid',
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  accessExpiresAt: DateTime.utc(2030),
  refreshExpiresAt: DateTime.utc(2030),
  origin: origin,
);

NowaveSessionManager _manager(_Store store, {String? origin}) =>
    NowaveSessionManager(
      client: NowaveApiClient(
        baseUrl: Uri.parse('https://api.example.com'),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      store: store,
      origin: origin,
    );

void main() {
  const current = 'https://api.example.com';
  const other = 'https://api-staging.example.com';

  test('a record from another origin is refused and removed', () async {
    final store = _Store(_session(origin: other));
    final manager = _manager(store, origin: current);

    await manager.restore();

    expect(manager.currentSession, isNull);
    expect(manager.accessToken, isNull);
    // The record is gone, so it cannot be restored by the next launch either.
    expect(store.stored, isNull);
    expect(store.clears, greaterThan(0));
  });

  test('a record of this origin is restored', () async {
    final store = _Store(_session(origin: current));
    final manager = _manager(store, origin: current);

    await manager.restore();

    expect(manager.currentSession, isNotNull);
    expect(manager.activeUserId, 'u1');
    // The record names this origin, so it is kept - a foreign record is
    // removed, this one is not - and it is not rewritten either.
    expect(store.clears, isZero);
    expect(store.writes, isZero);
    expect(store.stored?.origin, current);
  });

  test(
    'a record without an origin belongs to the build that reads it',
    () async {
      final store = _Store(_session());
      final manager = _manager(store, origin: current);

      await manager.restore();

      expect(manager.currentSession, isNotNull);
      // The attribution is written back, so the next launch can refuse it.
      expect(store.stored?.origin, current);
    },
  );

  test('an unbound manager restores whatever it finds', () async {
    final store = _Store(_session(origin: other));
    final manager = _manager(store);

    await manager.restore();

    expect(manager.currentSession, isNotNull);
    expect(store.stored?.origin, other);
  });

  test('a session written now names its origin', () async {
    final store = _Store(null);
    final manager = _manager(store, origin: current);

    final adopted = await manager.adoptSession(
      NowaveTokenPair(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2031),
        refreshExpiresAt: DateTime.utc(2031),
      ),
      email: 'user@example.invalid',
    );

    expect(adopted, isTrue);
    expect(store.stored?.origin, current);
  });

  test('the origin survives a write and a read', () {
    final encoded = encodeNowaveSession(_session(origin: current));
    final decoded = decodeNowaveSession(encoded);

    expect(decoded?.origin, current);
  });
}
