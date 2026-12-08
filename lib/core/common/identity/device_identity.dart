import 'package:flutter/foundation.dart';

/// Told when the signed-in account changes.
///
/// The account belongs to the origin the app is talking to, and the device
/// half outlives that origin (ADR 0012): a runtime backend switch throws the
/// session and the signed-in user away and builds them again for the new
/// origin. So the device half may not hold the origin's cubit - it would be
/// holding a closed one - and this port is how the account reaches the device
/// half instead.
///
/// It carries identity, not authority. It says *whose* rows these are, never
/// whether the reader may read them: an account id published here has not
/// thereby granted anything, and a device that published one has not thereby
/// proved it to anybody.
abstract interface class AccountChangeListener {
  /// The signed-in account changed. Null means nobody is signed in.
  void onAccountChanged(String? userId);
}

/// The account the device's own rows belong to.
///
/// The device's rows - the reading history, and the marks that go with it -
/// are filed per account, and they outlive the origin they were written
/// against: the database stays open across a runtime backend switch
/// (ADR 0012), so the rows stay and the question becomes "whose rows are
/// these" again.
///
/// This is the answer, on the device's side of the line. It is a value and a
/// signal and nothing else: the origin half publishes into it through an
/// [AccountChangeListener] (the bridge in `lib/di/`), and the device half
/// reads it. It knows nothing about sessions, tokens or permissions - which
/// is the point, because a device half that could answer "may this reader
/// read that?" would be holding a copy of the origin's authority, and the
/// origin's authority is exactly what a backend switch replaces.
class DeviceIdentity extends ChangeNotifier {
  String? _userId;

  /// The signed-in account's id, or null when nobody is signed in.
  String? get userId => _userId;

  /// Publishes the signed-in account, or clears it with null.
  ///
  /// The same account twice is not a change: the origin publishes on every
  /// profile update, and a reader's lists must not rebuild because their
  /// name changed.
  void publish(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    notifyListeners();
  }
}
