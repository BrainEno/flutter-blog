import 'package:belog/features/blog/domain/entities/blog.dart';

/// Deferred view operation: preparation captures the viewer at render time,
/// while the actual network call is delayed until the page has painted.
typedef PreparedArticleView = Future<void> Function();

abstract interface class ArticleViewRecorder {
  /// Prepares the recording of one read, or null when there is nothing to
  /// record.
  ///
  /// Null is the honest answer for a source that keeps no count: a Notion
  /// page carries no counter and no endpoint to report one to, and a source
  /// that has no count must not have the count of the server underneath it.
  PreparedArticleView? prepare(Blog article);
}

/// A recorder that counts nothing.
///
/// The Notion source has no view count, so it registers this instead of the
/// backend's recorder. Registering it in the source's own scope is what
/// makes it win: the scope's registrations shadow the ones below it, so a
/// page read from a workspace is never reported as a page read from the
/// backend - and the backend never hears about an article it does not have.
class SilentArticleViewRecorder implements ArticleViewRecorder {
  const SilentArticleViewRecorder();

  @override
  PreparedArticleView? prepare(Blog article) => null;
}

/// Prepares best-effort reader telemetry. Unknown cache editions are skipped
/// rather than silently attributing a view to a guessed content language.
class RecordArticleView {
  const RecordArticleView(this.recorder);
  final ArticleViewRecorder recorder;

  PreparedArticleView? prepare(Blog article) {
    if (article.isDraft ||
        !RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(article.id) ||
        !const {'zh-CN', 'zh-TW', 'en'}.contains(article.locale)) {
      return null;
    }
    return recorder.prepare(article);
  }
}
