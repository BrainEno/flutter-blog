import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

/// A badge count that belongs to the account that is signed in.
///
/// The unread notifications and the unread messages are two different
/// numbers read from two different places, and the two cubits that read
/// them were nearly line for line the same: subscribe to the identity,
/// reset to zero when the account changes, build a session fence, refuse
/// a response that belongs to a session that has ended, and drop the
/// answer of a refresh that something newer has superseded.
///
/// That is the part that is genuinely the same, and it is the part that
/// has to be right: a count that survives a sign-out, or that one
/// account's number is shown to another, is the kind of mistake a user
/// notices and cannot explain. Three changes - a new sign-in that should
/// refresh, a fence that should be stricter - would have meant editing
/// both, and the one that was missed is the one a user sees.
///
/// What differs is left to the subclass: what the number is read from,
/// and what it means. The notification count is exact - the server
/// counts. The message count is an approximation, because the API has
/// no global unread count and no cursor on the conversation list; it
/// sums the unread counts of the newest conversations and is therefore
/// a lower bound. A subclass that cannot read an exact number says so
/// in its own documentation, because a reader who only sees "3" cannot
/// tell the two apart.
///
/// The count is emitted as a plain `int`. `0` means "show nothing":
/// nobody is signed in, the inbox is clear, or the check could not be
/// answered. The one thing the badge never does is invent a number - a
/// failed refresh keeps whatever it knew (`0` on a cold start).
///
/// ## Starting the badge
///
/// A subclass calls [start] at the end of its own constructor. The read
/// needs the subclass's repository, and a repository that is a field of
/// the subclass is not yet assigned while the base constructor runs; a
/// base constructor that called the subclass's reader would read `null`
/// where it expected a repository. [start] is the line that says "the
/// subclass is ready", and it is deliberately not something the base
/// class can do on its own.
abstract class AccountScopedCountCubit extends Cubit<int> {
  AccountScopedCountCubit({required this.identity}) : super(0);

  /// The identity the count belongs to.
  final NowaveSessionIdentity identity;

  StreamSubscription<void>? _identitySubscription;

  /// Counts the refreshes this badge has started, so that a response from
  /// a superseded refresh cannot overwrite a newer one.
  int _refreshGeneration = 0;

  /// Whether [start] has already run.
  bool _started = false;

  /// Reads the count for the account the fence names.
  ///
  /// A negative count is read as "no count": the badge shows nothing
  /// rather than a negative number.
  Future<Either<Failure, int>> readCount(NowaveSessionFence fence);

  /// Starts the badge: it reads the count once, and it reads it again
  /// whenever the account changes.
  ///
  /// A subclass calls this at the end of its constructor. Calling it
  /// twice is harmless - the second call is ignored - so a subclass that
  /// is unsure does not have to be.
  ///
  /// The name says what it is for rather than who may call it: Dart has
  /// no way to mark a member as "for subclasses only" without a
  /// dependency this project does not have, and a name that says "start"
  /// is clearer at the call site than an annotation nobody can see.
  void start() {
    if (_started) return;
    _started = true;
    _identitySubscription = identity.identityChanges.listen((_) {
      // A different account must never inherit the previous account's
      // count, not even for the moment the request takes.
      if (!isClosed) emit(0);
      unawaited(refresh());
    });
    unawaited(refresh());
  }

  /// The fence of the account this badge belongs to, or null when nobody is
  /// signed in.
  NowaveSessionFence? get _fence {
    final userId = identity.activeUserId;
    final token = identity.accessToken;
    if (userId == null || userId.isEmpty) return null;
    if (token == null || token.isEmpty) return null;
    return NowaveSessionFence(
      userId: userId,
      generation: identity.sessionGeneration,
    );
  }

  bool _stillCurrent(NowaveSessionFence fence) =>
      identity.activeUserId == fence.userId &&
      identity.sessionGeneration == fence.generation;

  /// Reads the count again.
  ///
  /// Safe to call as often as the caller likes; a failure leaves the
  /// badge showing what it last knew. Only the latest started refresh
  /// may update it, and a failed refresh also invalidates older
  /// in-flight responses.
  Future<void> refresh() async {
    final requestGeneration = ++_refreshGeneration;
    final fence = _fence;
    if (fence == null) {
      if (!isClosed) emit(0);
      return;
    }
    final result = await readCount(fence);
    // A superseded request or response for a previous session cannot
    // overwrite the latest accepted count.
    if (isClosed ||
        requestGeneration != _refreshGeneration ||
        !_stillCurrent(fence)) {
      return;
    }
    result.fold((_) {}, (count) {
      if (!isClosed) emit(count < 0 ? 0 : count);
    });
  }

  @override
  Future<void> close() async {
    await _identitySubscription?.cancel();
    _identitySubscription = null;
    return super.close();
  }
}
