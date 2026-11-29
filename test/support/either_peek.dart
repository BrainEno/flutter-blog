import 'package:belog/core/error/failures.dart';
import 'package:fpdart/fpdart.dart';

/// Reads a repository answer without asserting on the wrapper twice.
///
/// `.value` is the data, `.code` the stable failure code and `.asFailure` the
/// failure itself: a test that unwraps `Either` by hand ends up checking the
/// plumbing instead of the behaviour.
extension EitherPeek<T> on Either<Failure, T> {
  T? get value => fold<T?>((_) => null, (data) => data);

  String? get code => fold<String?>((failure) => failure.code, (_) => null);

  Failure? get asFailure => fold<Failure?>((failure) => failure, (_) => null);
}

/// The same three reads on an awaited repository call, so a test can write
/// `await repository.count().value` instead of naming the wrapper twice.
extension EitherFuturePeek<T> on Future<Either<Failure, T>> {
  Future<T?> get value async => (await this).value;

  Future<String?> get code async => (await this).code;

  Future<Failure?> get asFailure async => (await this).asFailure;
}
