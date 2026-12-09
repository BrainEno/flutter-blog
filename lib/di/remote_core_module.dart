import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:belog/di/safe_dispose.dart';
import 'package:get_it/get_it.dart';

/// The origin-bound half of the app-wide state: the client, the session and
/// the signed-in user.
///
/// These live in the disposable remote scope (ADR 0012), because each of them
/// belongs to the origin the app is talking to:
///
/// * the client and the session were issued by that origin, and a session
///   that survived a switch would send one backend's tokens to another;
/// * the signed-in user belongs to the account that origin knows about, so a
///   switch that left the old user on screen would show a session that is
///   gone.
///
/// The device half - the database, the theme, the language, the Local
/// library, the reader's own choices and the reading history - is in
/// `core_module.dart`, because none of it belongs to an origin. The two
/// halves meet in exactly one place: the [DeviceIdentityBridge], which
/// publishes this origin's account into the device's own copy of the
/// identity, so the device's per-account rows follow the account without the
/// device half ever holding anything this scope owns.
///
/// The bridge is registered once, in the root container, and this scope
/// resolves that one instance: the port is the device's, and only the
/// account that travels through it is the origin's.
void registerRemoteCoreModule(GetIt locator, DependencyContext context) {
  // One instance behind two registrations: a bloc that fences its writes through
  // the interface and a repository that restores through the manager must be
  // watching the same `identityChanges`, not two copies of it.
  final identity = context.sessionManager;
  locator
    ..registerLazySingleton(() => context.apiClient)
    ..registerLazySingleton(() => context.sessionManager)
    // What a page-scoped bloc needs from that manager: the identity signal, not
    // its restore/persist surface. The route resolves this to fence a write, so a
    // usecase no longer has to carry it (ADR 0010 补记 4 - smuggling it through a
    // usecase's constructor is how `core/nowave/` got into `domain/`).
    ..registerLazySingleton<NowaveSessionIdentity>(() => identity)
    // The bridge to the device half: the device's reading history is filed
    // per account, and the account belongs to this scope - which a runtime
    // backend switch throws away. The device keeps its own copy of the
    // account, and this is what publishes into it.
    //
    // The bridge itself is registered in the root container
    // (`core_module.dart`), because it is the device half's port: it is
    // registered *once*, for the whole container, and this scope resolves
    // that instance. Registering a second bridge of the same type here would
    // shadow the root's, and the origin's cubit would publish into a port
    // the device half never sees.
    ..registerLazySingleton(
      () => AppUserCubit(listener: locator<DeviceIdentityBridge>()),
      dispose: (cubit) => disposeSafely('the signed-in user', cubit.close),
    );
}
