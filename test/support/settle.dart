import 'package:flutter_test/flutter_test.dart';

/// Lets real database futures finish, then runs out route and dialog
/// transitions with fixed pumps.
///
/// Drift runs on the real event loop, so a widget test has to step outside the
/// fake clock (`tester.runAsync`) to see its results. `pumpAndSettle` is
/// avoided on purpose: a focused text field keeps a cursor ticker running, and
/// it never settles - which once cost a 45-minute CI timeout, not a verdict.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pump(const Duration(milliseconds: 400));
}
