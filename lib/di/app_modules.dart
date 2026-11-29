import 'package:belog/di/auth_module.dart';
import 'package:belog/di/authors_module.dart';
import 'package:belog/di/blog_module.dart';
import 'package:belog/di/categories_module.dart';
import 'package:belog/di/comments_module.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/di/editor_module.dart';
import 'package:belog/di/inbox_module.dart';
import 'package:belog/di/publish_queue_module.dart';
import 'package:belog/di/sources_module.dart';
import 'package:belog/di/user_module.dart';
import 'package:get_it/get_it.dart';

/// Aliases that make the modules order-independent.
///
/// `Self`-typed registrations resolve to the registered instance, so a module
/// asking for [NowaveSessionIdentity] gets the one session manager and a module
/// asking for [AppUserCubit] gets the one app-wide user state, whichever ran
/// first. They are registered after the modules so `core_module` has certainly
/// claimed the concrete types they alias.
void _registerAliases(GetIt locator) {
  // Only in a boot that has a session. In a local-only boot there is no
  // `NowaveSessionManager` to alias, and resolving this alias would throw.
  if (!locator.isRegistered<NowaveSessionIdentity>() &&
      locator.isRegistered<NowaveSessionManager>()) {
    locator.registerLazySingleton<NowaveSessionIdentity>(
      () => locator<NowaveSessionManager>(),
    );
  }
  if (!locator.isRegistered<AppUserCubit>()) {
    locator.registerLazySingleton<AppUserCubit>(() => AppUserCubit());
  }
}

/// Every feature module, in the order `initDependencies` registers them.
///
/// The order is kept stable for readable diffs, not for correctness: modules
/// only register factories and lazy singletons, so none of them resolves
/// anything while registering. The one eager registration -
/// `ConnectionChecker`, which owns the shared HTTP client - is made by the
/// composition root *before* these run, together with the two aliases the
/// sources module resolves through its own collaborators
/// ([NowaveSessionIdentity] and [AppUserCubit], both registered lazily by
/// `core_module` but needed by `sources_module`'s factories; aliases make the
/// sources module independent of registration order, which
/// `test/unit/di/app_modules_test.dart` checks by registering in reverse).
///
/// A module that needs a backend returns early when
/// `context.isNowaveEnabled` is false (see `DependencyContext.localOnly`), so
/// the same list serves both boot shapes: a local-only boot registers the
/// database, the device's own source and the app-wide state, and nothing else.
///
/// A new feature adds one file under `lib/di/` and one line here.
const List<DependencyModule> appModules = [
  registerEditorModule,
  registerAuthModule,
  registerBlogModule,
  registerCommentsModule,
  registerAuthorsModule,
  registerCategoriesModule,
  registerUserModule,
  registerInboxModule,
  registerPublishQueueModule,
  registerSourcesModule,
  registerCoreModule,
];

/// Registers [modules] (all of [appModules] by default) on [locator].
///
/// Registering the same module twice throws: GetIt refuses a second
/// registration of a type, which is how an accidental double wiring shows up.
void registerAppModules(
  GetIt locator,
  DependencyContext context, {
  List<DependencyModule> modules = appModules,
}) {
  for (final register in modules) {
    register(locator, context);
  }
  _registerAliases(locator);
}
