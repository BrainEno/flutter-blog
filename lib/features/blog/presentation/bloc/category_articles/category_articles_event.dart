part of 'category_articles_bloc.dart';

@immutable
sealed class CategoryArticlesEvent {}

/// Opens (or re-opens) the list for the category with [slug].
final class CategoryArticlesRequested extends CategoryArticlesEvent {
  CategoryArticlesRequested({required this.slug});

  final String slug;
}

/// Pull-to-refresh: re-read the name and the first page for the same slug.
final class CategoryArticlesRefreshed extends CategoryArticlesEvent {}

/// Scrolls into the next page.
///
/// The list asks for this by itself when it reaches its end, and it only
/// does that while no page has failed - a failed page waits for the
/// reader, who says so with [CategoryArticlesMoreRetried].
final class CategoryArticlesMoreRequested extends CategoryArticlesEvent {}

/// Asks for the next page again, after one failed.
///
/// This is the only way a failed page is asked for a second time.
final class CategoryArticlesMoreRetried extends CategoryArticlesEvent {}
