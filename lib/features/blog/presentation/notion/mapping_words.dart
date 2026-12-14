import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_mapping_rollup.dart';
import 'package:belog/l10n/app_localizations.dart';

// Says what a column mapping got wrong, in the reader's language.
//
// Two screens have to say it - the source settings page, where the mapping is
// typed, and a list, where the rows show what the mapping failed to read - and
// they must use one sentence for one problem, or a reader learns a phrase per
// screen and neither. ADR 0016 made these strings a diagnosis ("which column,
// what type"), so they are not decoration to be worded twice.
//
// The functions take `AppLocalizations` rather than a `BuildContext` so they
// can be called from a bloc or a test as well as from a widget.

/// The name of one slot, in the reader's language.
///
/// The configurable slots come first, and a field with no wording of its own is
/// still answered with the app's own key rather than guessed at - inventing a
/// label for a name nobody chose would point a reader at a control that is not
/// there.
///
/// `title`, `author`, `image` and `body` were left out until the write account.
/// The reading screens never report them (the mapper has no author slot, and a
/// title column is found by Notion's own mark rather than by the map), so the
/// omission cost nothing there; a confirmation before a write reports all four,
/// and there the label names a part of the article rather than a box on the
/// settings page. A field that is named in one screen and shown as a raw key in
/// another is the "one sentence per problem" rule broken in the other direction.
String notionFieldLabel(AppLocalizations l10n, String field) {
  return switch (field) {
    'date' => l10n.notionSourceFieldDate,
    'tags' => l10n.notionSourceFieldTags,
    'status' => l10n.notionSourceFieldStatus,
    'summary' => l10n.notionSourceFieldSummary,
    'slug' => l10n.notionSourceFieldSlug,
    'title' => l10n.notionSourceFieldTitle,
    'author' => l10n.notionSourceFieldAuthor,
    'image' => l10n.notionSourceFieldImage,
    'body' => l10n.notionSourceFieldBody,
    _ => field,
  };
}

/// One column that did not read, as a sentence.
///
/// The two problems stay apart in words as they are apart in the type: a
/// rename cures an absent column, and only a type check explains a column
/// that is there and holds something else. Merging the two sentences would
/// send a reader to rename a column that was already right.
String notionIssueSentence(AppLocalizations l10n, NotionPropertyIssue issue) {
  final field = notionFieldLabel(l10n, issue.field);
  return switch (issue.problem) {
    NotionPropertyProblem.absent => l10n.notionSourceIssueAbsent(
      field,
      issue.name,
    ),
    NotionPropertyProblem.wrongType => l10n.notionSourceIssueType(
      field,
      issue.name,
      issue.foundType ?? '',
    ),
  };
}

/// One counted finding: the sentence, and how many rows said it.
///
/// The count is what tells a reader whether this is one odd row or the
/// whole table, and it is the reason a per-row complaint had to be rolled
/// up before it reached a list.
String notionFindingSentence(
  AppLocalizations l10n,
  NotionMappingFinding finding,
) {
  final sentence = notionIssueSentence(l10n, finding.issue);
  return '$sentence ${l10n.notionMappingFindingRows(finding.rows)}';
}
