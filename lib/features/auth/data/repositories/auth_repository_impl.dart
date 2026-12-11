import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/error/error_mapper.dart';
import 'package:belog/core/error/exceptions.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/features/auth/data/datasources/auth_remote_data_source.dart';
import 'package:belog/features/auth/data/datasources/profile_cache_store.dart';
import 'package:belog/features/auth/data/models/user_model.dart';
import 'package:belog/features/auth/domain/repositories/auth_repository.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:fpdart/fpdart.dart';

class AuthRepositoryImpl implements AuthRepository {
  final AuthRemoteDataSource remoteDataSource;
  final ConnectionChecker connectionChecker;

  /// Last confirmed profile, so an offline restore still shows a name
  /// and an avatar (issue #50). Display-layer fallback only.
  final ProfileCacheStore profileCache;

  /// Device-local history is cleared for the signing-out account (#22).
  /// Required so the production composition root cannot silently omit it.
  final ReadingHistoryStore readingHistoryStore;

  const AuthRepositoryImpl(
    this.remoteDataSource,
    this.connectionChecker,
    this.profileCache, {
    required this.readingHistoryStore,
  });

  @override
  Future<Either<Failure, User>> currentUser() async {
    try {
      final generation = remoteDataSource.sessionGeneration;
      final connected = await connectionChecker.isConnected;
      var stale = _staleSessionFailure(generation);
      if (stale != null) return left(stale);

      if (!connected) return await _offlineCurrentUser(generation);

      UserModel? userModel;
      try {
        userModel = await remoteDataSource.getCurrentUserData();
      } catch (error) {
        // A recently successful probe/request may be followed by a socket
        // failure. Restore only for a definite transport failure, never for a
        // server/auth/permission error or an inconclusive request timeout.
        final failure = mapErrorToFailure(error);
        if (failure.kind == FailureKind.network) {
          return await _offlineCurrentUser(generation);
        }
        return left(failure);
      }
      stale = _staleSessionFailure(generation);
      if (stale != null) return left(stale);
      if (userModel == null || remoteDataSource.currentSession == null) {
        return left(_expiredSessionFailure());
      }
      final session = remoteDataSource.currentSession!;
      if (session.userId.isNotEmpty &&
          (session.userId != userModel.id ||
              session.email != userModel.email)) {
        return left(_changedSessionFailure());
      }
      if (session.userId.isNotEmpty) await _writeCachedProfile(userModel);
      stale = _staleSessionFailure(generation);
      if (stale != null) return left(stale);
      return right(userModel);
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (error) {
      return left(mapErrorToFailure(error));
    }
  }

  Future<Either<Failure, User>> _offlineCurrentUser(int generation) async {
    final stale = _staleSessionFailure(generation);
    if (stale != null) return left(stale);
    final session = remoteDataSource.currentSession;
    if (session == null) {
      return left(
        Failure(
          '请登录账户',
          kind: FailureKind.auth,
          code: 'auth.rejected',
          l10nKey: 'auth.required',
        ),
      );
    }
    final cached = session.userId.trim().isEmpty
        ? null
        : await _readCachedProfile(session.userId);
    final afterRead = _staleSessionFailure(generation);
    if (afterRead != null) return left(afterRead);
    return right(
      UserModel(
        id: session.userId,
        email: session.email,
        name: cached?.displayName ?? '',
        avatarUrl: cached?.avatarUrl ?? '',
        bio: cached?.bio ?? '',
        website: cached?.website ?? '',
        updatedAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<Either<Failure, User>> loginWithEmailPassword({
    required String email,
    required String password,
    int? intent,
  }) async {
    try {
      if (!await (connectionChecker.isConnected)) {
        return left(Failure.networkOffline());
      }
      final user = await remoteDataSource.loginWithEmailPassword(
        email: email,
        password: password,
        intent: intent,
      );
      final generation = remoteDataSource.sessionGeneration;
      if (!_matchesCurrentSession(user)) return left(_changedSessionFailure());
      await _writeCachedProfile(user);
      final stale = _staleSessionFailure(generation);
      if (stale != null) return left(stale);
      return right(user);
    } on NowaveApiException catch (e) {
      return left(_loginFailure(e));
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (error) {
      return left(mapErrorToFailure(error));
    }
  }

  @override
  Future<Either<Failure, User>> signUpWithEmailPassword({
    required String name,
    required String email,
    required String password,
    int? intent,
  }) async {
    try {
      if (!await (connectionChecker.isConnected)) {
        return left(Failure.networkOffline());
      }
      // The backend signs the user in immediately: there is no e-mail
      // confirmation step.
      final user = await remoteDataSource.signUpWithEmailPassword(
        name: name,
        email: email,
        password: password,
        intent: intent,
      );
      final generation = remoteDataSource.sessionGeneration;
      if (!_matchesCurrentSession(user)) return left(_changedSessionFailure());
      await _writeCachedProfile(user);
      final stale = _staleSessionFailure(generation);
      if (stale != null) return left(stale);
      return right(user);
    } on NowaveApiException catch (e) {
      return left(_signUpFailure(e));
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (error) {
      return left(mapErrorToFailure(error));
    }
  }

  @override
  Future<Either<Failure, void>> logout() async {
    // No connectivity gate: the local session must be droppable even when
    // offline, otherwise a user could never sign out on a plane. The data
    // source treats server-side revocation as best-effort and clears the
    // local session regardless.
    // The reading history belongs to the account that is signing out and
    // must not leak into the next account on a shared device.
    final signingOutUserId = remoteDataSource.currentSession?.userId;
    try {
      final cleared = await remoteDataSource.logout();
      // Delete only the account captured before the async logout. A different
      // account can sign in while cleanup is in flight.
      await _clearCachedProfile(signingOutUserId);
      await _clearReadingHistory(signingOutUserId);
      if (cleared != SessionClearResult.cleared) {
        // This launch is signed out, but the durable copy survived (or could
        // not be disowned). Reporting a clean sign-out here is what lets an
        // account come back after a restart without the user understanding
        // why (#102).
        return left(
          Failure(
            '已退出登录，但本地会话副本未能完全清除。重启后若仍显示该账号，请再次退出。',
            kind: FailureKind.storage,
            code: 'auth.localSignOutIncomplete',
            cause: cleared,
          ),
        );
      }
      return right(null);
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (error) {
      return left(mapErrorToFailure(error));
    }
  }

  /// Best-effort like the profile cache: a storage hiccup is logged and
  /// swallowed, never surfaced as a logout failure.
  ///
  /// Only the *account's* rows go: the device's own rows belong to no
  /// account, so a sign-out cannot take them away (see [ReadingAudience]).
  Future<void> _clearReadingHistory(String? userId) async {
    if (userId == null || userId.trim().isEmpty) return;
    try {
      await readingHistoryStore.clear(
        audience: ReadingAudience.account(userId),
      );
    } catch (e, stackTrace) {
      AppLogger.error(
        'clearing the reading history failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  Failure _expiredSessionFailure() => Failure(
    '登录状态已失效，请重新登录',
    kind: FailureKind.auth,
    code: 'auth.rejected',
    l10nKey: 'auth.sessionExpired',
  );

  Failure _changedSessionFailure() => Failure(
    '登录账户已变更，请重试',
    kind: FailureKind.auth,
    code: 'auth.sessionChanged',
  );

  Failure? _staleSessionFailure(int expectedGeneration) {
    if (remoteDataSource.sessionGeneration == expectedGeneration) return null;
    return remoteDataSource.currentSession == null
        ? _expiredSessionFailure()
        : _changedSessionFailure();
  }

  bool _matchesCurrentSession(User user) {
    final session = remoteDataSource.currentSession;
    return session != null &&
        session.userId.isNotEmpty &&
        session.userId == user.id &&
        session.email == user.email;
  }

  /// Cache reads/writes are display conveniences: a storage hiccup is
  /// logged and swallowed, never surfaced as a login failure.
  Future<CachedProfile?> _readCachedProfile(String userId) async {
    try {
      return await profileCache.read(userId: userId);
    } catch (e, stackTrace) {
      AppLogger.error(
        'reading the cached profile failed',
        error: e,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> _writeCachedProfile(UserModel user) async {
    if (user.id.trim().isEmpty) return;
    try {
      await profileCache.write(
        userId: user.id,
        profile: CachedProfile(
          displayName: user.name,
          avatarUrl: user.avatarUrl,
          bio: user.bio,
          website: user.website,
          updatedAt: user.updatedAt,
        ),
      );
    } catch (e, stackTrace) {
      AppLogger.error(
        'writing the cached profile failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _clearCachedProfile(String? userId) async {
    if (userId == null || userId.trim().isEmpty) return;
    try {
      await profileCache.clear(userId: userId);
    } catch (e, stackTrace) {
      AppLogger.error(
        'clearing the cached profile failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  /// Wrong credentials come back as a plain 401 UNAUTHENTICATED; the
  /// generic mapping would misleadingly say the login "expired".
  Failure _loginFailure(NowaveApiException e) {
    switch (e.code) {
      case 'UNAUTHENTICATED':
        return Failure(
          '邮箱或密码不正确',
          kind: FailureKind.auth,
          code: 'auth.rejected',
          l10nKey: 'auth.invalidCredentials',
          cause: e,
        );
      case 'RATE_LIMITED':
        return Failure(
          '尝试次数过多，请稍后再试',
          kind: FailureKind.auth,
          code: 'auth.rateLimited',
          cause: e,
        );
      case 'BAD_USER_INPUT':
        return Failure(
          '邮箱或密码格式不正确',
          kind: FailureKind.validation,
          code: 'auth.emailPasswordFormat',
          cause: e,
        );
      default:
        return mapToServerException(e).toFailure();
    }
  }

  Failure _signUpFailure(NowaveApiException e) {
    switch (e.code) {
      case 'CONFLICT':
        return Failure(
          '该邮箱已被注册，请直接登录',
          kind: FailureKind.validation,
          code: 'auth.emailTaken',
          cause: e,
        );
      case 'BAD_USER_INPUT':
        return Failure(
          '注册信息不符合要求，请检查邮箱与密码（密码至少 12 位）',
          kind: FailureKind.validation,
          code: 'auth.signupBadInput',
          cause: e,
        );
      case 'RATE_LIMITED':
        return Failure(
          '注册过于频繁，请稍后再试',
          kind: FailureKind.auth,
          code: 'auth.signupRateLimited',
          cause: e,
        );
      default:
        return mapToServerException(e).toFailure();
    }
  }
}
