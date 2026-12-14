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

  /// The record of the device row [localArticleId], when it is a copy.
  ///
  /// The reverse of [copyRecordOf], and the question a *write* has to ask: an
  /// article open on screen is named by its device row, and the page to write
  /// back to is a fact stored about that row. The forward question needs a page
  /// id the caller does not have - a reader who edited a copy on the device is
  /// looking at the copy, not at the workspace it came from.
  ///
  /// Null when the row is the device's own. That is an answer, not a failure: it
  /// means there is no page this text belongs to, which is the case an app that
  /// writes back must say out loud rather than guess a row for.
  Future<ArticleProvenance?> copyRecordOfLocalArticle(String localArticleId);

  /// Remembers that [provenance]'s device row came from that article.
  ///
  /// One record per origin: recording the same origin again replaces the
  /// earlier row, which is what a re-copy after a delete needs to do.
  Future<void> record(ArticleProvenance provenance);
}
