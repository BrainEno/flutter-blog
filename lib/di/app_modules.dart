// The module set is a projection of the content sources; see
// `content_source_modules.dart` for the table it is projected from.
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:get_it/get_it.dart';

/// The modules a launch with every declared source present registers.
///
/// Derived from [sourceModules] and a registry, not maintained here: this list
/// used to be the second of two hand-written lists (the other was the body of
/// `registerLocalOnlyModules`), and nothing linked them, so a feature could be
/// wired for one launch shape and missing from the other. Use [appModulesFor]
/// with the launch's own registry - that is what `initDependencies` does - and
/// treat this only as the full-app view the module-order and no-overlap tests
/// walk through.
final List<DependencyModule> appModules = appModulesFor(_everySource);

/// A registry with every declared source in it, for [appModules] above.
///
/// The origin is a placeholder: nothing resolves it, and
/// `ContentSourceRegistry.forLaunch` only needs a *valid* one to publish the
/// no-wave source. A real launch never uses this - it passes its own.
final ContentSourceRegistry _everySource = ContentSourceRegistry.forLaunch(
  apiOrigin: Uri.parse('https://wiring-check.example.invalid'),
);

/// Registers [modules] on [locator].
///
/// The list is required rather than defaulted to [appModules] on purpose: a
/// caller must say which sources it is assembling for. Registering the same
/// module twice throws - GetIt refuses a second registration of a type - which
/// is how an accidental double wiring shows up.
void registerAppModules(
  GetIt locator,
  DependencyContext context, {
  required List<DependencyModule> modules,
}) {
  for (final register in modules) {
    register(locator, context);
  }
}
