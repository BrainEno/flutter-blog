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

  /// Articles with an open editor. Process-local on purpose: the lease keeps
  /// two editors in this app from racing for one autosave buffer.
  final Set<String> _leased = <String>{};

  Future<Either<Failure, T>> _guard<T>(Future<T> Function() action) async {
    try {
      return right(await action());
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
  }) async {
    final lookup = await _guard(() => _store.get(article.id));
    return lookup.fold<Future<Either<Failure, LocalArticle>>>(
      (failure) async => left(failure),
      (found) async {
        if (found == null) return left(_notFound);
        return _guard(
          () => _store.commit(article, expectedRevision: expectedRevision),
        );
      },
    );
  }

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
  bool tryLeaseArticle(String id) => _leased.add(id);

  @override
  void releaseArticle(String id) => _leased.remove(id);

  @override
  Future<Either<Failure, void>> discardAutosave(
    String id, {
    required String title,
    required String body,
  }) => _guard(
    () => _store.clearAutosave(id, title: title, body: body),
  );

  @override
  Future<Either<Failure, void>> delete(String id) =>
      _guard(() => _store.delete(id));
}
