import 'package:belog/core/common/cubits/account_scoped_count_cubit.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/features/notifications/domain/repositories/notification_repository.dart';
import 'package:fpdart/fpdart.dart';

/// The number of unread notifications, for the profile menu badge.
///
/// The server counts them, so this number is **exact** - which is what
/// separates it from the message badge next to it, where the API has no
/// global count and the number is a lower bound. The two look alike on
/// screen, so the difference is written down here and in the label the
/// screen reader reads.
///
/// The state is a plain count because that is all the badge shows. `0` means
/// "show nothing": nobody is signed in, the inbox is clear, or the check could
/// not be answered. The one thing the badge never does is invent a number - a
/// failed refresh keeps whatever it knew (`0` on a cold start).
///
/// It reads once when the profile opens, whenever the account changes, and when
/// the caller asks (returning from the inbox). It does not poll: no-wave has no
/// push channel, so a badge that refreshed on a timer would only spend requests
/// to stay stale for as long as the user watches it.
///
/// The reading, the account fence and the refresh rules are shared with the
/// message badge - see [AccountScopedCountCubit].
class NotificationBadgeCubit extends AccountScopedCountCubit {
  NotificationBadgeCubit({
    required this.repository,
    required super.identity,
  }) : super() {
    // The repository is assigned by now, so the badge can read the count.
    start();
  }

  final NotificationRepository repository;

  @override
  Future<Either<Failure, int>> readCount(NowaveSessionFence fence) =>
      repository.unreadCount(fence: fence);
}
