import 'package:belog/boot/startup_mode.dart';
import 'package:belog/core/l10n/content_locale.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/l10n/locale_preference_store.dart';
import 'package:belog/core/l10n/sqlite_locale_preference_store.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/theme/sqlite_theme_store.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/core/theme/theme_preference_store.dart';
import 'package:get_it/get_it.dart';

/// Device preferences that need no account and no network: the theme and the
/// interface language. Shared by the full app and the Local-only launch, so
/// the two cannot drift apart.
///
/// Registered in the root container: a theme and a language belong to the
/// device and not to an origin, so a runtime backend switch (ADR 0012)
/// leaves them alone.
void registerAppPreferences(GetIt locator, AppDatabase database) {
  locator
    ..registerLazySingleton<ThemePreferenceStore>(
      () => SqliteThemePreferenceStore(database),
    )
    ..registerLazySingleton(() => ThemeBloc(locator()))
    // Issue #108: the in-app language choice, persisted next to the theme.
    ..registerLazySingleton<LocalePreferenceStore>(
      () => SqliteLocalePreferenceStore(database),
    )
    // The one content language every request and the offline cache read from;
    // the language bloc writes it before the interface rebuilds.
    ..registerLazySingleton<ContentLocale>(() => ContentLocale())
    ..registerLazySingleton(
      () => LocaleBloc(locator(), contentLocale: locator()),
    );
}

/// Records which launch was chosen, so boot and the router can ask for it.
/// Registered by the composition root through this function, not inline.
void registerStartupMode(GetIt locator, StartupMode mode) {
  locator.registerSingleton<StartupMode>(mode);
}
