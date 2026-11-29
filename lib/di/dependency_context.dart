import 'dart:io';

import 'package:belog/boot/boot_mode.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:get_it/get_it.dart';

/// What every feature module needs from the composition root.
///
/// `initDependencies` builds these once - the opened database, the validated
/// API origin and the one authenticated client with its session - and hands
/// the same instances to each module. A module never opens storage or builds
/// its own authenticated client: two session managers would refresh the same
/// rotating refresh token independently, which revokes the whole session
/// family (see docs/session-lifecycle.md).
class DependencyContext {
  /// A boot with no-wave wired.
  const DependencyContext({
    required this.database,
    required this.apiBaseUrl,
    required this.apiClient,
    required this.sessionManager,
    required this.documentsDirectory,
    required this.connectionChecker,
    this.mode = BootMode.nowave,
  });

  /// A boot where no backend was compiled in (`BootMode.localOnly`).
  ///
  /// The no-wave members throw when read. That is deliberate: a local-only boot
  /// has no client and no session, and a factory that asks for one would
  /// otherwise get a null it can dereference later. Throwing here names the
  /// mistake at the registration that made it, and
  /// `test/unit/di/local_only_boot_test.dart` proves every module a local-only
  /// boot registers resolves without touching one.
  DependencyContext.localOnly({
    required this.database,
    required this.documentsDirectory,
    required this.connectionChecker,
  }) : mode = BootMode.localOnly,
       _apiBaseUrl = null,
       _apiClient = null,
       _sessionManager = null;

  final BootMode mode;

  /// The app's one SQLite database (`belog.sqlite`).
  final AppDatabase database;

  final Uri? _apiBaseUrl;

  /// The validated API origin, without the `/api/v1` prefix.
  ///
  /// Non-null whenever [mode] is [BootMode.nowave].
  Uri get apiBaseUrl => _apiBaseUrl ?? _nowaveOnly('apiBaseUrl');

  final NowaveApiClient? _apiClient;

  /// The authenticated client every `/me` route goes through.
  NowaveApiClient get apiClient => _apiClient ?? _nowaveOnly('apiClient');

  final NowaveSessionManager? _sessionManager;

  /// The restored session; also the identity fence for account-scoped work.
  NowaveSessionManager get sessionManager =>
      _sessionManager ?? _nowaveOnly('sessionManager');

  /// The app's documents folder; the publish queue keeps cover copies here.
  final Directory documentsDirectory;

  /// Reachability of the configured backend: a factory in a no-wave boot (the
  /// release check decides), an always-offline checker in a local-only boot so
  /// a repository that asks still gets a coherent answer.
  final ConnectionChecker connectionChecker;

  /// Whether no-wave features are wired for this boot.
  ///
  /// Modules use this to choose *what to register*, never to choose a weaker
  /// check inside a registration: a local-only boot registers nothing that
  /// signs in, and a no-wave boot registers everything as before.
  bool get isNowaveEnabled => mode == BootMode.nowave;

  Never _nowaveOnly(String member) => throw StateError(
    'DependencyContext.$member was requested during a local-only boot: no '
    'API_BASE_URL was compiled in, so no no-wave member exists. Register the '
    'feature only when `context.isNowaveEnabled` is true.',
  );
}

/// Registers one feature's types on a container.
///
/// Every module only *registers*: factories and lazy singletons resolve their
/// collaborators when they are first asked for, never while the module runs.
/// That is what keeps the modules independent of each other's order -
/// `test/unit/di/app_modules_test.dart` registers them in reverse and still
/// resolves every type.
typedef DependencyModule =
    void Function(GetIt locator, DependencyContext context);
