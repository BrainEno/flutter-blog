import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/common/identity/device_identity.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the device half hears.
class _RecordingListener implements AccountChangeListener {
  final seen = <String?>[];

  @override
  void onAccountChanged(String? userId) => seen.add(userId);
}

User _user(String id) => User(
  id: id,
  email: '$id@example.invalid',
  name: id,
  updatedAt: DateTime.utc(2026),
);

void main() {
  test(
    'identity revision notifies synchronously after state changes',
    () async {
      final cubit = AppUserCubit();
      addTearDown(cubit.close);
      final observed = <String?>[];
      cubit.identityRevision.addListener(() {
        final state = cubit.state;
        observed.add(state is AppUserLoggedIn ? state.user.id : null);
      });

      cubit.updateUser(_user('a'));
      cubit.updateUser(_user('b'));
      cubit.updateUser(_user('a'));
      cubit.updateUser(null);
      expect(observed, ['a', 'b', 'a', null]);
      expect(cubit.identityRevision.value, 4);
    },
  );

  test(
    'the account is published to the listener, and cleared on close',
    () async {
      // The device half keeps its own copy of the account (ADR 0012), and the
      // origin's cubit is what publishes into it.
      final listener = _RecordingListener();
      final cubit = AppUserCubit(listener: listener);

      cubit.updateUser(_user('ann'));
      expect(listener.seen, ['ann']);

      cubit.updateUser(null);
      expect(listener.seen, ['ann', null]);

      // The account is gone with the origin: a cubit that is closed must not
      // leave the device half answering for a session that no longer exists.
      cubit.updateUser(_user('bo'));
      await cubit.close();
      expect(listener.seen, ['ann', null, 'bo', null]);
    },
  );
}
