import 'package:belog/core/error/failures.dart';

/// What a Notion request could not do, said in the vocabulary the app
/// already has.
///
/// The codes are the stable part: they are what a failure carries, what a
/// reader's message is chosen by, and what a log line says. The message is
/// display-safe Chinese, like every other failure in this app.
///
/// Nothing here carries the token, the request body or the raw response's
/// prose: a Notion response can echo the integration's own content, and this
/// object ends up in a log a human reads. Notion's own *machine code* is the
/// one part that travels, because it names a cause without quoting anybody
/// ([notionCode]).
class NotionApiException implements Exception {
  const NotionApiException({
    required this.code,
    required this.message,
    required this.kind,
    this.statusCode,
    this.retryAfter,
    this.notionCode,
  });

  /// The app refused its own request before asking.
  ///
  /// Notion's limits are known here (`100` children per append), so a request
  /// that is over one is a bug in the caller and not a fact about the
  /// workspace. Saying so locally costs nothing and reads better than the 400
  /// the API would have answered with - and a caller that never asked cannot
  /// have left a half-written batch in the author's page.
  static const String codeRefusedLocally = 'notion.refused_locally';

  /// The token is missing, or Notion did not accept it.
  ///
  /// 401, and also the case where the app has no token at all - asking a
  /// server with no credential is the same mistake as sending a wrong one.
  static const String codeUnauthorized = 'notion.unauthorized';

  /// The integration may not read what it asked for.
  ///
  /// 403: the integration exists and the token is good, but the data source
  /// was never shared with it. That is a different mistake from a wrong
  /// token, and the reader needs to be told which one it is.
  static const String codeForbidden = 'notion.forbidden';

  /// The data source or the page is not there.
  static const String codeNotFound = 'notion.not_found';

  /// Notion refused the request's shape.
  static const String codeBadRequest = 'notion.bad_request';

  /// The workspace's quota is spent.
  ///
  /// Notion's quota is shared by everyone in the workspace, so this is often
  /// not the reader's own doing - and `Retry-After` can be longer than a
  /// minute. The client waits as long as it is willing to and then says so.
  static const String codeRateLimited = 'notion.rate_limited';

  /// The answer is real, but it is not the whole answer.
  ///
  /// Notion caps what one query may return and says so instead of quietly
  /// handing over fewer rows: `request_status.incomplete_reason` on the
  /// answer, or a 406 `row_limit_exceeded`. A list built from it is a list
  /// that may be missing rows, and the app has to be able to say that rather
  /// than let a reader believe they had reached the end.
  static const String codeIncomplete = 'notion.incomplete';

  /// Notion is unavailable or busy.
  ///
  /// 5xx and 529: the request may succeed if it is made again.
  static const String codeServerError = 'notion.server_error';

  /// The request never reached Notion.
  static const String codeNetwork = 'notion.network';

  /// The request took longer than the client waits.
  static const String codeTimeout = 'notion.timeout';

  /// The answer was not the shape the API documents.
  static const String codeParse = 'notion.parse';

  /// The stable machine code.
  final String code;

  /// The display-safe sentence.
  final String message;

  /// How the failure should be classified for the reader.
  final FailureKind kind;

  /// The HTTP status, when the request got one.
  final int? statusCode;

  /// How long Notion asked the client to wait, when it said so.
  ///
  /// Null means Notion did not say, and the client used its own backoff.
  final Duration? retryAfter;

  /// Notion's own machine code for this answer, when the body carried one.
  ///
  /// `validation_error`, `object_not_found`, `rate_limited`, `unsupported_request`
  /// - the documented vocabulary, which is stable and names a cause. It is the
  /// one part of an error body this app keeps: the sibling `message` is free
  /// text that quotes the rejected value back, and an exception object of this
  /// class ends up in a log a human reads and in a screen a reader sees. So the
  /// reason is carried as a code and the *app's own* knowledge of what it sent
  /// says which field broke - the write account already names every column and
  /// every block it was carrying, and it names them in the reader's language
  /// rather than in Notion's.
  ///
  /// Only a token-shaped value survives the read (`[a-z][a-z0-9_]*`), so a
  /// response that puts prose in this field contributes nothing here.
  final String? notionCode;

  /// The failure this exception becomes.
  Failure toFailure() => Failure(message, kind: kind, code: code);

  @override
  String toString() => 'NotionApiException($code, status: $statusCode)';
}
