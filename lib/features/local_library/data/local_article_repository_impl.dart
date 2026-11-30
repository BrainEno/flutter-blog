import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:fpdart/fpdart.dart';

/// Maps the SQLite store onto [LocalArticleRepository].
///
/// Every exception is translated here and nowhere else: a conflict and a
/// missing article keep their meaning, and anything unexpected becomes a
/// storage failure instead of escaping into a widget.
class LocalArticleRepositoryImpl implements LocalArticleRepository {
  LocalArticleRepositoryImpl(this._store);

  final SqliteLocalArticleStore _store;

  Future<Either<Failure, T>> _guard<T>(Future<T> Function() action) async {
    try {
      return right(await action());
    } on LocalArticleMissingException catch (error) {
      // The row is gone, so there is nothing to merge with and nothing to
      // retry into: the port promises `notFound` here, and the editor stops
      // writing instead of recreating an article the author deleted.
      return left(
        Failure(
          'Local article no longer exists',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.notFound,
          cause: error,
        ),
      );
    } on LocalArticleConflictException catch (error) {
      return left(
        Failure(
          'Local article was changed elsewhere',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.conflict,
          cause: error,
        ),
      );
    } on Object catch (error) {
      return left(
        Failure(
          'Local storage failed',
          kind: FailureKind.storage,
          code: LocalArticleFailureCodes.storage,
          cause: error,
        ),
      );
    }
  }

  Failure get _notFound => const Failure(
    'Local article not found',
    kind: FailureKind.validation,
    code: LocalArticleFailureCodes.notFound,
  );

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) => _guard(() => _store.list(folder: folder, query: query));

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) =>
      _guard(() => _store.get(id));

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) =>
      _guard(() => _store.create(article));

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) => _guard(
    // No existence check first. Reading the row to decide whether to write it
    // cannot help - the answer is one event loop tick stale either way, and a
    // delete landing in that window is precisely the case this must get right.
    // The store's compare-and-swap re-reads *inside* its transaction and names
    // the reason it refused, so one path covers "someone else saved" and "the
    // article is gone" without a second opinion.
    () => _store.commit(
      article,
      expectedRevision: expectedRevision,
      absorbsAutosaveSavedAtOrBefore: absorbsAutosaveSavedAtOrBefore,
    ),
  );

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async {
    final stored = await _guard(() => _store.putAutosave(autosave));
    return stored.fold<Either<Failure, void>>(
      (failure) => left(failure),
      (wrote) => wrote ? right(null) : left(_notFound),
    );
  }

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) =>
      _guard(() => _store.getAutosave(id));

  @override
  Future<Either<Failure, void>> delete(String id) =>
      _guard(() => _store.delete(id));
}
