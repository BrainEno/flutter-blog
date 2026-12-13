// The types a field can be read from live in `notion_article_mapper.dart`,
// which owns them: the mapping reads them while it maps, and this file reads
// them to answer the same question about a table's schema. Pointing that the
// other way round would make the two files one cycle.
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';

/// Checks a configured map against the columns a data source declares.
///
/// [columnTypes] is the table's own schema - column name to the type Notion
/// reports for it - and the answer lists, per configured name, whether the
/// column is **absent** or present with a **type this field cannot read**.
///
/// This is the question a settings screen can only ask after the reader has
/// typed, and the one a page mapping cannot ask at all: a query returns the
/// columns a *page* carries, and a page whose date column is empty looks
/// identical to a table that never had one. Answering it from the schema is
/// also the difference between "this article has no date" and "the column you
/// pointed at is a checkbox" - the first needs no action, the second needs a
/// different name, and only one of them is a bug in the configuration.
///
/// A field left unconfigured (`null` or blank) is skipped: the app is not
/// going to complain about a column it was never told to read.
List<NotionPropertyIssue> checkNotionPropertyMap({
  required Map<String, String> columnTypes,
  NotionPropertyMap map = const NotionPropertyMap(),
}) {
  // The names come from the map itself rather than from a list written out
  // again here: `NotionPropertyMap.nameFor` is the one answer to "which column
  // did this workspace pick for this slot", and a second copy of the seven
  // names is a second thing to forget when an eighth slot arrives.
  final issues = <NotionPropertyIssue>[];
  for (final field in notionPropertyFields) {
    final name = map.nameFor(field);
    if (name == null || name.isEmpty) continue;
    final type = columnTypes[name];
    if (type == null) {
      issues.add(
        NotionPropertyIssue(
          field: field,
          name: name,
          problem: NotionPropertyProblem.absent,
        ),
      );
      continue;
    }
    if (!notionPropertyTypesFor(field).contains(type)) {
      issues.add(
        NotionPropertyIssue(
          field: field,
          name: name,
          problem: NotionPropertyProblem.wrongType,
          foundType: type,
        ),
      );
    }
  }
  return issues;
}

/// Builds a [NotionPropertyMap] from stored column names.
///
/// A key that is absent leaves the field on its default, and a key whose value
/// is empty turns the field off - the same distinction [NotionSourceSettings]
/// stores, and the reason this is not a plain lookup.
NotionPropertyMap notionPropertyMapFromFields(Map<String, String> fields) {
  // null = the device never spoke about this field; '' = it spoke and turned it
  // off. Only the first one reaches the default.
  String? named(String field) =>
      fields.containsKey(field) ? fields[field]!.trim() : null;

  // The defaults have to be asked for by name: passing null to a nullable field
  // with a default does NOT use the default, it stores null. Reading the values
  // off one `const NotionPropertyMap()` keeps this function honest when a default
  // changes, which is the whole reason it is not spelled out again here.
  const defaults = NotionPropertyMap();
  return NotionPropertyMap(
    title: named('title') ?? defaults.title,
    slug: named('slug') ?? defaults.slug,
    date: named('date') ?? defaults.date,
    tags: named('tags') ?? defaults.tags,
    status: named('status') ?? defaults.status,
    summary: named('summary') ?? defaults.summary,
    author: named('author') ?? defaults.author,
  );
}

/// The stored form of [map], naming only what it points at.
///
/// Fields left on their default are not written: a stored map should say what
/// this workspace decided, not copy the defaults into every device's database,
/// and a future change to a default then still reaches a device that never
/// overrode it.
Map<String, String> notionPropertyMapToFields(NotionPropertyMap map) {
  const defaults = NotionPropertyMap();
  final stored = <String, String>{};

  void pick(String field, String? chosen, String? inherited) {
    if (chosen == null) return;
    if (chosen == inherited) return;
    stored[field] = chosen;
  }

  pick('title', map.title, defaults.title);
  pick('slug', map.slug, defaults.slug);
  pick('date', map.date, defaults.date);
  pick('tags', map.tags, defaults.tags);
  pick('status', map.status, defaults.status);
  pick('summary', map.summary, defaults.summary);
  pick('author', map.author, defaults.author);
  return stored;
}
