import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:fpdart/fpdart.dart';

/// A file the app wrote and is about to hand to the system.
///
/// The app's own `dart:io` `File` would leak the platform into the domain, and
/// the library only ever needs the path (to show it) and the name (to label
/// it). Keeping the value this small is what lets `LocalLibraryCubit` talk to
/// the export service without importing the data layer.
class ArticleExportFile {
  const ArticleExportFile({required this.path, required this.name});

  final String path;
  final String name;
}

/// Markdown, plain text, DOCX and JSON import/export for the device's
/// articles, plus the JSON backup of the whole local library.
///
/// An implementation writes real files in the app's own `article_exports/`
/// directory and hands them to the system share sheet, so nothing leaves the
/// device without the author picking a destination. Import reads the picked
/// bytes in memory and never contacts a source.
///
/// The port exists because the library cubit needs these four operations and
/// may not import `data/` (`scripts/tests/test_platform_configs.py`).
abstract interface class LocalArticleFilesPort {
  /// Reads one file and stores it as a new local draft article.
  Future<Either<Failure, Article>> importFile({
    required String fileName,
    required List<int> bytes,
  });

  /// Parses a backup without writing anything.
  ///
  /// Null when [bytes] is not a backup envelope at all (an ordinary article
  /// JSON, for example). Otherwise the number of articles restored, idempotent
  /// on `(source, id)` so restoring the same file twice adds nothing.
  Future<Either<Failure, int>?> tryRestoreBackup(
    List<int> bytes, {
    Future<Article?> Function(Article article)? findByRemote,
  });

  /// Writes [article] as [format] and returns the file (or null if the export
  /// was cancelled before a file existed).
  Future<Either<Failure, ArticleExportFile?>> exportArticle(
    Article article,
    ArticleFileFormat format, {
    bool includeMetadata = true,
    bool share = true,
  });

  /// Writes every device article into one JSON backup and returns the file.
  Future<Either<Failure, ArticleExportFile?>> exportBackup({bool share = true});
}
