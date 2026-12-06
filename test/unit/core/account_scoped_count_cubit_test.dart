import 'dart:async';

import 'package:belog/core/common/cubits/account_scoped_count_cubit.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

/// An identity a test can move between accounts.
class _Identity implements NowaveSessionIdentity {
  String? userId = 'user-a';
  String? token = 'token-a';
  int generation = 1;
  final controller = StreamController<void>.broadcast(sync: true);

  @override
  String? get activeUserId => userId;

  @override
  String? get accessToken => token;

  @override
  int get sessionGeneration => generation;

  @override
  Stream<void> get identityChanges => controller.stream;

  void replace(String? user) {
    generation++;
    userId = user;
    token = user == null ? null : 'token-replacement';
    controller.add(null);
  }
}

/// A badge over a number the test decides, standing in for the two real
/// ones: the exact server count and the approximate conversation sum.
class _CountCubit extends AccountScopedCountCubit {
  _CountCubit({required super.identity, required this.counts}) : super();

  /// What the count is, per account.
  final Map<String, int> counts;

  /// The gate a response waits on, per account, when set.
  final Map<String, Completer<void>> gates = {};

  /// The answers the reads give back, in the order they are asked for.
  ///
  /// Two refreshes of the same account are otherwise indistinguishable - they
  /// would both answer the account's count - so a test that wants to see
  /// which one the badge keeps scripts the two numbers here.
  final List<int> answers = [];

  /// Whether the read fails.
  bool fails = false;

  /// The fences the reader was handed.
  final List<NowaveSessionFence> fences = [];

  /// How many reads were asked for.
  int calls = 0;

  @override
  Future<Either<Failure, int>> readCount(NowaveSessionFence fence) async {
    calls++;
    fences.add(fence);
    // The answer is taken when the read is asked for, not when it lands.
    // Two reads in flight are told apart by the order they were asked in,
    // so a scripted number belongs to the request, not to the response.
    final scripted = answers.isEmpty ? null : answers.removeAt(0);
    final gate = gates[fence.userId];
    if (gate != null) await gate.future;
    if (fails) return left(const Failure('offline', kind: FailureKind.network));
    if (scripted != null) return right(scripted);
    return right(counts[fence.userId] ?? 0);
  }
}

/// Lets a read that was started in a constructor settle.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('the first read happens when the badge starts', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4});
    addTearDown(cubit.close);

    // Nothing is read before the subclass says it is ready: the repository
    // it would read from is not assigned until then.
    expect(cubit.calls, 0);

    cubit.start();
    await _settle();

    expect(cubit.state, 4);
    expect(cubit.calls, 1);
    expect(cubit.fences.single.userId, 'user-a');
  });

  test('starting twice does not read twice', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4});
    addTearDown(cubit.close);

    cubit.start();
    cubit.start();
    await _settle();

    expect(cubit.calls, 1);
  });

  test('nobody signed in means no badge and no request', () async {
    final identity = _Identity()
      ..userId = null
      ..token = null;
    final cubit = _CountCubit(identity: identity, counts: const {});
    addTearDown(cubit.close);

    cubit.start();
    await _settle();

    expect(cubit.state, 0);
    expect(cubit.calls, 0);
  });

  test('a failed read keeps what the badge already knew', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4});
    addTearDown(cubit.close);

    cubit.start();
    await _settle();
    expect(cubit.state, 4);

    cubit.fails = true;
    await cubit.refresh();

    // Offline is not "nothing unread".
    expect(cubit.state, 4);
  });

  test('a cold read that fails shows nothing', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4})
      ..fails = true;
    addTearDown(cubit.close);

    cubit.start();
    await _settle();

    expect(cubit.state, 0);
  });

  test('a negative count is shown as no count', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': -3});
    addTearDown(cubit.close);

    cubit.start();
    await _settle();

    expect(cubit.state, 0);
  });

  test('another account never inherits the previous count', () async {
    final identity = _Identity();
    final cubit = _CountCubit(
      identity: identity,
      counts: {'user-a': 4, 'user-b': 1},
    );
    addTearDown(cubit.close);

    cubit.start();
    await _settle();
    expect(cubit.state, 4);

    final seen = <int>[];
    final subscription = cubit.stream.listen(seen.add);
    addTearDown(subscription.cancel);
    identity.replace('user-b');
    await _settle();

    // Zero first, then the new account's number.
    expect(seen, [0, 1]);
    expect(cubit.state, 1);
  });

  test('signing out clears the badge', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4});
    addTearDown(cubit.close);

    cubit.start();
    await _settle();
    expect(cubit.state, 4);

    identity.replace(null);
    await _settle();

    expect(cubit.state, 0);
  });

  test('a late response for the previous account is dropped', () async {
    final identity = _Identity();
    final cubit = _CountCubit(
      identity: identity,
      counts: {'user-a': 4, 'user-b': 1},
    )..gates['user-a'] = Completer<void>();
    addTearDown(cubit.close);

    cubit.start();
    await _settle();

    identity.replace('user-b');
    await _settle();
    expect(cubit.state, 1);

    cubit.gates['user-a']!.complete();
    await _settle();

    // The old account's "4" must not be shown to the new one.
    expect(cubit.state, 1);
  });

  test('a late earlier refresh cannot overwrite a newer one', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4});
    addTearDown(cubit.close);

    cubit.start();
    await _settle();
    expect(cubit.state, 4);

    // Two refreshes in flight, each waiting on its own gate. The second
    // one is asked for last, so its answer is the one that counts.
    cubit.answers.addAll([1, 9]);
    final olderGate = Completer<void>();
    final newerGate = Completer<void>();
    cubit.gates['user-a'] = olderGate;
    final older = cubit.refresh();
    cubit.gates['user-a'] = newerGate;
    final newer = cubit.refresh();

    newerGate.complete();
    await newer;
    expect(cubit.state, 9);

    // The older answer arrives late and must not overwrite the newer one.
    olderGate.complete();
    await older;
    expect(cubit.state, 9);
  });

  test('a response after close cannot emit', () async {
    final identity = _Identity();
    final cubit = _CountCubit(identity: identity, counts: {'user-a': 4});
    final emitted = <int>[];
    final subscription = cubit.stream.listen(emitted.add);
    addTearDown(subscription.cancel);

    // The read is still in flight when the badge closes.
    final gate = Completer<void>();
    cubit.gates['user-a'] = gate;
    cubit.start();
    await cubit.close();

    // The answer arrives after the badge is gone and must be dropped.
    gate.complete();
    await _settle();

    expect(emitted, isEmpty);
    expect(cubit.state, 0);
  });
}
