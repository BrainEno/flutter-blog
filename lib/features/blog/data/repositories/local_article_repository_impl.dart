import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:fpdart/fpdart.dart';

/// The local source's repository: validation, identity and the read-back that
/// proves a write happened.
///
/// Every method answers from SQLite alone. There is no session, no fence and no
/// reachability check anywhere in here, and that is the feature: a signed-out,
/// offline or expired-token install keeps working on this class.
class LocalArticleRepositoryImpl implements LocalArticleRepository {
  LocalArticleRepositoryImpl(this._store, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final SqliteLocalArticleStore _store;
  final DateTime Function() _now;

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticleEdit edit) => save(
    LocalArticleEdit(
      title: edit.title,
      content: edit.content,
      tags: edit.tags,
      isDraft: edit.isDraft,
    ),
  );

  @override
  Future<LocalArticleSaveResult> save(LocalArticleEdit edit) async {
    final title = edit.title.trim();
    if (title.isEmpty) {
      return Left(
        Failure(
          '请先写一个标题',
          kind: FailureKind.validation,
          code: 'localArticle.emptyTitle',
        ),
      );
    }
    final id = edit.id;
    try {
      if (id == null) {
        return Right(
          await _store.insert(
            id: LocalArticleId.generate(),
            title: title,
            content: edit.content,
            tags: edit.tags,
            isDraft: edit.isDraft,
            now: _now(),
          ),
        );
      }

      // Read first, then write inside the store's serialized tail. The read is
      // what turns "the article was deleted while this editor was open" and
      // "another save moved it on" into a refused write instead of a silent
      // resurrection or a lost revision.
      final current = await _store.findById(id);
      if (current == null) {
        return Left(_conflict(LocalArticleSaveOutcome.missing, null));
      }
      final expected = edit.expectedRevision;
      if (expected != null && expected != current.revision) {
        return Left(_conflict(LocalArticleSaveOutcome.stale, current));
      }

      final written = await _store.update(
        id: id,
        title: title,
        content: edit.content,
        tags: edit.tags,
        isDraft: edit.isDraft,
        now: _now(),
        expectedRevision: current.revision,
      );
      if (!written) {
        return Left(
          _conflict(
            LocalArticleSaveOutcome.stale,
            await _store.findById(id),
          ),
        );
      }

      // The answer is what the database now holds, not what the caller asked
      // for. A save that reports its own guess is how a UI claims success for
      // a row that was never written.
      final saved = await _store.findById(id);
      if (saved == null) {
        return Left(_conflict(LocalArticleSaveOutcome.missing, null));
      }
      return Right(saved);
    } catch (error) {
      return Left(_storageFailure(error));
    }
  }

  @override
  Future<Either<Failure, LocalArticle>> read(LocalArticleId id) async {
    try {
      final found = await _store.findById(id);
      if (found == null) {
        return Left(
          Failure(
            '这篇本地文章已不存在',
            kind: FailureKind.validation,
            code: 'localArticle.missing',
          ),
        );
      }
      return Right(found);
    } catch (error) {
      return Left(_storageFailure(error));
    }
  }

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String query = '',
    int limit = AppLimits.localArticlePageSize,
    int offset = 0,
  }) async {
    try {
      return Right(
        await _store.page(query: query, limit: limit, offset: offset),
      );
    } catch (error) {
      return Left(_storageFailure(error));
    }
  }

  @override
  Future<Either<Failure, int>> count({String query = ''}) async {
    try {
      return Right(await _store.count(query: query));
    } catch (error) {
      return Left(_storageFailure(error));
    }
  }

  @override
  Future<Either<Failure, bool>> delete(LocalArticleId id) async {
    try {
      return Right(await _store.delete(id));
    } catch (error) {
      return Left(_storageFailure(error));
    }
  }

  static Failure _conflict(
    LocalArticleSaveOutcome outcome,
    LocalArticle? current,
  ) => Failure(
    outcome == LocalArticleSaveOutcome.missing
        ? '这篇本地文章已被删除，未保存'
        : '这篇本地文章已有更新的版本，未保存',
    kind: FailureKind.validation,
    code: outcome == LocalArticleSaveOutcome.missing
        ? 'localArticle.missing'
        : 'localArticle.staleWrite',
    cause: LocalArticleSaveConflict(outcome, current),
  );

  static Failure _storageFailure(Object error) => Failure(
    '本机存储暂时无法写入',
    kind: FailureKind.storage,
    code: 'localArticle.storage',
    cause: error,
  );
}
