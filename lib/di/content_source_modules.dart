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
import 'package:belog/di/remote_core_module.dart';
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
/// get" was answered by two hand-maintained lists: the full launch's module
/// list, and the body of `registerLocalOnlyModules` for a launch without a
/// backend. Nothing connected the two, so a device-only feature added to
/// one list was simply absent in the other launch - and the way that showed up
/// was a missing button offline or a red screen online, never a failing test.
///
/// Now a feature declares its source once and both launch shapes are derived
/// from the registry the same parsed origin produced (ADR 0009). A new source
/// adds rows here; it does not add a branch to the composition root.
///
/// The two shapes are not decoration, and they are not decoration of each
/// other either - they are two different containers. [withDatabase] is what
/// a device module registers, in the *root* container, because its rows
/// belong to the device and not to an origin. [withContext] is what a
/// remote module registers, in the *disposable* remote scope, because it
/// talks to one origin and a runtime backend switch replaces that scope whole
/// (ADR 0012). Pairing them in one row is what keeps the offline story
/// honest: a Local-source module without the device shape is a feature that
/// works only when a backend was compiled in, which is the sentence this
/// program exists to forbid - and
/// `test/unit/di/content_source_modules_test.dart` fails on it. A remote
/// source must *not* carry the device shape: registering it offline would
/// put an unconfigured client in the container instead of leaving the type
/// absent.
class SourceModule {
  const SourceModule({
    required this.source,
    required this.name,
    this.withDatabase,
    this.withContext,
  });

  /// The source whose presence makes these registrations exist.
  final ContentSourceId source;

  /// The feature's name, for diagnostics and for the guard that refuses two
  /// rows describing the same module.
  final String name;

  /// The device registration: the root container's.
  ///
  /// Only a device module has one. It is registered in the root container,
  /// so it outlives a runtime backend switch - which is the point of the
  /// split.
  final DatabaseModule? withDatabase;

  /// The origin registration: the disposable remote scope's.
  ///
  /// Only a remote module has one. It is registered inside the scope a
  /// runtime backend switch throws away and builds again for the new
  /// origin.
  final DependencyModule? withContext;
}

/// Every source-owned module, in the order a launch registers them.
///
/// Order is for readable diffs, not correctness: modules only register lazy
/// singletons, so none resolves a collaborator while it registers.
const List<SourceModule> sourceModules = [
  SourceModule(
    source: ContentSourceId.local,
    name: 'appPreferences',
    withDatabase: registerAppPreferences,
  ),
  SourceModule(
    source: ContentSourceId.local,
    name: 'localLibrary',
    withDatabase: registerLocalLibraryModule,
  ),
  SourceModule(
    source: ContentSourceId.local,
    name: 'core',
    withDatabase: registerCoreModule,
  ),
  SourceModule(
    source: ContentSourceId.nowave,
    name: 'remoteCore',
    withContext: registerRemoteCoreModule,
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
];

/// The names of the modules [registry]'s sources provide, in table order.
///
/// Split out from the projections so a guard can ask "which features does this
/// launch get" without registering anything.
List<String> moduleNamesFor(ContentSourceRegistry registry) => [
  for (final module in sourceModules)
    if (registry.isActivated(module.source)) module.name,
];

/// The device modules [registry]'s sources provide.
///
/// These live in the root container. Their rows belong to the device, so a
/// runtime backend switch (ADR 0012) leaves them alone: the theme, the
/// language, the Local library, the reader's own choices and the registry of
/// unsaved buffers are the same before and after a switch.
///
/// `!` on the field is not redundant: instance fields are not null-promoted
/// by a check in an `if`.
List<DatabaseModule> deviceModulesFor(ContentSourceRegistry registry) => [
  for (final module in sourceModules)
    if (registry.isActivated(module.source) && module.withDatabase != null)
      module.withDatabase!,
];

/// The remote modules [registry]'s sources provide.
///
/// These live in the disposable remote scope. Everything here talks to one
/// origin, so a runtime backend switch throws the scope away and builds it
/// again for the new origin - which is also what rebuilds the namespaced
/// stores under the new origin's namespace.
List<DependencyModule> remoteModulesFor(ContentSourceRegistry registry) => [
  for (final module in sourceModules)
    if (registry.isActivated(module.source) && module.withContext != null)
      module.withContext!,
];
