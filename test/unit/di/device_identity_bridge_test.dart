import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// The crossing between the origin's identity and the device's.
///
/// The device half owns the rows that are filed per account, and it outlives
/// the origin (ADR 0012): the reading history is the device's, and only the
/// namespace it is filed under follows the origin. So the account has to
/// reach the device half without the device half ever holding anything the
/// origin's scope owns - which is what the bridge is for.
void main() {
  test('the bridge publishes the account into the device identity', () {
    final device = DeviceIdentity();
    addTearDown(device.dispose);
    final bridge = DeviceIdentityBridge(device: device);

    expect(device.userId, isNull);

    bridge.onAccountChanged('ann');
    expect(device.userId, 'ann');

    bridge.onAccountChanged(null);
    expect(device.userId, isNull);
  });

  test('the same account twice is not a change', () {
    final device = DeviceIdentity();
    addTearDown(device.dispose);
    final bridge = DeviceIdentityBridge(device: device);
    final seen = <String?>[];
    device.addListener(() => seen.add(device.userId));

    bridge.onAccountChanged('ann');
    // A profile update publishes the same account again, and the reader's
    // lists must not rebuild because their name changed.
    bridge.onAccountChanged('ann');
    bridge.onAccountChanged('bo');
    bridge.onAccountChanged(null);

    expect(seen, ['ann', 'bo', null]);
  });

  test('an account without an id reads as signed out', () {
    final device = DeviceIdentity();
    addTearDown(device.dispose);
    final bridge = DeviceIdentityBridge(device: device);

    // The device's rows are filed per account, and an empty id would file
    // them under nobody.
    bridge.onAccountChanged('');
    expect(device.userId, isNull);
  });
}
