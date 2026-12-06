import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/usecases/usecase.dart';
import 'package:belog/features/auth/domain/repositories/auth_repository.dart';
import 'package:fpdart/fpdart.dart';

class UserSignUp implements UseCase<User, UserSignUpParams> {
  final AuthRepository authRepository;
  const UserSignUp(this.authRepository);

  @override
  Future<Either<Failure, User>> call(UserSignUpParams params) async {
    return await authRepository.signUpWithEmailPassword(
      name: params.name,
      email: params.email,
      password: params.password,
      intent: params.intent,
    );
  }
}

class UserSignUpParams {
  final String name;
  final String email;
  final String password;

  /// Ordering id from `AuthIntentGate`; only the newest intent may win.
  final int? intent;

  UserSignUpParams({
    required this.email,
    required this.name,
    required this.password,
    this.intent,
  });
}
