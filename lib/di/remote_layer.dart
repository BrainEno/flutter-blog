import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/network/api_connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/resilient_nowave_session_store.dart';
import 'package:belog/core/nowave/secure_nowave_session_store.dart';
import 'package:belog/core/nowave/session_store_migration.dart';
import 'package:belog/core/nowave/sqlite_nowave_session_store.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:http/http.dart' as http;

/// The remote layer: everything that talks to one backend origin.
///
/// The session store, the shared HTTP client, the connectivity probe and the
/// session manager are one thing and not four: the client authenticates
/// through the manager, the manager persists through the store, and the probe
/// reports on the same origin. Two managers would refresh the same rotating
/// refresh token independently, which revokes the whole session family.
///
/// A runtime backend switch (ADR 0012) builds a second one and throws the
/// first away, so the unit that has to be replaceable is the unit that was
/// built.
class RemoteLayer {
  const RemoteLayer({
    required this.apiOrigin,
    required this.sessionStore,
    required this.sessionManager,
    required this.apiClient,
    required this.connectivity,
    required this.httpClient,
  });

  /// The origin this layer talks to.
  final Uri apiOrigin;

  final ResilientNowaveSessionStore sessionStore;
  final NowaveSessionManager sessionManager;
  final NowaveApiClient apiClient;
  final ApiConnectionChecker connectivity;
  final http.Client httpClient;

  /// Releases the shared HTTP client, the probe and the session manager.
  ///
  /// The session manager is part of this: it owns two broadcast controllers,
  /// and a container that is replaced (a runtime backend switch, ADR 0012)
  /// has to leave no listener of the old origin behind.
  ///
  /// Every resource is asked to release, even when one of them fails. The
  /// layer is released inside GetIt's disposal of the remote scope, and that
  /// disposal walks the registrations in reverse order and *stops* at the
  /// first one that throws - so a probe that cannot close would keep the
  /// session manager's controllers and the shared client alive, and the app
  /// would go on listening to an origin it no longer talks to.
  ///
  /// The failures are logged, not raised: this runs inside a disposal, and
  /// the point of the per-resource release is that the rest of the layer is
  /// still released.
  void dispose() {
    _release('the connection probe', connectivity.close);
    _release('the HTTP client', httpClient.close);
    _release('the session manager', sessionManager.dispose);
  }

  /// Releases one resource, and keeps going when it fails.
  void _release(String what, void Function() release) {
    try {
      release();
    } catch (error, stackTrace) {
      AppLogger.error(
        'releasing $what failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}

/// Opens the remote layer for [apiOrigin].
///
/// The session lives in the platform secure storage (issue #46); the
/// SQLite-backed store remains as the migration source and the fallback when
/// the secure store is unavailable. The migration is the verifying one: the
/// copy is read back before the legacy row is removed, so an unreadable
/// keychain cannot lose the session.
///
/// The probe's path is the source's, not this layer's: the shape of one
/// backend's URL layout belongs to the source that owns it (ADR 0003).
Future<RemoteLayer> openRemoteLayer({
  required Uri apiOrigin,
  required AppDatabase database,
  required String probePath,
}) async {
  final sessionStore = await openSessionStore(
    legacy: SqliteNowaveSessionStore(database),
    secure: const SecureNowaveSessionStore(),
    canary: const SecureNowaveSessionStore(
      key: SecureNowaveSessionStore.canaryKey,
    ),
    authority: SqliteSessionAuthorityStore(database),
  );
  final connectivity = ApiConnectionChecker(apiOrigin, probePath: probePath);
  final httpClient = http.Client();
  final sessionManager = NowaveSessionManager(
    client: NowaveApiClient(
      baseUrl: apiOrigin,
      httpClient: httpClient,
      connectivityEvidence: connectivity,
    ),
    store: sessionStore,
    // The session names the origin that issued it, so a build pointed at
    // another backend refuses the record instead of sending one backend's
    // tokens to another (ADR 0012).
    origin: contentSourceNamespaceFor(
      id: ContentSourceId.nowave,
      origin: apiOrigin,
    ),
  );
  final apiClient = NowaveApiClient(
    baseUrl: apiOrigin,
    authenticator: sessionManager,
    httpClient: httpClient,
    connectivityEvidence: connectivity,
  );
  await sessionManager.restore();
  return RemoteLayer(
    apiOrigin: apiOrigin,
    sessionStore: sessionStore,
    sessionManager: sessionManager,
    apiClient: apiClient,
    connectivity: connectivity,
    httpClient: httpClient,
  );
}
