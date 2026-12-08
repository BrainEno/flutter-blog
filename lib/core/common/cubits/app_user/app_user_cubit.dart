import 'package:belog/core/common/identity/device_identity.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../entities/user.dart';

part 'app_user_state.dart';

/// The app's identity: who is signed in, as the origin sees it.
///
/// The cubit belongs to the origin the app is talking to (ADR 0012): a
/// runtime backend switch throws it away and builds it again for the new
/// origin, because a session that survived a switch would show an account
/// the new backend does not know.
///
/// The device half outlives the origin, so it cannot hold this cubit - a
/// switch would leave it holding a closed one. It keeps its own copy of the
/// account instead, and this cubit is what publishes into it: the optional
/// [AccountChangeListener] is the port, and the device half reads the copy
/// (see `DeviceIdentity`).
class AppUserCubit extends Cubit<AppUserState> {
  AppUserCubit({AccountChangeListener? listener})
    : _listener = listener,
      super(AppUserInitial());

  /// Where the account is published, if anywhere.
  ///
  /// Optional because the cubit is also used on its own - in a widget test,
  /// or in a feature that only wants the identity - and a test has no device
  /// half to publish to.
  final AccountChangeListener? _listener;

  final ValueNotifier<int> _identityRevision = ValueNotifier<int>(0);

  /// Synchronous invalidation signal for account-sensitive screens. The
  /// ordinary Cubit stream remains unchanged; listeners should inspect
  /// [state], not treat this revision as an authorization claim.
  ValueListenable<int> get identityRevision => _identityRevision;

  void updateUser(User? user) {
    if (user == null) {
      emit(AppUserInitial());
    } else {
      emit(AppUserLoggedIn(user));
    }
    _identityRevision.value++;
    _listener?.onAccountChanged(user?.id);
  }

  @override
  Future<void> close() {
    if (!isClosed) {
      _identityRevision.dispose();
      // The account is gone with the origin. The device half keeps its own
      // copy of it, and a copy of an account nobody is signed in as is a
      // reader's marks filed under the wrong account - so the copy is
      // cleared here rather than left to answer for a session that no longer
      // exists.
      _listener?.onAccountChanged(null);
    }
    return super.close();
  }
}
