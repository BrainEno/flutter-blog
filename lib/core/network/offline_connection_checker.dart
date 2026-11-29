import 'package:belog/core/network/connection_checker.dart';

/// The [ConnectionChecker] of a boot that has no backend.
///
/// A local-only boot still registers the pages that ask "is this device
/// online?" - the offline library's own copy, the article lists' cached-first
/// paths - so the container has to answer. The answer is always false, and
/// that is the truth: with no `API_BASE_URL` there is no API origin, so no
/// API request can succeed, and a checker that claimed otherwise would send
/// repositories down a network path whose first step cannot work.
///
/// It is not a stub for tests: tests build their own checkers. This one exists
/// so production code never has to special-case "no checker registered".
class OfflineConnectionChecker implements ConnectionChecker {
  const OfflineConnectionChecker();

  @override
  Future<bool> get isConnected async => false;
}
