import 'dart:io';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';

/// The launch's local storage: the database and the directory it lives in.
///
/// It is one value rather than two because the two are opened together and
/// closed together: a database whose directory is unknown cannot be reopened
/// by the rollback of a failed switch (ADR 0012).
class LaunchStorage {
  const LaunchStorage({required this.database, required this.directory});

  /// The one database every local store is built on.
  final AppDatabase database;

  /// Where the launch keeps its files.
  final Directory directory;

  /// Closes the database handle.
  Future<void> close() => database.close();
}

/// Opens the launch's storage.
///
/// The database is opened through the launch path, not `AppDatabase.open`:
/// that one defers the real work to whoever queries first, so a store that
/// cannot be opened would surface three taps deep with no way to explain it.
/// This probes, and it waits out a competing connection instead of reporting
/// a lock as a broken installation (see `AppDatabase.openForLaunch`).
Future<LaunchStorage> openLaunchStorage() async {
  final directory = await getApplicationDocumentsDirectory();
  final database = await AppDatabase.openForLaunch(
    File('${directory.path}/belog.sqlite'),
  );
  // Isar is no longer supported (#107). A leftover `default.isar` is left in
  // place untouched; tell the log once so a developer knows why local drafts
  // from a pre-SQLite build did not show up.
  if (await database.takeRetiredIsarNotice(directory)) {
    AppLogger.debug(
      'found default.isar but the Isar importer was removed; '
      'local drafts from that build are not imported',
    );
  }
  return LaunchStorage(database: database, directory: directory);
}

/// Registers the launch's database in the root container.
///
/// The database is the launch's own file and it outlives a runtime backend
/// switch (ADR 0012): the rows inside it are filed under the namespace of
/// the origin that wrote them, so changing which origin the app talks to
/// changes which rows are visible - not which file is open. Reopening the
/// file for every switch would buy nothing and would risk a lock the
/// rollback of a failed switch could not get past.
void registerLaunchStorage(GetIt locator, AppDatabase database) {
  locator.registerLazySingleton(() => database);
}
