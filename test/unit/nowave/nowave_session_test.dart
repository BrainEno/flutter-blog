import 'dart:convert';
import 'dart:io';

import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class MemorySessionStore implements NowaveSessionStore {
  NowaveSessionData? stored;

  @override
  Future<NowaveSessionData?> read() async => stored;

  @override
  Future<void> write(NowaveSessionData session) async {
    stored = session;
  }

  @override
  Future<void> clear() async {
    stored = null;
  }
}

class _ThrowingClearStore extends MemorySessionStore {
  @override
  Future<void> clear() async => throw StateError('storage unavailable');
}

class _SignOutResultStore extends MemorySessionStore
    implements NowaveSessionSignOutStore {
  _SignOutResultStore(this.result);

  final SessionClearResult result;

  @override
  Future<SessionClearResult> clearForSignOut() async {
    await super.clear();
    return result;
  }
}

NowaveSessionData _session({
  String refreshToken = 'refresh-1',
  String userId = 'u1',
}) => NowaveSessionData(
  origin: 'https://api.example.invalid',
  userId: userId,
  email: 'user@example.invalid',
  accessToken: 'access-1',
  refreshToken: refreshToken,
  accessExpiresAt: DateTime.utc(2030),
  refreshExpiresAt: DateTime.utc(2030),
);

/// Session with explicit clock-relative expiries for the proactive
/// refresh tests.
NowaveSessionData _sessionExpiring({
  required DateTime accessExpiresAt,
  required DateTime refreshExpiresAt,
}) => NowaveSessionData(
  origin: 'https://api.example.invalid',
  userId: 'u1',
  email: 'user@example.invalid',
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  accessExpiresAt: accessExpiresAt,
  refreshExpiresAt: refreshExpiresAt,
);

NowaveTokenPair _tokens(String n) => NowaveTokenPair(
  accessToken: 'access-$n',
  refreshToken: 'refresh-$n',
  accessExpiresAt: DateTime.utc(2031),
  refreshExpiresAt: DateTime.utc(2031),
);

Map<String, dynamic> _tokenBody(String n) => <String, dynamic>{
  'accessToken': 'access-$n',
  'tokenType': 'Bearer',
  'accessExpiresAt': '2031-01-01T00:00:00.000Z',
  'refreshToken': 'refresh-$n',
  'refreshExpiresAt': '2031-01-01T00:00:00.000Z',
};

