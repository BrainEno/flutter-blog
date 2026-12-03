import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/di/app_preferences_module.dart';
import 'package:belog/di/dependency_context.dart';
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

/// App-wide state that every feature reads: the database, the authenticated
/// client and its session, theme and language, device-local reading history,
/// read-aloud, the article text size, and the signed-in user.
void registerCoreModule(GetIt locator, DependencyContext context) {
  final database = context.database;
  // One instance behind two registrations: a bloc that fences its writes through
  // the interface and a repository that restores through the manager must be
  // watching the same `identityChanges`, not two copies of it.
  final identity = context.sessionManager;
  registerAppPreferences(locator, database);
  locator
    ..registerLazySingleton(() => database)
    ..registerLazySingleton(() => context.apiClient)
    ..registerLazySingleton(() => context.sessionManager)
    // What a page-scoped bloc needs from that manager: the identity signal, not
    // its restore/persist surface. The route resolves this to fence a write, so a
    // usecase no longer has to carry it (ADR 0010 补记 4 - smuggling it through a
    // usecase's constructor is how `core/nowave/` got into `domain/`).
    ..registerLazySingleton<NowaveSessionIdentity>(() => identity)
    // Device-local reading history (issue #22); never synced anywhere.
    // Every read and write passes through ReadingMarks, which keeps the
    // article lists' "42% read" marks in step with the history.
    ..registerLazySingleton(
      () => ReadingMarks(
        SqliteReadingHistoryStore(
          database,
          namespace: context.storageNamespace,
        ),
        users: locator(),
      ),
      dispose: (marks) => marks.dispose(),
    )
    ..registerLazySingleton<ReadingHistoryStore>(() => locator<ReadingMarks>())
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
    ..registerLazySingleton(() => SpeechCoordinator(PlatformSpeechEngine()))
    ..registerLazySingleton(() => AppUserCubit());
}
