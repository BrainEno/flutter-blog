import 'package:belog/core/common/cubits/account_scoped_count_cubit.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/features/messages/domain/repositories/message_repository.dart';
import 'package:belog/features/messages/presentation/bloc/message_inbox_cubit.dart';
import 'package:fpdart/fpdart.dart';

/// The unread-message total shown beside the profile's Messages entry.
///
/// The API has no global message unread-count endpoint and its conversation
/// list has no cursor. This badge therefore sums `unreadCount` from only the
/// newest [MessageInboxCubit.pageLimit] conversations; it must not be
/// presented as the exact total across the whole mailbox. The number is a
/// **lower bound**: a conversation outside the window is not counted, so the
/// real total is at least this large.
///
/// The reading, the account fence and the refresh rules are shared with the
/// notification badge - see [AccountScopedCountCubit]. What is specific to
/// messages is where the number comes from, and that it is an approximation
/// rather than a count.
///
/// The list is read when this cubit is created, when the account changes, and
/// when the caller explicitly refreshes it (for example, after closing the
/// inbox). It never polls. A failed read retains the last known count, while a
/// session fence and request generation prevent stale responses from leaking
/// across accounts or overwriting a newer refresh.
class MessageUnreadBadgeCubit extends AccountScopedCountCubit {
  MessageUnreadBadgeCubit({
    required this.repository,
    required super.identity,
  }) : super() {
    // The repository is assigned by now, so the badge can read the count.
    start();
  }

  final MessageRepository repository;

  @override
  Future<Either<Failure, int>> readCount(NowaveSessionFence fence) async {
    final result = await repository.conversations(
      fence: fence,
      limit: MessageInboxCubit.pageLimit,
    );
    return result.fold(
      (failure) => Left(failure),
      (conversations) {
        final unreadCount = conversations
            .take(MessageInboxCubit.pageLimit)
            .fold<int>(
              0,
              (total, conversation) =>
                  total +
                  (conversation.unreadCount < 0 ? 0 : conversation.unreadCount),
            );
        return Right(unreadCount);
      },
    );
  }
}
