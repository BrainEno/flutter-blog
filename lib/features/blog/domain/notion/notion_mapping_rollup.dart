// Counting a list of mapped pages into one report is a domain rule, not a
// presentation one: it decides what a reader is told about their own
// configuration, and the same rule has to hold wherever the list is shown.
// This file reads `notion_article_mapper.dart` and nothing imports it back, so
// the field names stay in one place (ADR 0016).
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';

/// One column problem of a source table, counted over the rows it appeared in.
///
/// A feed page is dozens of rows read with the same map, so the same wrong
/// column name is reported dozens of times. A reminder that repeats a line per
/// article is worse than no reminder - it pushes the reader to dismiss the
/// whole notice rather than read the one fact in it (ADR 0016). This type
/// is that fact plus how often it was seen.
final class NotionMappingFinding {
  const NotionMappingFinding({required this.issue, required this.rows});

  /// Which slot, which configured name, and why it did not read.
  final NotionPropertyIssue issue;

  /// How many rows of the set reported it.
  ///
  /// Rows, not the articles the reader ends up seeing: a draft row is filtered
  /// out of the list, and it is still a row of the table whose columns are what
  /// they are. Saying "rows" is what keeps the number true when a third of the
  /// table is unpublished.
  final int rows;

  /// The app's name for the slot this finding is about.
  String get field => issue.field;

  /// The column name the map was told to read.
  String get name => issue.name;

  /// Whether the column was missing, or present with an unreadable type.
  NotionPropertyProblem get problem => issue.problem;

  /// The type Notion reported, when the column exists.
  String? get foundType => issue.foundType;

  @override
  bool operator ==(Object other) =>
      other is NotionMappingFinding &&
      other.issue == issue &&
      other.rows == rows;

  @override
  int get hashCode => Object.hash(issue, rows);

  @override
  String toString() => '$issue x$rows';
}

/// Rolls the per-page complaints of one fetched set into one ordered list.
///
/// [properties] is the map those pages were read with, and it is what turns a
/// name back into the slot it was meant to fill: the mapper reports a column it
/// could not find by **name** only (`unmappedProperties`), and "there is no
/// column called `Status`" is a complaint the reader cannot act on without
/// knowing it was the status slot that asked for it.
///
/// A name that no slot of [properties] claims is dropped rather than guessed
/// at. Both producers of `unmappedProperties` - the mapper's `_titleOf` and its
/// `_propertyNamed` - append a name only when it came out of the map, so an
/// unclaimed name means the map changed underneath the pages, and naming a slot
/// for it would be an invented clue pointing the reader at a setting that was
/// never the problem.
///
/// The result is ordered by [notionPropertyFields], then absent before
/// wrongType, then by name, so the same configuration reads out the same
/// sentence whatever order the rows arrived in.
List<NotionMappingFinding> rollUpNotionMappingIssues(
  Iterable<NotionMappedArticle> articles, {
  required NotionPropertyMap properties,
}) {
  final counted = <NotionPropertyIssue, int>{};
  for (final article in articles) {
    for (final issue in article.propertyIssues) {
      counted[issue] = (counted[issue] ?? 0) + 1;
    }
    // One row says a name is missing once per slot that asked for it, so the
    // same name appearing twice in one row is still one row for each of those
    // slots: deduplicate by name inside the row and let the slot expansion
    // below decide how many findings a row earns.
    for (final name in article.unmappedProperties.toSet()) {
      for (final field in notionPropertyFields) {
        if (properties.nameFor(field) != name) continue;
        final issue = NotionPropertyIssue(
          field: field,
          name: name,
          problem: NotionPropertyProblem.absent,
        );
        counted[issue] = (counted[issue] ?? 0) + 1;
      }
    }
  }
  final findings = [
    for (final entry in counted.entries)
      NotionMappingFinding(issue: entry.key, rows: entry.value),
  ]..sort(_compare);
  return List.unmodifiable(findings);
}

/// Adds two rolled-up sets, for a list that grew by another page.
///
/// The counts sum because the rows are new rows of the same table: after
/// twelve pages the reminder still says one line per column, and the number
/// next to it is the number of rows that were read.
List<NotionMappingFinding> mergeNotionMappingFindings(
  List<NotionMappingFinding> existing,
  List<NotionMappingFinding> incoming,
) {
  if (existing.isEmpty) return incoming;
  if (incoming.isEmpty) return existing;
  final rows = <NotionPropertyIssue, int>{
    for (final finding in existing) finding.issue: finding.rows,
  };
  for (final finding in incoming) {
    rows[finding.issue] = (rows[finding.issue] ?? 0) + finding.rows;
  }
  final merged = [
    for (final entry in rows.entries)
      NotionMappingFinding(issue: entry.key, rows: entry.value),
  ]..sort(_compare);
  return List.unmodifiable(merged);
}

int _compare(NotionMappingFinding a, NotionMappingFinding b) {
  final byField =
      notionPropertyFields.indexOf(a.field) -
      notionPropertyFields.indexOf(b.field);
  if (byField != 0) return byField;
  final byProblem = a.problem.index - b.problem.index;
  if (byProblem != 0) return byProblem;
  return a.name.compareTo(b.name);
}
