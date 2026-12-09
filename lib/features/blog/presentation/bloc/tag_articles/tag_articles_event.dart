part of 'tag_articles_bloc.dart';

@immutable
sealed class TagArticlesEvent {}

/// Opens (or re-opens) the list for [tag], the name stored on the article.
final class TagArticlesRequested extends TagArticlesEvent {
  final String tag;

  TagArticlesRequested({required this.tag});
}

/// Pull-to-refresh: re-read the first page for the same tag.
final class TagArticlesRefreshed extends TagArticlesEvent {}

/// Scrolls into the next page.
///
/// The list asks for this by itself when it reaches its end, and it only
/// does that while no page has failed - a failed page waits for the
/// reader, who says so with [TagArticlesMoreRetried].
final class TagArticlesMoreRequested extends TagArticlesEvent {}

/// Asks for the next page again, after one failed.
///
/// This is the only way a failed page is asked for a second time.
final class TagArticlesMoreRetried extends TagArticlesEvent {}
