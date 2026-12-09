// The module set is a projection of the content sources; see
// `content_source_modules.dart` for the table it is projected from.
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:get_it/get_it.dart';

/// The modules a launch with every declared source present registers.
///
/// Derived from [sourceModules] and a registry, not maintained here: this list
/// used to be the second of two hand-written lists (the other was the body of
/// `registerLocalOnlyModules`), and nothing linked them, so a feature could be
/// wired for one launch shape and missing from the other. Use
/// [deviceModulesFor] and [remoteModulesFor] with the launch's own registry -
/// that is what `initDependencies` does - and treat these only as the
/// full-app view the module-order and no-overlap tests walk through.
final List<DatabaseModule> deviceModules = deviceModulesFor(_everySource);

/// The origin-bound half of [deviceModules]'s sibling: the modules that live
/// in the disposable remote scope.
final List<DependencyModule> remoteModules = remoteModulesFor(_everySource);

/// A registry with every declared source in it, for the lists above.
///
/// The origin is a placeholder: nothing resolves it, and
/// `ContentSourceRegistry.forLaunch` only needs a *valid* one to publish the
/// no-wave source. A real launch never uses this - it passes its own.
final ContentSourceRegistry _everySource = ContentSourceRegistry.forLaunch(
  apiOrigin: Uri.parse('https://wiring-check.example.invalid'),
);

/// Registers the device modules in the root container.
///
/// The device half of the launch: the modules whose rows belong to the device
/// and not to an origin. They live in the root container because they outlive
/// a runtime backend switch (ADR 0012) - the theme, the language, the Local
/// library, the reader's own choices and the registry of unsaved buffers are
/// the same before and after a switch.
///
/// The list is required rather than defaulted so a caller must say which
/// sources it is assembling for. Registering the same module twice throws -
/// GetIt refuses a second registration of a type - which is how an
/// accidental double wiring shows up.
void registerDeviceModules(
  GetIt locator,
  AppDatabase database, {
  required List<DatabaseModule> modules,
}) {
  for (final register in modules) {
    register(locator, database);
  }
}

/// Registers the remote modules in the disposable remote scope.
///
/// The origin half of the launch: the modules that talk to one backend. They
/// are registered inside the scope a runtime backend switch throws away and
/// builds again for the new origin, so everything they hold - the client,
/// the session and the stores filed under the origin's namespace - is
/// replaced with the origin.
void registerRemoteModules(
  GetIt locator,
  DependencyContext context, {
  required List<DependencyModule> modules,
}) {
  for (final register in modules) {
    register(locator, context);
  }
}
