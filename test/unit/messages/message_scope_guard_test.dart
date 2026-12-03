// The scope is claimed back before this implementation knows anything else.
//
// `MessageRepositoryImpl` does not merely forward the ticket: it reads the
// account *out of* it, to refuse "add or remove yourself" and "start a
// conversation with yourself" - both of which the server would accept, leaving
// the reader in a conversation the screen cannot show. That makes the narrowing
// at the top of each method load-bearing rather than ceremonial, and two
// mistakes would stay invisible to every other test in the tree:
//
// - move `NowaveSessionFence.from` below the validation, and a foreign scope
//   stops failing loudly: it just starts looking like a bad request;
// - read the account from the authenticator instead of from the ticket, and the
//   rule answers for whoever is signed in now rather than for the account that
//   asked - which is the exact failure #104 was written against.
//
// So: the refusal happens with no request issued, and it moves with the ticket.

import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/features/messages/data/repositories/message_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A ticket from a source this implementation cannot serve. It satisfies
/// `WriteScope` structurally, and nominally means nothing here - which is the
/// whole point of ADR 0010's nominal typing.
class _OtherSourceScope implements WriteScope {
  const _OtherSourceScope();
}

const _foreignScope = _OtherSourceScope();

/// A conversation id the format checks accept, so the only rule left that can
/// refuse the call is the one reading the ticket.
const _conversation = '11111111-1111-4111-8111-111111111111';

class _Auth implements NowaveViewerAuthenticator {
  @override
  String? get accessToken => 'fake-token-a';

  @override
  String? get activeUserId => 'user-a';

  @override
  int get sessionGeneration => 1;

  @override
  Future<bool> refresh() async => false;
}

void main() {
  late int requests;
  late MessageRepositoryImpl repository;

  setUp(() {
    requests = 0;
    repository = MessageRepositoryImpl(
      NowaveApiClient(
        baseUrl: Uri.parse('https://api.example.invalid'),
        authenticator: _Auth(),
        httpClient: MockClient((request) async {
          requests++;
          return http.Response('{"error":"unreachable"}', 500);
        }),
      ),
    );
  });

  String? codeOf(Either<Failure, Object> result) =>
      result.fold<String?>((failure) => failure.code, (_) => null);

  test('a foreign scope is refused on a read, before any request', () async {
    await expectLater(
      repository.conversations(fence: _foreignScope),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('another content source'),
        ),
      ),
    );
    expect(requests, 0, reason: 'the refusal must not reach the network');
  });

  test('a foreign scope is refused on a write, before its rule runs', () async {
    // A malformed id would answer with a validation failure instead; a foreign
    // ticket must not be downgraded to that shape.
    await expectLater(
      repository.updateParticipants(
        _conversation,
        addUserIds: const <String>['user-a'],
        fence: _foreignScope,
      ),
      throwsStateError,
    );
    expect(requests, 0);
  });

  test('the participant rule is keyed to the ticket', () async {
    const mine = NowaveSessionFence(userId: 'user-a', generation: 1);
    expect(
      codeOf(
        await repository.updateParticipants(
          _conversation,
          addUserIds: const <String>['user-a'],
          fence: mine,
        ),
      ),
      'messages.participantsInvalid',
    );
    expect(requests, 0, reason: 'refused locally, as the contract says');

    // The same call for another account is not refused. Without this half the
    // rule would pass by rejecting every participant update.
    expect(
      codeOf(
        await repository.updateParticipants(
          _conversation,
          addUserIds: const <String>['user-b'],
          fence: mine,
        ),
      ),
      isNotNull,
    );
    expect(requests, 1, reason: 'the one request the rule let through');
  });

  test('the self-message refusal reads the ticket, not the session', () async {
    const mine = NowaveSessionFence(userId: 'user-a', generation: 1);
    expect(
      codeOf(
        await repository.startConversation(
          fence: mine,
          recipientId: 'user-a',
          idempotencyKey: 'key-1',
        ),
      ),
      'messages.invalid',
      reason: 'a well-formed recipient, so only the self-rule can refuse it',
    );
    expect(requests, 0);

    // The same ticket with another recipient is not refused by that rule.
    expect(
      codeOf(
        await repository.startConversation(
          fence: mine,
          recipientId: 'user-b',
          idempotencyKey: 'key-2',
        ),
      ),
      isNotNull,
      reason: 'the stubbed server answers 500; the rule stayed out of the way',
    );
    expect(requests, 1);

    // The discriminator: the signed-in identity is still user-a, so a rule keyed
    // to the *session* would refuse this one. It does not. What stops it is the
    // client's own `_requireSessionFence`, which runs before the request is
    // built - so the account mismatch never reaches the socket, and that is a
    // different guard with a different message, not this rule.
    final other = await repository.startConversation(
      fence: const NowaveSessionFence(userId: 'user-b', generation: 4),
      recipientId: 'user-a',
      idempotencyKey: 'key-3',
    );
    expect(
      codeOf(other),
      isNot('messages.invalid'),
      reason: 'not "yourself" when the ticket belongs to somebody else',
    );
    expect(requests, 1, reason: 'the guard that refused it never reached HTTP');
    expect(codeOf(other), isNotNull, reason: 'it still reported a failure');
  });
}
