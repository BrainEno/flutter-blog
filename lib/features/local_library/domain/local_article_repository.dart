import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:fpdart/fpdart.dart';

/// Stable failure codes of the Local source. The presentation layer maps
/// these codes to ARB strings; it never shows the Chinese fallback message.
abstract final class LocalArticleFailureCodes {
  static const conflict = 'local.conflict';
  static const notFound = 'local.not_found';
  static const storage = 'local.storage';
}

/// The Local article library: device-only, no account, no network.
///
/// Every method is safe offline and independent of any no-wave session. A
/// missing article is a [LocalArticleFailureCodes.notFound] failure, never a
/// silent re-creation .
abstract interface class LocalArticleRepository {
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  });

  /// `right(null)` means the article does not exist.
  Future<Either<Failure, LocalArticle?>> get(String id);

  Future<Either<Failure, LocalArticle>> create(LocalArticle article);

  /// Saves [article] only at [expectedRevision]; clears its autosave buffer
  /// in the same step. Fails with `conflict` when another writer saved first
  /// and with `notFound` when the article was deleted.
  ///
  /// [absorbsAutosaveSavedAtOrBefore] narrows that clear to the buffers this
  /// write really absorbed: pass the `savedAt` of the buffer the caller just
  /// committed, and any buffer saved later stays. Null - the coarse contract -
  /// drops the article's whole buffer.
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  });

  /// Keeps an unsaved buffer. Fails with `notFound` for a deleted article,
  /// so a late autosave never revives it.
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave);

  Future<Either<Failure, LocalAutosave?>> getAutosave(String id);

  Future<Either<Failure, void>> delete(String id);
}
