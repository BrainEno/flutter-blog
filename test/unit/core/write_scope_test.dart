import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:flutter_test/flutter_test.dart';

/// A write scope is opaque to the domain, and claiming it back is one line with
/// one behavior (ADR 0010).
///
/// The point is not that a cast works - the language does that. It is that a
/// scope issued by another source cannot be *used* quietly: every no-wave
/// repository body funnels through [NowaveSessionFence.from], so a foreign token
/// produces one message in the source's own layer instead of a write that
/// carries nobody's identity, or somebody else's.
void main() {
  const fence = NowaveSessionFence(userId: 'author', generation: 3);
  // A scope another source would issue: valid for the domain parameter, and
  // nothing more. Declared next to `fence` because both narrowing helpers have
  // to be shown refusing it.
  const foreign = _OtherSourceScope();

  test('the same account and generation compare as one scope', () {
    // Every domain-side re-check of a cached plan or grant is `scope == scope`, so
    // equality has to be by value: identity comparison would call a rebuild a
    // session change and discard work that was always allowed. The values are read
    // off `fence` at runtime because that is what a coordinator does per sheet -
    // and because a `const` here would be canonicalized into `fence` itself,
    // letting identity comparison pass a test that is supposed to be about value.
    final reminted = NowaveSessionFence(
      userId: fence.userId,
      generation: fence.generation,
    );
    expect(reminted, isNot(same(fence)));
    expect(reminted, fence);
    expect(reminted.hashCode, fence.hashCode);
    // The other half: the same values that join two fences are what separate a
    // fence from the next session, or from another account.
    expect(
      NowaveSessionFence(userId: fence.userId, generation: 4),
      isNot(fence),
    );
    expect(
      NowaveSessionFence(userId: 'nobody', generation: fence.generation),
      isNot(fence),
    );
  });

  test('a scope that skips the override compares by identity', () {
    // The fallback an un-overridden `WriteScope` inherits is identity, which fails
    // closed: a plan bound to a stored scope refuses to act for a look-alike
    // object rather than acting for whoever holds one now. Pinned because that
    // fallback is exactly what the guard test's equality rule exists to prevent.
    expect(foreign == _OtherSourceScope(), isFalse);
  });

  test('a fence satisfies the domain parameter type', () {
    // The nominal relation the migration rests on: a caller that already holds a
    // fence can hand it to anything taking a scope, which is why not one call
    // site in presentation or the usecases had to change.
    expect(fence, isA<WriteScope>());
  });

  test('from returns the same snapshot, not a copy', () {
    expect(NowaveSessionFence.from(fence), same(fence));
  });

  test('a foreign scope is refused, and says why', () {
    expect(
      () => NowaveSessionFence.from(foreign),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('another content source'),
        ),
      ),
      reason: '外来的 scope 不许被读成「没有身份」——那正是把写操作送错地方的方式',
    );
  });

  test('fromOrNull keeps "no scope captured" a value, not an error', () {
    // `BlogRepository`'s parameter is nullable and the null branch is a real
    // path (an unfenced attempt), so narrowing must not turn it into a failure:
    // inventing a scope here would be the invention the opaque type prevents.
    expect(NowaveSessionFence.fromOrNull(null), isNull);
    expect(NowaveSessionFence.fromOrNull(fence), same(fence));
    expect(() => NowaveSessionFence.fromOrNull(foreign), throwsStateError);
  });
}

/// A scope the way another source would issue one: it satisfies the domain's
/// parameter type and nothing more.
class _OtherSourceScope implements WriteScope {
  const _OtherSourceScope();
}
