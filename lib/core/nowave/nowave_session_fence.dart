import 'package:belog/core/content_source/write_scope.dart';

/// Identity snapshot for a multi-step operation. It contains no bearer token
/// and is a local safety fence, never an authorization claim sent to the API.
///
/// It is what the no-wave source issues for a [WriteScope]: the domain takes the
/// opaque scope (ADR 0010), and a no-wave repository turns it back into this
/// type at its own boundary with [NowaveSessionFence.from] /
/// [NowaveSessionFence.fromOrNull]. Narrowing here rather than in a domain
/// signature keeps the check next to the code that needs `userId` and
/// `generation`, and it keeps "this scope is not ours" impossible to ignore: the
/// cast has one implementation, in the source's own layer, with one message.
class NowaveSessionFence implements WriteScope {
  const NowaveSessionFence({required this.userId, required this.generation});

  final String userId;
  final int generation;

  /// The no-wave view of a scope a repository was handed.
  ///
  /// A foreign scope here is a wiring bug, not a runtime state: today every
  /// caller of a no-wave repository reaches it through a no-wave session. It is
  /// a `StateError` and not an `ArgumentError` for that reason - it is the app
  /// that is inconsistent, and no user input produces it. When a second source
  /// starts calling the same domain method, this is the line that has to become
  /// a decision (route by capability), and the compiler will show every caller.
  static NowaveSessionFence from(WriteScope scope) => switch (scope) {
    final NowaveSessionFence fence => fence,
    _ => throw StateError(
      'A no-wave repository was handed a scope from another content source.',
    ),
  };

  /// [from] for the signatures where "no scope captured" is a legal value.
  ///
  /// `null` stays `null` instead of becoming a failure: the nullable parameter
  /// means "this write may go unauthenticated", which the data source already
  /// handles, and inventing a scope here would be the same invention the
  /// opaque type exists to prevent.
  static NowaveSessionFence? fromOrNull(WriteScope? scope) => switch (scope) {
    null => null,
    final NowaveSessionFence fence => fence,
    _ => throw StateError(
      'A no-wave repository was handed a scope from another content source.',
    ),
  };
}
