import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/local_library_copy.dart';
import 'package:belog/features/local_library/data/sqlite_article_provenance_store.dart';
import 'package:belog/features/local_library/data/local_library_export.dart';
import 'package:belog/features/local_library/data/local_library_import.dart';
import 'package:belog/features/local_library/data/local_library_markdown_import.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:get_it/get_it.dart';

/// The Local article library (device-only). It takes the database and
/// nothing else: no API client and no session, so it cannot reach no-wave
/// even by accident. Pages build their cubits from the repository.
void registerLocalLibraryModule(GetIt locator, AppDatabase database) {
  locator
    ..registerLazySingleton<SqliteLocalArticleStore>(
      () => SqliteLocalArticleStore(database),
    )
    ..registerLazySingleton<LocalArticleRepository>(
      () => LocalArticleRepositoryImpl(locator<SqliteLocalArticleStore>()),
    )
    // Exporting writes a file and opens the share sheet, and importing reads
    // one back: neither needs a client or a session, so the Local-only
    // container has both. This module is the `local` row of `sourceModules`,
    // which is what puts them in *both* launch shapes from one line here.
    ..registerLazySingleton<LocalArticleExporter>(() => LocalLibraryExporter())
    ..registerLazySingleton<LocalArticleImporter>(() => LocalLibraryImporter())
    // The batch half of reading: many loose Markdown files instead of one backup the
    // app wrote. Same three reasons as the line above - no client, no session, no
    // file system in a test - and a separate registration because the two readers
    // answer different questions and a page must be able to name which it holds.
    ..registerLazySingleton<LocalArticleMarkdownImporter>(
      () => const LocalLibraryMarkdownImporter(),
    )
    // The records of articles copied out of another source, and the copier that
    // writes one (ADR 0014). Both belong to the device half of the table for the
    // same reason the library does: copying *into* the library needs no backend -
    // the article arrives as a draft the reader of that source already resolved.
    ..registerLazySingleton<ArticleProvenanceStore>(
      () => SqliteArticleProvenanceStore(database),
    )
    ..registerLazySingleton<LocalArticleCopier>(
      () => LocalLibraryCopier(
        repository: locator<LocalArticleRepository>(),
        provenance: locator<ArticleProvenanceStore>(),
      ),
    );
}