void main() {
  group('restore', () {
    test('a persisted session is loaded into memory', () async {
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(client: clientFor(), store: store);

      await manager.restore();

      expect(manager.currentSession?.userId, 'u1');
      expect(manager.accessToken, 'access-1');
    });

    test('a corrupt persisted session is dropped, not thrown', () async {
      final manager = NowaveSessionManager(
        client: clientFor(),
        store: _ThrowingStore(),
      );

      await manager.restore();

      expect(manager.currentSession, isNull);
    });
  });

  group('adoptSession / updateUserId', () {
    test('the token pair and identity are persisted', () async {
      final store = MemorySessionStore();
      final manager = NowaveSessionManager(client: clientFor(), store: store);

      await manager.adoptSession(_tokens('2'), email: 'a@b.c');
      await manager.updateUserId('u9');

      expect(manager.accessToken, 'access-2');
      expect(store.stored?.userId, 'u9');
      expect(store.stored?.email, 'a@b.c');
      expect(store.stored?.refreshToken, 'refresh-2');
    });

    test('a new address is persisted without ending the session', () async {
      final store = MemorySessionStore();
      final manager = NowaveSessionManager(client: clientFor(), store: store);
      await manager.adoptSession(_tokens('2'), email: 'a@b.c');
      final generation = manager.sessionGeneration;
      var notified = 0;
      final subscription = manager.identityChanges.listen((_) => notified++);
      addTearDown(subscription.cancel);

      await manager.updateEmail('new@b.c');

      // Same account, same token pair: only the address the app shows offline
      // changes, so screens bound to this session stay usable.
      expect(manager.currentSession?.email, 'new@b.c');
      expect(store.stored?.email, 'new@b.c');
      expect(manager.accessToken, 'access-2');
      expect(store.stored?.refreshToken, 'refresh-2');
      expect(manager.sessionGeneration, generation);
      expect(notified, 0);
    });

    test('without a session, or with no change, nothing is written', () async {
      final store = MemorySessionStore();
      final manager = NowaveSessionManager(client: clientFor(), store: store);

      await manager.updateEmail('new@b.c');
      expect(manager.currentSession, isNull);
      expect(store.stored, isNull);

      await manager.adoptSession(_tokens('2'), email: 'a@b.c');
      await manager.updateEmail('a@b.c');
      await manager.updateEmail('');
      expect(store.stored?.email, 'a@b.c');
    });
  });

  test(
    'identity changes synchronously on replacement and clear, not refresh',
    () async {
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(
        client: clientFor(body: _tokenBody('2')),
        store: store,
      );
      await manager.restore();
      final seen = <(String?, int)>[];
      final subscription = manager.identityChanges.listen((_) {
        seen.add((manager.activeUserId, manager.sessionGeneration));
      });
      addTearDown(subscription.cancel);
      final generation = manager.sessionGeneration;

      expect(await manager.refresh(), isTrue);
      expect(manager.sessionGeneration, generation);
      expect(seen, isEmpty);

      final adoption = manager.adoptSession(_tokens('3'), email: 'a@b.c');
      expect(seen, [('', generation + 1)]);
      await adoption;
      final update = manager.updateUserId('u1');
      expect(seen.last, ('u1', generation + 1));
      await update;
      final clearing = manager.clear();
      expect(seen.last, (null, generation + 2));
      await clearing;
    },
  );

  group('refresh', () {
    test('a successful rotation replaces the pair and persists it', () async {
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(
        client: clientFor(body: _tokenBody('2')),
        store: store,
      );
      await manager.restore();

      final ok = await manager.refresh();

      expect(ok, isTrue);
      expect(manager.accessToken, 'access-2');
      expect(manager.currentSession?.refreshToken, 'refresh-2');
      expect(store.stored?.refreshToken, 'refresh-2');
      // The identity is preserved across the rotation.
      expect(manager.currentSession?.userId, 'u1');
    });

    test('concurrent refreshes share ONE request (single flight)', () async {
      int refreshRequests = 0;
      final client = NowaveApiClient(
        baseUrl: Uri.parse('https://api.example.invalid'),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            refreshRequests++;
            // Keep the request in flight long enough to overlap.
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return http.Response(jsonEncode({'data': _tokenBody('2')}), 200);
          }
          return http.Response(jsonEncode({'data': null}), 200);
        }),
      );
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(client: client, store: store);
      await manager.restore();

      final results = await Future.wait([
        manager.refresh(),
        manager.refresh(),
        manager.refresh(),
      ]);

      expect(results, everyElement(isTrue));
      expect(
        refreshRequests,
        1,
        reason:
            'a second concurrent refresh would reuse the rotated '
            'token and revoke the whole session family',
      );
    });

    test('a second refresh after the first completes rotates again', () async {
      int refreshRequests = 0;
      String current = '1';
      final client = NowaveApiClient(
        baseUrl: Uri.parse('https://api.example.invalid'),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            refreshRequests++;
            current = '${current}x';
            return http.Response(
              jsonEncode({'data': _tokenBody(current)}),
              200,
            );
          }
          return http.Response(jsonEncode({'data': null}), 200);
        }),
      );
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(client: client, store: store);
      await manager.restore();

      expect(await manager.refresh(), isTrue);
      expect(await manager.refresh(), isTrue);

      expect(
        refreshRequests,
        2,
        reason:
            'the single-flight slot must be released when a rotation '
            'completes, or later expiries reuse a stale future',
      );
      expect(manager.accessToken, 'access-1xx');
    });

    test(
      'a rejected rotation clears the session and broadcasts sign-out',
      () async {
        final store = MemorySessionStore()..stored = _session();
        final manager = NowaveSessionManager(
          client: clientFor(status: 401, error: 'UNAUTHENTICATED'),
          store: store,
        );
        await manager.restore();
        final statuses = <NowaveAuthStatus>[];
        final sub = manager.statusStream.listen(statuses.add);

        final ok = await manager.refresh();
        // The broadcast controller delivers asynchronously; let the event
        // land before asserting on it.
        await Future<void>.delayed(Duration.zero);

        expect(ok, isFalse);
        expect(manager.currentSession, isNull);
        expect(store.stored, isNull);
        expect(statuses, [isA<NowaveAuthSignedOut>()]);
        await sub.cancel();
      },
    );

    test(
      'refreshing without a session reports failure without network',
      () async {
        final manager = NowaveSessionManager(
          client: clientFor(),
          store: MemorySessionStore(),
        );

        expect(await manager.refresh(), isFalse);
      },
    );
  });

  group('ensureFreshAccess', () {
    final now = DateTime.utc(2026, 1, 1);

    test('a fresh access token skips rotation entirely', () async {
      int refreshRequests = 0;
      final client = NowaveApiClient(
        baseUrl: Uri.parse('https://api.example.invalid'),
        httpClient: MockClient((request) async {
          refreshRequests++;
          return http.Response(jsonEncode({'data': null}), 200);
        }),
      );
      final store = MemorySessionStore()
        ..stored = _sessionExpiring(
          accessExpiresAt: now.add(const Duration(hours: 1)),
          refreshExpiresAt: now.add(const Duration(days: 30)),
        );
      final manager = NowaveSessionManager(
        client: client,
        store: store,
        now: () => now,
      );
      await manager.restore();

      expect(await manager.ensureFreshAccess(), isFalse);
      expect(refreshRequests, 0);
    });

    test('an access token inside the lead time rotates once', () async {
      final store = MemorySessionStore()
        ..stored = _sessionExpiring(
          accessExpiresAt: now.add(const Duration(seconds: 10)),
          refreshExpiresAt: now.add(const Duration(days: 30)),
        );
      final manager = NowaveSessionManager(
        client: clientFor(body: _tokenBody('2')),
        store: store,
        now: () => now,
      );
      await manager.restore();

      expect(await manager.ensureFreshAccess(), isTrue);
      expect(manager.accessToken, 'access-2');
      expect(store.stored?.refreshToken, 'refresh-2');
    });

    test(
      'an expired refresh token ends the session without any network call',
      () async {
        int requests = 0;
        final client = NowaveApiClient(
          baseUrl: Uri.parse('https://api.example.invalid'),
          httpClient: MockClient((request) async {
            requests++;
            return http.Response(jsonEncode({'data': null}), 200);
          }),
        );
        final store = MemorySessionStore()
          ..stored = _sessionExpiring(
            accessExpiresAt: now.add(const Duration(seconds: 10)),
            refreshExpiresAt: now.subtract(const Duration(minutes: 1)),
          );
        final manager = NowaveSessionManager(
          client: client,
          store: store,
          now: () => now,
        );
        await manager.restore();
        final statuses = <NowaveAuthStatus>[];
        final sub = manager.statusStream.listen(statuses.add);

        expect(await manager.ensureFreshAccess(), isFalse);
        await Future<void>.delayed(Duration.zero);

        expect(requests, 0);
        expect(manager.currentSession, isNull);
        expect(store.stored, isNull);
        expect(statuses, [isA<NowaveAuthSignedOut>()]);
        await sub.cancel();
      },
    );

    test('a network failure during the rotation keeps the session', () async {
      final client = NowaveApiClient(
        baseUrl: Uri.parse('https://api.example.invalid'),
        httpClient: MockClient((request) async {
          throw const SocketException('network unreachable');
        }),
      );
      final store = MemorySessionStore()
        ..stored = _sessionExpiring(
          accessExpiresAt: now.add(const Duration(seconds: 10)),
          refreshExpiresAt: now.add(const Duration(days: 30)),
        );
      final manager = NowaveSessionManager(
        client: client,
        store: store,
        now: () => now,
      );
      await manager.restore();
      final statuses = <NowaveAuthStatus>[];
      final sub = manager.statusStream.listen(statuses.add);

      expect(await manager.ensureFreshAccess(), isFalse);
      await Future<void>.delayed(Duration.zero);

      expect(manager.currentSession, isNotNull);
      expect(store.stored, isNotNull);
      expect(statuses, isEmpty);
      await sub.cancel();
    });
  });

  group('clear', () {
    test('drops the local session and broadcasts sign-out once', () async {
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(client: clientFor(), store: store);
      await manager.restore();
      final statuses = <NowaveAuthStatus>[];
      final sub = manager.statusStream.listen(statuses.add);

      await manager.clear();
      await manager.clear();

      expect(statuses, hasLength(1));
      expect(store.stored, isNull);
      await sub.cancel();
    });

    test('a plain store reports a clean sign-out', () async {
      final manager = NowaveSessionManager(
        client: clientFor(),
        store: MemorySessionStore()..stored = _session(),
      );
      await manager.restore();

      expect(await manager.clearForSignOut(), SessionClearResult.cleared);
      expect(manager.currentSession, isNull);
    });

    test('a failing plain store reports a failed sign-out', () async {
      final manager = NowaveSessionManager(
        client: clientFor(),
        store: _ThrowingClearStore()..stored = _session(),
      );
      await manager.restore();

      expect(await manager.clearForSignOut(), SessionClearResult.failed);
      // The user is signed out of this launch either way.
      expect(manager.currentSession, isNull);
    });

    test('a store with an explicit result passes it through', () async {
      final store = _SignOutResultStore(SessionClearResult.disowned)
        ..stored = _session();
      final manager = NowaveSessionManager(client: clientFor(), store: store);
      await manager.restore();

      expect(await manager.clearForSignOut(), SessionClearResult.disowned);
      expect(manager.currentSession, isNull);
    });
  });

  group('notifySignedIn', () {
    test('broadcasts the current user id', () async {
      final store = MemorySessionStore()..stored = _session();
      final manager = NowaveSessionManager(client: clientFor(), store: store);
      await manager.restore();
      final statuses = <NowaveAuthStatus>[];
      final sub = manager.statusStream.listen(statuses.add);

      manager.notifySignedIn();
      // The broadcast controller delivers asynchronously; let the event
      // land before asserting on it.
      await Future<void>.delayed(Duration.zero);

      expect(
        statuses.single,
        isA<NowaveAuthSignedIn>().having((s) => s.userId, 'userId', 'u1'),
      );
      await sub.cancel();
    });
  });

  group('copyWith', () {
    test('replaces only the given fields', () {
      final session = _session();
      final rotated = session.copyWith(
        accessToken: 'access-2',
        refreshToken: 'refresh-2',
      );

      expect(rotated.accessToken, 'access-2');
      expect(rotated.refreshToken, 'refresh-2');
      expect(rotated.userId, session.userId);
      expect(rotated.email, session.email);
      expect(rotated.accessExpiresAt, session.accessExpiresAt);
      expect(rotated.refreshExpiresAt, session.refreshExpiresAt);
    });
  });
}

class _ThrowingStore implements NowaveSessionStore {
  @override
  Future<NowaveSessionData?> read() async => throw StateError('corrupt');

  @override
  Future<void> write(NowaveSessionData session) async {}

  @override
  Future<void> clear() async {}
}

/// Convenience client builder with a canned /auth/refresh answer.
NowaveApiClient clientFor({
  Map<String, dynamic> body = const {},
  int status = 200,
  String error = 'UNKNOWN',
}) {
  return NowaveApiClient(
    baseUrl: Uri.parse('https://api.example.invalid'),
    httpClient: MockClient((request) async {
      if (status >= 400) {
        return http.Response(
          jsonEncode({
            'error': {'code': error, 'message': 'rejected'},
          }),
          status,
        );
      }
      return http.Response(jsonEncode({'data': body}), status);
    }),
  );
}
