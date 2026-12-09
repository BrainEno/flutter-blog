import 'dart:async';

import 'package:belog/core/utils/app_logger.dart';

/// Releases a registration without letting its failure stop the others.
///
/// GetIt disposes a scope's registrations in reverse order and stops at the
/// first one that throws: the registrations after it are never released, and
/// the scope is left half-destroyed - a scope GetIt then refuses to drop
/// again, because it is already popping.
///
/// A runtime backend switch throws a whole scope away (ADR 0012), so a
/// resource that fails to close must not take the rest of the origin's layer
/// with it. The failure is logged and swallowed: the point is that the other
/// resources are still released, and that the scope really goes away.
Future<void> disposeSafely(
  String what,
  FutureOr<void> Function() release,
) async {
  try {
    await release();
  } catch (error, stackTrace) {
    AppLogger.error(
      'releasing $what failed',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
