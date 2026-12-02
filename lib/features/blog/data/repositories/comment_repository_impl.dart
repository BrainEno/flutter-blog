import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/exceptions.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/features/blog/data/datasources/comment_remote_data_source.dart';
import 'package:belog/features/blog/domain/entities/comment.dart';
import 'package:belog/features/blog/domain/entities/comment_page.dart';
import 'package:belog/features/blog/domain/repositories/comment_repository.dart';
import 'package:fpdart/fpdart.dart';

class CommentRepositoryImpl implements CommentRepository {
  final CommentRemoteDataSource commentRemoteDataSource;
  final ConnectionChecker connectionChecker;

  const CommentRepositoryImpl({
    required this.commentRemoteDataSource,
    required this.connectionChecker,
  });

  @override
  Future<Either<Failure, CommentPage>> getComments(
    String slug, {
    String? cursor,
  }) async {
    try {
      if (!await connectionChecker.isConnected) {
        return left(Failure.networkOffline());
      }

      final page = cursor == null
          ? await commentRemoteDataSource.getComments(slug)
          : await commentRemoteDataSource.getComments(slug, cursor: cursor);
      return right(page);
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (e, stackTrace) {
      AppLogger.error('getComments failed', error: e, stackTrace: stackTrace);
      return left(Failure('评论加载失败，请稍后重试', code: 'comments.load'));
    }
  }

  @override
  Future<Either<Failure, Comment>> createComment({
    required String slug,
    required String content,
    String? parentCommentId,
    required String idempotencyKey,
    required WriteScope sessionFence,
  }) async {
    // The domain threads an opaque scope (ADR 0010); this is the no-wave body,
    // so this is where the token becomes a fence again - and where a foreign
    // token stops, instead of writing under another source's identity.
    final fence = NowaveSessionFence.from(sessionFence);
    try {
      if (!await connectionChecker.isConnected) {
        return left(
          Failure(
            '无法连接到网络，评论未发送',
            kind: FailureKind.network,
            code: 'network.offline',
            l10nKey: 'comments.sendOffline',
          ),
        );
      }

      final res = await commentRemoteDataSource.createComment(
        slug: slug,
        content: content,
        parentCommentId: parentCommentId,
        idempotencyKey: idempotencyKey,
        sessionFence: fence,
      );
      return right(res);
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (e, stackTrace) {
      AppLogger.error('createComment failed', error: e, stackTrace: stackTrace);
      return left(Failure('评论发送失败，请稍后重试', code: 'comments.send'));
    }
  }

  @override
  Future<Either<Failure, Comment>> editComment({
    required String commentId,
    required String content,
    required WriteScope sessionFence,
  }) async {
    // The domain threads an opaque scope (ADR 0010); this is the no-wave body,
    // so this is where the token becomes a fence again - and where a foreign
    // token stops, instead of writing under another source's identity.
    final fence = NowaveSessionFence.from(sessionFence);
    try {
      if (!await connectionChecker.isConnected) {
        return left(Failure.networkOffline());
      }
      final edited = await commentRemoteDataSource.editComment(
        commentId: commentId,
        content: content,
        sessionFence: fence,
      );
      return right(edited);
    } on ServerException catch (error) {
      return left(error.toFailure());
    } catch (error, stackTrace) {
      AppLogger.error(
        'editComment failed',
        error: error,
        stackTrace: stackTrace,
      );
      return left(Failure('编辑结果无法确认', code: 'comments.editUnknown'));
    }
  }

  @override
  Future<Either<Failure, void>> deleteComment(
    String commentId, {
    required WriteScope sessionFence,
  }) async {
    // The domain threads an opaque scope (ADR 0010); this is the no-wave body,
    // so this is where the token becomes a fence again - and where a foreign
    // token stops, instead of writing under another source's identity.
    final fence = NowaveSessionFence.from(sessionFence);
    try {
      if (!await connectionChecker.isConnected) {
        return left(
          Failure(
            '无法连接到网络，删除未同步',
            kind: FailureKind.network,
            code: 'network.offline',
            l10nKey: 'comments.deleteOffline',
          ),
        );
      }

      // `deleted: false` (already gone server-side) is treated as success:
      // the comment is gone either way, so the local tree just drops it.
      await commentRemoteDataSource.deleteComment(
        commentId,
        sessionFence: fence,
      );
      return right(null);
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (e, stackTrace) {
      AppLogger.error('deleteComment failed', error: e, stackTrace: stackTrace);
      return left(Failure('评论删除失败，请稍后重试', code: 'comments.delete'));
    }
  }
}
