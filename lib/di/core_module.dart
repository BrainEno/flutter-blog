import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/l10n/content_locale.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/l10n/locale_preference_store.dart';
import 'package:belog/core/l10n/sqlite_locale_preference_store.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/theme/sqlite_theme_store.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/core/theme/theme_preference_store.dart';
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

/// App-wide state that every feature reads: the authenticated client and its
/// session on top of the device-local half (the database, appearance, language
/// and identity), plus the reader's own preferences - reading history,
/// read-aloud and the article text size.
///
/// The split is deliberate: a build with no configured backend registers the
/// device-local half and the local library, and nothing here may assume a
/// session exists.
void registerCoreModule(GetIt locator, DependencyContext context) {
  final database = context.database;
  registerDeviceLocalState(locator, database);
  locator
    ..registerLazySingleton(() => context.apiClient)
    ..registerLazySingleton(() => context.sessionManager)
    // Device-local reading history (issue #22); never synced anywhere.
    // Every read and write passes through ReadingMarks, which keeps the
    // article lists' "42% read" marks in step with the history.
    ..registerLazySingleton(
      () => ReadingMarks(
        SqliteReadingHistoryStore(database, apiBaseUrl: context.apiBaseUrl),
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
    ..registerLazySingleton(() => SpeechCoordinator(PlatformSpeechEngine()));
}

/// The registrations that belong to the device rather than to a backend: the
/// opened database, the appearance and language choices, and the (possibly
/// empty) identity the app is showing.
///
/// A no-wave install gets these through [registerCoreModule]; a build with no
/// configured backend gets exactly these and the local library, which is why
/// they are one function rather than a list duplicated in two places.
void registerDeviceLocalState(GetIt locator, AppDatabase database) {
  locator
    ..registerLazySingleton(() => database)
    ..registerLazySingleton<ThemePreferenceStore>(
      () => SqliteThemePreferenceStore(locator<AppDatabase>()),
    )
    ..registerLazySingleton(() => ThemeBloc(locator()))
    ..registerLazySingleton<LocalePreferenceStore>(
      () => SqliteLocalePreferenceStore(locator<AppDatabase>()),
    )
    ..registerLazySingleton<ContentLocale>(() => ContentLocale())
    ..registerLazySingleton(
      () => LocaleBloc(locator(), contentLocale: locator()),
    )
    ..registerLazySingleton(() => AppUserCubit());
}
