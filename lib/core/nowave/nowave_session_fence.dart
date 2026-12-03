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
final class NowaveSessionFence implements WriteScope {
  const NowaveSessionFence({required this.userId, required this.generation});

  final String userId;
  final int generation;

  /// Two fences naming the same account and session generation are the same
  /// scope, and the question they have to answer is exactly that.
  ///
  /// A fence is re-minted wherever a session is read (`EditorNotionCoordinator`
  /// builds one per sheet from `userId` / `generation`), so identity comparison
  /// would call a rebuild a session change: a multi-step operation - a Notion
  /// preview plan - would be discarded for no reason, or refused at apply time
  /// while the account never moved. Value equality is also what lets a domain
  /// file compare scopes at all (ADR 0010's 补记): the plan asks "same scope?"
  /// and nothing else, and this is where "same" is decided.
  ///
  /// `final class` is what makes `is` enough here: a subclass with state of its
  /// own could otherwise compare equal to a fence that lacks it, and that
  /// subclass is the one thing an identity snapshot must not be.
  @override
  bool operator ==(Object other) =>
      other is NowaveSessionFence &&
      other.userId == userId &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(userId, generation);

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
