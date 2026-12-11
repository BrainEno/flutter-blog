import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_target_store.dart';
import 'package:belog/core/content_source/pending_buffer_writer.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:belog/di/source_switch.dart';
import 'package:belog/features/blog/data/datasources/sqlite_reading_history_store.dart';
import 'package:belog/features/blog/data/read_aloud/platform_speech_engine.dart';
import 'package:belog/features/blog/data/read_aloud/sqlite_read_aloud_preferences.dart';
import 'package:belog/features/blog/data/reader/sqlite_reader_text_size_store.dart';
import 'package:belog/features/blog/domain/read_aloud/read_aloud_settings.dart';
import 'package:belog/features/blog/domain/reader/reader_text_size.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/read_aloud/speech_coordinator.dart';
import 'package:belog/features/blog/presentation/viewer/reader_text_size_controller.dart';
import 'package:belog/features/blog/presentation/viewer/reading_marks.dart';
import 'package:get_it/get_it.dart';

/// The device half of the app-wide state: the reader's own choices, and the
/// rows that belong to this device rather than to an origin.
///
/// The read-aloud settings, the article text size, the one synthesizer the
/// reader routes share, the registry of the editors that hold unsaved text,
/// the device's own copy of the identity, the reading history, and the
/// coordinator that keeps a backend switch to one at a time.
///
/// These live in the root container, not in the disposable remote scope
/// (ADR 0012), because none of them belongs to an origin: the rows they
/// read are the device's own, and the unsaved text in an editor has to
/// outlive the backend it was written against - which is exactly why a
/// switch asks those editors to write it down before anything else happens.
///
/// The origin-bound half - the client, the session and the signed-in user -
/// is in `remote_core_module.dart`, because those belong to the origin the
/// app is talking to and are replaced with it. The bridge that carries the
/// account across the line is here, with the identity it publishes into:
/// the port belongs to the device half, and only the account that travels
/// through it belongs to the origin.
///
/// [notionCredentials] is the one registration here that reaches the
/// platform, so it can be handed in: a test that needs a workspace without
/// a keychain passes a store of its own, the same way `registerRemoteScope`
/// takes the layer rather than opening it.
void registerCoreModule(
  GetIt locator,
  AppDatabase database, {
  NotionCredentialStore? notionCredentials,
}) {
  // The namespace the device's reading history is filed under, asked for on
  // every call: the history is device-local and outlives the origin it was
  // written against (ADR 0012), so the namespace moves with the origin that
  // is talking now.
  final storageNamespace = _historyNamespace(locator);
  locator
    ..registerLazySingleton<ReadAloudPreferences>(
      () => SqliteReadAloudPreferences(database),
    )
    // The article text size: one device-wide choice every open article
    // listens to.
    ..registerLazySingleton<ReaderTextSizeStore>(
      () => SqliteReaderTextSizeStore(database),
    )
    ..registerLazySingleton(() => ReaderTextSizeController(locator()))
    // One coordinator/channel for the whole app, shared by retained tab stacks.
    ..registerLazySingleton(
      () => SpeechCoordinator(PlatformSpeechEngine()),
      // A container that is replaced (a runtime backend switch, ADR 0012)
      // drops this singleton, and a synthesizer that is still speaking would
      // talk over the reader of the container that took its place.
      dispose: (coordinator) => coordinator.dispose(),
    )
    // The unsaved text every open editor registers, so a runtime backend
    // switch can write it down before it changes what the app talks to
    // (ADR 0012).
    ..registerLazySingleton<PendingBufferWriters>(() => PendingBufferWriters())
    // The one switch that may run at a time.
    //
    // It belongs to the root container and to neither half: the device half
    // outlives an origin, and the origin's half is thrown away by a switch.
    // The rule it holds - one switch at a time, and one remote scope alive
    // at a time - has to survive the scope the switch replaces, so it cannot
    // live in that scope (ADR 0012).
    ..registerLazySingleton<BackendSwitchCoordinator>(
      () => BackendSwitchCoordinator(),
    )
    // The device's own copy of the identity: which account the device's rows
    // belong to. The origin publishes into it - see the bridge below - and
    // the device half reads it. It outlives the origin, which is why it is
    // here and not there.
    ..registerLazySingleton<DeviceIdentity>(() => DeviceIdentity())
    // The bridge that carries the origin's account across the line into the
    // device's own copy.
    //
    // It is registered *here*, in the root container, and not in the remote
    // scope: the bridge is the device half's port, and the account it
    // publishes into belongs to the device. A registration of the same type
    // inside the remote scope would shadow this one, so the origin's cubit
    // would publish into a bridge the device half cannot see - the account
    // would arrive, but the device's copy would never learn of it.
    //
    // The remote scope resolves this instance (a resolution from a scope
    // walks outwards to the root), so there is exactly one bridge per
    // container and the origin half publishes into the device's own port.
    ..registerLazySingleton(
      () => DeviceIdentityBridge(device: locator<DeviceIdentity>()),
    )
    // The reading history (issue #22): device-local, never synced anywhere,
    // and filed per account. Every read and write passes through ReadingMarks,
    // which keeps the article lists' "42% read" marks in step with the
    // history - so the history the lists see and the history the page shows
    // are the same rows.
    ..registerLazySingleton(
      () => ReadingMarks(
        SqliteReadingHistoryStore(database, namespace: storageNamespace),
        identity: locator<DeviceIdentity>(),
        // The registry is where "which source is this" is answered, and the
        // marks follow that answer: a source switch files the rows under
        // another namespace, and a source that keeps no history for a reader
        // who is not signed in keeps no rows for them either.
        sources: locator<ContentSourceRegistry>(),
      ),
      dispose: (marks) => marks.dispose(),
    )
    ..registerLazySingleton<ReadingHistoryStore>(() => locator<ReadingMarks>())
    // The source switch and the three stores it needs - the Notion
    // credential, the Notion data source id and the active target.
    //
    // They belong to the device half for the same reason the coordinator
    // above does: a switch outlives the scopes it replaces, so the thing
    // that performs it cannot live inside one of them. And what they hold
    // is the device's own state - a credential in the platform's secure
    // storage, a table id in the app's metadata, and the name of the source
    // the reader pointed the app at.
    ..registerLazySingleton<NotionCredentialStore>(
      () => notionCredentials ?? const NotionCredentialStore(),
    )
    ..registerLazySingleton<NotionSourceSettings>(
      () => NotionSourceSettings(database),
    )
    ..registerLazySingleton<ContentSourceTargetStore>(
      () => ContentSourceTargetStore(database),
    )
    ..registerLazySingleton<SourceSwitchService>(
      () => SourceSwitchService(
        registry: locator<ContentSourceRegistry>(),
        applyTarget: (target) => applySourceTarget(locator, target),
        persistTarget: (target) async {
          await locator<ContentSourceTargetStore>().write(target);
        },
      ),
    );
}

/// The namespace the device's reading history is filed under, asked for on
/// every call.
///
/// The history is device-local and outlives the origin it was written
/// against (ADR 0012): the database stays open across a runtime backend
/// switch, so the rows stay and the namespace moves with the origin that is
/// talking now. A store that captured the namespace once would keep reading
/// the old origin's rows under the new origin - which is what ADR 0002
/// forbids.
///
/// The registry is the one owner of that answer, so the store is handed the
/// registry's namespace rather than a copy of it. The answer follows the
/// **active source**, not the backend: a Notion workspace's rows belong to
/// that workspace's namespace (`notion:<data source id>`), and filing them
/// under the backend's namespace would put two workspaces' rows under one
/// key - the second workspace would read the first one's reading history.
///
/// A launch without a remote source has no account and therefore no rows to
/// file; the local namespace is the only one that exists there, and it is
/// what the registry answers with.
String Function() _historyNamespace(GetIt locator) => () {
  final registry = locator<ContentSourceRegistry>();
  return registry.activeSource.namespace;
};
