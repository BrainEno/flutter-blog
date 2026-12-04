import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/app_preferences_module.dart';
import 'package:belog/di/auth_module.dart';
import 'package:belog/di/authors_module.dart';
import 'package:belog/di/blog_module.dart';
import 'package:belog/di/categories_module.dart';
import 'package:belog/di/comments_module.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/di/editor_module.dart';
import 'package:belog/di/inbox_module.dart';
import 'package:belog/di/local_library_module.dart';
import 'package:belog/di/publish_queue_module.dart';
import 'package:belog/di/user_module.dart';
import 'package:get_it/get_it.dart';

/// A module that a launch can build from an open database alone.
///
/// The shape [SourceModule.withDatabase] takes; `AppDatabase` is the only
/// collaborator a device feature is allowed to need.
typedef DatabaseModule = void Function(GetIt locator, AppDatabase database);

/// A module that exists because one content source exists.
///
/// This is P0-2's second half. Before it, "which repositories does this launch
/// get" was answered by two hand-maintained lists: `appModules` for a launch
/// with a backend, and the body of `registerLocalOnlyModules` for a launch
/// without one. Nothing connected the two, so a device-only feature added to
/// one list was simply absent in the other launch - and the way that showed up
/// was a missing button offline or a red screen online, never a failing test.
///
/// Now a feature declares its source once and both launch shapes are derived
/// from the registry the same parsed origin produced (ADR 0009). A new source
/// adds rows here; it does not add a branch to the composition root.
///
/// The two shapes are not decoration. [withContext] is what a launch holding a
/// whole [DependencyContext] registers; [withDatabase] is what a launch holding
/// only an open database can register. Pairing them in one row is what keeps
/// the offline story honest: a Local-source module without the device shape is
/// a feature that works only when a backend was compiled in, which is the
/// sentence this program exists to forbid - and
/// `test/unit/di/content_source_modules_test.dart` fails on it. A remote source
/// must *not* carry the device shape: registering it offline would put an
/// unconfigured client in the container instead of leaving the type absent.
class SourceModule {
  const SourceModule({
    required this.source,
    required this.name,
    required this.withContext,
    this.withDatabase,
  });

  /// The source whose presence makes these registrations exist.
  final ContentSourceId source;

  /// The feature's name, for diagnostics and for the guard that refuses two
  /// rows describing the same module.
  final String name;

  /// The registration for a launch that has a [DependencyContext].
  final DependencyModule withContext;

  /// The registration for a launch that only has the database, or `null` when
  /// this module cannot be built without a backend.
  final DatabaseModule? withDatabase;
}

/// Every source-owned module, in the order a launch registers them.
///
/// Order is for readable diffs, not correctness: modules only register lazy
/// singletons, so none resolves a collaborator while it registers.
const List<SourceModule> sourceModules = [
  SourceModule(
    source: ContentSourceId.local,
    name: 'appPreferences',
    withContext: registerAppPreferencesFromContext,
    withDatabase: registerAppPreferences,
  ),
  SourceModule(
    source: ContentSourceId.local,
    name: 'localLibrary',
    withContext: registerLocalLibraryFromContext,
    withDatabase: registerLocalLibraryModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'editor',
    withContext: registerEditorModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'auth',
    withContext: registerAuthModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'blog',
    withContext: registerBlogModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'comments',
    withContext: registerCommentsModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'authors',
    withContext: registerAuthorsModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'categories',
    withContext: registerCategoriesModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'user',
    withContext: registerUserModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'inbox',
    withContext: registerInboxModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'publishQueue',
    withContext: registerPublishQueueModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'core',
    withContext: registerCoreModule,
  ),
];

/// The names of the modules [registry]'s sources provide, in table order.
///
/// Split out from [appModulesFor] so a guard can ask "which features does this
/// launch get" without registering anything.
List<String> moduleNamesFor(ContentSourceRegistry registry) => [
  for (final module in sourceModules)
    if (registry.isActivated(module.source)) module.name,
];

/// The context-shaped registrations [registry]'s sources provide.
List<DependencyModule> appModulesFor(ContentSourceRegistry registry) => [
  for (final module in sourceModules)
    if (registry.isActivated(module.source)) module.withContext,
];

/// The device-shaped registrations [registry]'s sources provide.
///
/// A launch that gets this list has no [DependencyContext] to hand, which is
/// exactly why only a module that declared it can be built from the database
/// alone appears here. `!` on the field is not redundant: instance fields are
/// not null-promoted by a check in an `if`.
List<DatabaseModule> deviceModulesFor(ContentSourceRegistry registry) => [
  for (final module in sourceModules)
    if (registry.isActivated(module.source) && module.withDatabase != null)
      module.withDatabase!,
];
