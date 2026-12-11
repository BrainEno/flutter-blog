import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/article_provenance.dart';

/// Where a copied article came from, kept on the device.
///
/// A port for exactly the reason [LocalArticleRepository] is one: the domain
/// decides what a copy means, and only the data layer knows it is SQLite. Two
/// methods, because the copy needs two questions - "have I copied this article
/// already", and "remember that this row came from that one".
///
/// Deleting the record is *not* on this port. A provenance row exists only to
/// explain a device row, so it goes when the device row goes, in the same
/// transaction as that delete (`SqliteLocalArticleStore.delete`). A port method
/// for it would be an instruction a caller could forget, and forgetting it
/// leaves an article the app claims is already copied while nothing on the
/// device came from it.
abstract interface class ArticleProvenanceStore {
  /// The copy made of [origin] in the source namespaced [originNamespace], or
  /// null when this device never copied it.
  ///
  /// [originNamespace] is part of the question, not decoration: two Notion
  /// workspaces share one API origin, so the ref alone names two articles
  /// (ADR 0013).
  Future<ArticleProvenance?> copyRecordOf({
    required ArticleRef origin,
    required String originNamespace,
  });

  /// Remembers that [provenance]'s device row came from that article.
  ///
  /// One record per origin: recording the same origin again replaces the
  /// earlier row, which is what a re-copy after a delete needs to do.
  Future<void> record(ArticleProvenance provenance);
}
