import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/di/safe_dispose.dart';
import 'package:belog/features/auth/auth_session_sync.dart';
import 'package:belog/features/auth/data/datasources/auth_remote_data_source.dart';
import 'package:belog/features/auth/data/datasources/profile_cache_store.dart';
import 'package:belog/features/auth/data/repositories/account_editorial_repository_impl.dart';
import 'package:belog/features/auth/data/repositories/account_security_repository_impl.dart';
import 'package:belog/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:belog/features/auth/data/repositories/password_recovery_repository_impl.dart';
import 'package:belog/features/auth/domain/auth_intent_gate.dart';
import 'package:belog/features/auth/domain/repositories/account_editorial_repository.dart';
import 'package:belog/features/auth/domain/repositories/account_security_repository.dart';
import 'package:belog/features/auth/domain/repositories/auth_repository.dart';
import 'package:belog/features/auth/domain/repositories/password_recovery_repository.dart';
import 'package:belog/features/auth/domain/usecases/current_user.dart';
import 'package:belog/features/auth/domain/usecases/request_password_reset.dart';
import 'package:belog/features/auth/domain/usecases/reset_password.dart';
import 'package:belog/features/auth/domain/usecases/user_login.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_out.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_up.dart';
import 'package:belog/features/auth/presentation/bloc/editorial_capacity_cubit.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:get_it/get_it.dart';

/// Sign-up, sign-in, sign-out, password changes and recovery, and the
/// app-level listener that leaves the signed-in UI when a refresh fails.
void registerAuthModule(GetIt locator, DependencyContext context) {
  final apiClient = context.apiClient;
  final sessionManager = context.sessionManager;
  // One intent gate for the whole app.
  //
  // The data source fences session adoption with it, the bloc fences the UI
  // and the cache with the same ids, and the account-security repository
  // fences its account-bound writes with it: a password change that started
  // before a sign-in or a sign-out must not land on the account the reader
  // is already leaving.
  //
  // The password *recovery* repository is deliberately not given one. That
  // flow is anonymous - the one-time token is the credential and no session
  // rides along with it - so there is no session to fence, and an intent
  // would have nothing to say about it.
  //
  // It is registered rather than kept in a local, so "one gate for the whole
  // app" is a fact about the container and not a promise in a comment: the
  // data source, the bloc and the account-security repository all resolve
  // this one instance, and a test can prove they share it.
  locator.registerSingleton<AuthIntentGate>(AuthIntentGate());
  // Datasource
  locator
    ..registerFactory<AuthRemoteDataSource>(
      () => AuthRemoteDataSourceImpl(
        apiClient,
        sessionManager,
        intentGate: locator<AuthIntentGate>(),
      ),
    )
    // Repository
    ..registerFactory<AuthRepository>(
      () => AuthRepositoryImpl(
        locator(),
        locator(),
        SqliteProfileCache(
          locator<AppDatabase>(),
          namespace: context.storageNamespace,
        ),
        readingHistoryStore: locator<ReadingHistoryStore>(),
      ),
    )
    // One guard across all password forms, even in retained tab stacks.
    //
    // The same intent gate the sign-in path uses: the writes here are bound
    // to the account that is signed in, and the gate is what says that
    // account has not been given up while the write was in flight.
    ..registerLazySingleton<AccountSecurityRepository>(
      () => AccountSecurityRepositoryImpl(
        client: apiClient,
        session: sessionManager,
        connectionChecker: locator(),
        intentGate: locator<AuthIntentGate>(),
        // A changed address has to survive a restart: the offline start path
        // reads it from the stored session.
        rememberEmail: sessionManager.updateEmail,
      ),
    )
    // The recovery flow is anonymous, so it has no session to fence and no
    // gate to take.
    ..registerLazySingleton<PasswordRecoveryRepository>(
      () => PasswordRecoveryRepositoryImpl(
        client: apiClient,
        connectionChecker: locator(),
      ),
    )
    // Whether this account may arrange the editorial structures. A factory,
    // not a singleton: the answer belongs to a session, and `EDITOR_USER_IDS`
    // or the role column can change underneath an open app.
    ..registerFactory<AccountEditorialRepository>(
      () => AccountEditorialRepositoryImpl(apiClient),
    )
    // The profile row that asks the same question, read once per menu opening.
    ..registerFactory(
      () => EditorialCapacityCubit(
        repository: locator<AccountEditorialRepository>(),
        identity: sessionManager,
      ),
    )
    // Usecases
    ..registerFactory(() => RequestPasswordReset(locator()))
    ..registerFactory(() => ResetPassword(locator()))
    ..registerFactory(() => UserSignUp(locator()))
    ..registerFactory(() => UserLogin(locator()))
    ..registerFactory(() => UserSignOut(locator()))
    ..registerFactory(() => CurrentUser(locator()))
    // Bloc
    ..registerLazySingleton(
      () => AuthBloc(
        userSignUp: locator(),
        userLogin: locator(),
        userSignOut: locator(),
        currentUser: locator(),
        appUserCubit: locator(),
        intentGate: locator<AuthIntentGate>(),
        sessionGeneration: () => sessionManager.sessionGeneration,
        hasActiveSession: () => sessionManager.currentSession != null,
        isCurrentSessionUser: (user) {
          final session = sessionManager.currentSession;
          return session != null &&
              session.userId == user.id &&
              session.email == user.email;
        },
      ),
    )
    // App-level auth service, started by the boot sequence once the session
    // is restored: drops the user out of the logged-in UI when a background
    // token refresh fails.
    ..registerLazySingleton(
      () => AuthSessionSync(
        statusStream: sessionManager.statusStream,
        currentSession: () => sessionManager.currentSession,
        currentUser: locator(),
        appUserCubit: locator(),
      ),
      // The subscription outlives the session manager it listens to, so the
      // container that replaces it (a runtime backend switch, ADR 0012) has
      // to cancel it rather than leave it on a closed stream.
      dispose: (sync) => disposeSafely('the auth session sync', sync.dispose),
    );
}
