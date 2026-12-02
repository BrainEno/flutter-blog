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
    expect(
      () => NowaveSessionFence.fromOrNull(foreign),
      throwsStateError,
    );
  });
}

/// A scope the way another source would issue one: it satisfies the domain's
/// parameter type and nothing more.
class _OtherSourceScope implements WriteScope {
  const _OtherSourceScope();
}
