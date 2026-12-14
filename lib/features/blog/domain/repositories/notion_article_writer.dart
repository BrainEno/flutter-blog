import 'package:belog/features/blog/domain/notion/notion_write_back.dart';

/// Writing one article back into the Notion page it came from.
///
/// The tenth slice's port, [NotionWriteRepository], took the parts of a write as
/// arguments and reported one outcome. This one takes the agreement the author
/// confirmed and answers as it goes, because the screen that shows a write has to
/// keep counting while it runs: an author watching six requests is watching the
/// number they approved, and a screen that only reports at the end cannot tell
/// them whether the row is half-written.
///
/// A stream is the whole shape of the promise. Every event either says a request
/// landed or ends the write, and an ending event always carries how many landed.
/// Nothing here is retried: no idempotency key exists on Notion's append, so a
/// second attempt at a batch that may have arrived is how one paragraph ends up in
/// the author's page twice (ADR 0015).
///
/// The implementation lives in the data layer and is the only thing in the app that
/// calls `PATCH /v1/pages/{id}` or `PATCH /v1/blocks/{id}/children`.
abstract interface class NotionArticleWriter {
  /// Sends [ask]'s requests, in order, and reports each one.
  ///
  /// The stream ends after the terminal event, and a caller that stops listening
  /// stops the write - which is what a closed confirmation sheet means. A caller
  /// that wants the write to finish has to keep the subscription open; this is the
  /// opposite of a fire-and-forget method, and deliberately so: the point of the
  /// screen is that a person is watching.
  Stream<NotionWriteBackResult> write(NotionWriteAsk ask);
}
