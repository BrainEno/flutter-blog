import 'package:flutter/material.dart';

/// One [RouteObserver] per branch navigator: a single observer instance must
/// never be attached to more than one navigator at a time. They notify
/// [RouteAware] pages when the route above them pops, for example so the
/// saved list can refresh after returning from the viewer.
///
/// They live here rather than in `app_router.dart` because the pages that
/// subscribe to them are also the pages the router imports. Keeping the
/// observers in the router would make every one of those pages import the
/// router back, and the import graph would close a cycle: router -> page ->
/// router. The observers are the one thing both sides genuinely need, so
/// they get a file of their own and neither side has to import the other.
final RouteObserver<ModalRoute<void>> feedRouteObserver =
    RouteObserver<ModalRoute<void>>();
final RouteObserver<ModalRoute<void>> searchRouteObserver =
    RouteObserver<ModalRoute<void>>();
final RouteObserver<ModalRoute<void>> savedRouteObserver =
    RouteObserver<ModalRoute<void>>();
final RouteObserver<ModalRoute<void>> profileRouteObserver =
    RouteObserver<ModalRoute<void>>();
