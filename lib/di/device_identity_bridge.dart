import 'package:belog/core/common/identity/device_identity.dart';

/// The adapter between the origin's identity and the device's identity.
///
/// The device half owns the reading history and the marks that go with it,
/// and both are filed per account. The account itself belongs to the origin
/// (ADR 0012): a runtime backend switch throws the session and the signed-in
/// user away and builds them again for the new origin. So the device half
/// may not hold the origin's cubit - after a switch it would be holding a
/// closed one - and this is what crosses the line instead.
///
/// The origin's cubit says who is signed in; the bridge publishes it into the
/// device's [DeviceIdentity], and the device half reads that copy. It carries
/// identity, not authority: it says whose rows these are, never whether the
/// reader may read them.
class DeviceIdentityBridge implements AccountChangeListener {
  DeviceIdentityBridge({required DeviceIdentity device}) : _device = device;

  final DeviceIdentity _device;

  @override
  void onAccountChanged(String? userId) {
    // An account without an id is not an account. The device's rows are
    // filed per account, and an empty id would file them under nobody - so
    // it reads as "signed out", which is what it is.
    _device.publish(userId == null || userId.isEmpty ? null : userId);
  }
}
