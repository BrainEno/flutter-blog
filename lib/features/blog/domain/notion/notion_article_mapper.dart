import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_block.dart';
import 'package:belog/features/blog/domain/notion/notion_block_markdown.dart';

/// The Notion property types this app can read for one article field.
///
/// One table for two questions - "can this page's column be read as this
/// field?" while mapping a page, and "does this table even have such a
/// column?" before reading anything - so the answer cannot drift between
/// them. A field missing from the map accepts nothing, which is how a typo in
/// the caller's field name becomes a reported problem rather than a silent
/// pass.
///
/// The sets hold exactly what the readers in [NotionArticleMapper] already
/// understand. `status` deliberately lacks `checkbox`: a boolean needs a
/// polarity, and the only evidence for it is the column's name.
Set<String> notionPropertyTypesFor(String field) {
  return switch (field) {
    'title' => const <String>{'title'},
    'date' => const <String>{'date'},
    'tags' => const <String>{'multi_select', 'select', 'rich_text'},
    'summary' => const <String>{'rich_text', 'title'},
    'status' => const <String>{'select', 'status'},
    'slug' => const <String>{'rich_text', 'select', 'formula'},
    'author' => const <String>{'rich_text', 'people'},
    _ => const <String>{},
  };
}

/// The fields a [NotionPropertyMap] can name, in the order they are asked for.
///
/// The name is the app's own (`date`, `tags`, …) and never a translated label:
/// a caller that shows these to a reader looks up its own wording, so the
/// order here is what a settings screen lists and what a report reads.
List<String> get notionPropertyFields => const <String>[
  'title',
  'slug',
  'date',
  'tags',
  'status',
  'summary',
  'author',
];

/// Which Notion property carries which part of an article.
///
/// A Notion database is a table a workspace builds for itself, so the
/// columns are named by whoever made it. The app has to be told which
/// column is which - and every name here can be changed, because the
/// workspace this app reads is not known in advance.
///
/// The defaults are Notion's own convention for a new database, so a
/// workspace that used the template works without any configuration at all.
/// They are a starting point, not a promise: a workspace that calls its
/// date column "发布日期" needs to be told so.
///
/// **The title is the exception.** Notion marks one property per database as
/// the title, and it is marked by *type*, not by name - so the app can find
/// it without knowing what it is called. A configured title name still wins
/// when it exists; when it does not, the app says the name was not found
/// and falls back to the marked one, rather than silently reading a
/// different column as the title.
class NotionPropertyMap {
  const NotionPropertyMap({
    this.title,
    this.slug,
    this.date = 'Published',
    this.tags = 'Tags',
    this.status = 'Status',
    this.summary = 'Summary',
    this.author,
  });

  /// The name of the property holding the title. Null means "the property
  /// Notion marks as the title".
  final String? title;

  /// The name of the property holding a slug, if the workspace has one.
  ///
  /// It is read for *display and sharing only*. It is never the article's
  /// identity and never the title with the spaces replaced: a slug that was
  /// made up from the title is a slug that was never checked against
  /// anything, and it would be wrong the moment two articles share a name.
  final String? slug;

  /// The name of the property holding the publication date.
  final String? date;

  /// The name of the property holding the tags.
  final String? tags;

  /// The name of the property holding the status.
  final String? status;

  /// The name of the property holding the summary.
  final String? summary;

  /// The name of the property holding the author's name.
  final String? author;

  /// The column this map reads [field] from, or null when it reads nothing.
  ///
  /// The one place that answers "which name did the workspace pick for this
  /// slot", added because a page-level report knows only the **name** it
  /// failed on (`unmappedProperties` is a list of names) and a reader needs
  /// the slot back to do anything about it. Every field in
  /// [notionPropertyFields] has a case here, and an unknown field answers
  /// null rather than guessing: a name attributed to a field that was never
  /// configured would report a problem the reader cannot fix.
  String? nameFor(String field) => switch (field) {
    'title' => title,
    'slug' => slug,
    'date' => date,
    'tags' => tags,
    'status' => status,
    'summary' => summary,
    'author' => author,
    _ => null,
  };
}

/// Why a configured column name did not become the field it was named for.
enum NotionPropertyProblem {
  /// The page has no property of that name at all.
  absent,

  /// The page has a property of that name, and it is not a type this field
  /// can read out of.
  wrongType,
}

/// One configured column that could not be read as the field it was named for.
///
/// This exists because the two problems are not the same diagnosis, and the
/// real workspace proved it: a blog database whose publish flag is a checkbox
/// called `Published` has a column *named* `Published` while wanting to be the
/// app's *date* field. Saying "this table has no such column" there would be a
/// lie - the column is there - and saying nothing at all is worse: the article
/// quietly shows its last-edited time as its date, and nobody can find out why.
///
/// [field] is the app's own name for the slot (`date`, `tags`, `summary`,
/// `status`, `slug`, `author`, `title`), not a translated label, so the
/// presentation layer decides what to call it in the reader's language.
final class NotionPropertyIssue {
  const NotionPropertyIssue({
    required this.field,
    required this.name,
    required this.problem,
    this.foundType,
  });

  /// Which article field was being filled.
  final String field;

  /// The column name the map was told to read.
  final String name;

  /// Whether the column was missing, or present with an unreadable type.
  final NotionPropertyProblem problem;

  /// The type Notion reported, when the column exists. Null when it does not.
  final String? foundType;

  @override
  String toString() => '$field/$name:${problem.name}(${foundType ?? '-'})';

  @override
  bool operator ==(Object other) =>
      other is NotionPropertyIssue &&
      other.field == field &&
      other.name == name &&
      other.problem == problem &&
      other.foundType == foundType;

  @override
  int get hashCode => Object.hash(field, name, problem, foundType);
}

/// A page that was read as an article.
class NotionMappedArticle {
  const NotionMappedArticle({
    required this.article,
    this.unmappedProperties = const [],
    this.propertyIssues = const [],
    this.slug,
    this.authoredAt,
  });

  /// The article the page became.
  final Blog article;

  /// The properties the map asked for and the page did not have.
  ///
  /// Named so the app can say so rather than leave the reader wondering why
  /// an article has no date. An empty list means every asked-for property
  /// was there.
  final List<String> unmappedProperties;

  /// The columns that were found by name but not read, by type.
  ///
  /// Kept apart from [unmappedProperties] rather than merged into it: a
  /// rename fixes an absent column, and only a type check tells the author
  /// the column they pointed at holds something else.
  final List<NotionPropertyIssue> propertyIssues;

  /// The workspace's own slug, when it has one.
  ///
  /// For display and sharing only - never the identity. Null when the
  /// workspace has no such property, and never a slug made up from the
  /// title.
  final String? slug;

  /// The value of the workspace's own date column, when that column existed
  /// and held a parseable date.
  ///
  /// Null when the column was absent, wrong-typed, or empty - never filled
  /// from `last_edited_time`, so a copy into the local library can carry a
  /// real authoring date without laundering an edit timestamp.
  final DateTime? authoredAt;
}

/// Turns a Notion page into an article.
///
/// The mapping is the honest part of a second source: a Notion page is not a
/// no-wave article, and the fields do not line up one for one. So:
///
/// * the title comes from the property Notion marks as the title;
/// * the date, the tags, the summary and the status come from the
///   properties the workspace was asked for by name, and stay empty when
///   those are not there, or when what is there is not readable as that
///   field - **nothing is borrowed from another field**;
/// * both ways of coming up empty are reported: [unmappedProperties] for a
///   name the page does not have, [propertyIssues] for a name it has with an
///   unreadable type. A configured name that hits the wrong column is the
///   commoner of the two mistakes, and the quieter one;
/// * a page with no title is not an article at all, and is not mapped into
///   one with an empty title - a row with no name is a row the reader cannot
///   read;
/// * the cover is **not** used. Notion hands out a signed URL that expires
///   after about an hour, and a cover that breaks an hour later is worse than
///   no cover;
/// * the body's blocks become Markdown through [notionBlocksToMarkdown].
class NotionArticleMapper {
  const NotionArticleMapper({this.properties = const NotionPropertyMap()});

  /// Which properties carry what.
  final NotionPropertyMap properties;

  /// Maps a page and its blocks, or answers null when the page is not an
  /// article.
  NotionMappedArticle? map({
    required Map<String, dynamic> page,
    List<NotionBlock> blocks = const [],
  }) {
    final id = page['id'];
    if (id is! String || id.trim().isEmpty) return null;

    final unmapped = <String>[];
    final issues = <NotionPropertyIssue>[];
    final title = _titleOf(page, unmapped, issues);
    if (title == null || title.isEmpty) return null;

    final dateProperty = _propertyNamed(
      page,
      properties.date,
      field: 'date',
      accepts: notionPropertyTypesFor('date'),
      unmapped: unmapped,
      issues: issues,
    );
    final tagsProperty = _propertyNamed(
      page,
      properties.tags,
      field: 'tags',
      accepts: notionPropertyTypesFor('tags'),
      unmapped: unmapped,
      issues: issues,
    );
    final summaryProperty = _propertyNamed(
      page,
      properties.summary,
      field: 'summary',
      accepts: notionPropertyTypesFor('summary'),
      unmapped: unmapped,
      issues: issues,
    );
    final statusProperty = _propertyNamed(
      page,
      properties.status,
      field: 'status',
      accepts: notionPropertyTypesFor('status'),
      unmapped: unmapped,
      issues: issues,
    );
    final slugProperty = _propertyNamed(
      page,
      properties.slug,
      field: 'slug',
      accepts: notionPropertyTypesFor('slug'),
      unmapped: unmapped,
      issues: issues,
    );
    final authorProperty = _propertyNamed(
      page,
      properties.author,
      field: 'author',
      accepts: notionPropertyTypesFor('author'),
      unmapped: unmapped,
      issues: issues,
    );

    final authoredDate = _dateOf(dateProperty);
    final article = Blog(
      id: id.trim(),
      title: title,
      content: notionBlocksToMarkdown(blocks),
      summary: _summaryOf(summaryProperty),
      posterId: _authorIdOf(page),
      posterName: _authorNameOf(authorProperty),
      // Notion's own file links are signed and expire; a cover that breaks
      // an hour later is worse than no cover.
      imageUrl: '',
      tags: _tagsOf(tagsProperty),
      updatedAt: authoredDate ?? _lastEditedOf(page),
      authoredAt: authoredDate,
      source: ContentSourceId.notion,
      isDraft: _isDraft(statusProperty),
    );
    return NotionMappedArticle(
      article: article,
      unmappedProperties: List.unmodifiable(unmapped),
      propertyIssues: List.unmodifiable(issues),
      slug: _slugOf(slugProperty),
      authoredAt: authoredDate,
    );
  }

  /// The page's title.
  ///
  /// The configured name when the workspace has one, and the property
  /// Notion marks as the title otherwise. When a name was configured and the
  /// page does not have it, the name is reported as unmapped and the marked
  /// title is used - the reader gets a title, and the app says the name it
  /// was told to look for was not there.
  String? _titleOf(
    Map<String, dynamic> page,
    List<String> unmapped,
    List<NotionPropertyIssue> issues,
  ) {
    final pageProperties = page['properties'];
    if (pageProperties is! Map<String, dynamic>) return null;
    final configuredName = properties.title;
    if (configuredName != null && configuredName.isNotEmpty) {
      final configured = pageProperties[configuredName];
      if (configured is Map<String, dynamic>) {
        if (configured['type'] is String && configured['type'] != 'title') {
          // The workspace was told this column is the title and it is
          // something else - a rich_text column, say. Reading its text
          // anyway would put a summary in the title slot; the marked title
          // is used instead and the mismatch is reported. The name is not
          // also reported as absent: the column is there, which is the whole
          // content of the complaint.
          issues.add(
            NotionPropertyIssue(
              field: 'title',
              name: configuredName,
              problem: NotionPropertyProblem.wrongType,
              foundType: configured['type'] as String,
            ),
          );
        } else {
          return _titleTextOf(configured);
        }
      } else {
        // The workspace was told this column carries the title and does not
        // have it. The marked title is used instead, and the name that was not
        // found is reported - a reader who was told "the title is in X" and
        // sees something else deserves to know.
        unmapped.add(configuredName);
      }
    }
    final marked = _markedTitle(pageProperties);
    return marked == null ? null : _titleTextOf(marked);
  }

  /// The property Notion marks as the title, if the page has one.
  Map<String, dynamic>? _markedTitle(Map<String, dynamic> properties) {
    for (final value in properties.values) {
      if (value is! Map<String, dynamic>) continue;
      if (value['type'] != 'title') continue;
      return value;
    }
    return null;
  }

  /// The text of a title property.
  String _titleTextOf(Map<String, dynamic> property) {
    final title = property['title'];
    if (title is! List) return '';
    return notionRichTextToPlain(title).trim();
  }

  /// The property called [name], when it is a type this field can read.
  ///
  /// Two different answers come out of one lookup, and they have to stay
  /// separate: a name the page does not have goes into [unmapped] (a rename
  /// fixes that), and a name the page has with an unreadable type goes into
  /// [issues] as [NotionPropertyProblem.wrongType] (only pointing at a
  /// different column fixes that). Both leave the field empty rather than
  /// reaching into the property for a key that is not there - which is what
  /// the readers below already do, so no value is ever invented.
  ///
  /// A property whose payload names no type at all is passed through
  /// unread: the readers key off their own field (`property['date']`), so an
  /// untyped payload is still read the same way it was before this check
  /// existed, and the absence of a `type` key is Notion's oddity rather than
  /// the author's misconfiguration. Reporting it would blame the wrong party.
  Map<String, dynamic>? _propertyNamed(
    Map<String, dynamic> page,
    String? name, {
    required String field,
    required Set<String> accepts,
    required List<String> unmapped,
    required List<NotionPropertyIssue> issues,
  }) {
    if (name == null || name.isEmpty) return null;
    final pageProperties = page['properties'];
    if (pageProperties is! Map<String, dynamic>) return null;
    final value = pageProperties[name];
    if (value is! Map<String, dynamic>) {
      unmapped.add(name);
      return null;
    }
    final type = value['type'];
    if (type is String && !accepts.contains(type)) {
      issues.add(
        NotionPropertyIssue(
          field: field,
          name: name,
          problem: NotionPropertyProblem.wrongType,
          foundType: type,
        ),
      );
      return null;
    }
    return value;
  }

  /// The accepted types come from `notionPropertyTypesFor`, which the
  /// schema check reads too: the page mapping and the settings check cannot end
  /// up disagreeing about what a field can be read from.

  /// The date a date property holds.
  ///
  /// Notion sends a date-only cell as `YYYY-MM-DD` with no time zone. In Dart
  /// `DateTime.tryParse('2026-05-04')` constructs a *local* midnight, so
  /// calling `.toUtc()` on a UTC+8 device shifts it to the previous UTC day
  /// (`2026-05-03T16:00:00Z`). Anchor date-only values at UTC midnight so the
  /// calendar day survives round-trips across every time zone.
  DateTime? _dateOf(Map<String, dynamic>? property) {
    if (property == null) return null;
    final date = property['date'];
    if (date is! Map<String, dynamic>) return null;
    final start = date['start'];
    if (start is! String) return null;
    final trimmed = start.trim();
    if (trimmed.isEmpty) return null;
    if (_dateOnlyPattern.hasMatch(trimmed)) {
      return DateTime.tryParse('${trimmed}T00:00:00Z');
    }
    return DateTime.tryParse(trimmed)?.toUtc();
  }

  static final RegExp _dateOnlyPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// The tags a tag property holds.
  ///
  /// A multi-select property names its options, a select property holds one,
  /// and a text property holds a list the workspace wrote by hand - comma
  /// separated, which is how a workspace writes a list into a text field.
  List<String> _tagsOf(Map<String, dynamic>? property) {
    if (property == null) return const [];
    final multi = property['multi_select'];
    if (multi is List) {
      return [
        for (final option in multi)
          if (option is Map<String, dynamic> && option['name'] is String)
            (option['name'] as String).trim(),
      ].where((tag) => tag.isNotEmpty).toList();
    }
    final select = property['select'];
    if (select is Map<String, dynamic>) {
      final name = select['name'];
      if (name is String && name.trim().isNotEmpty) return [name.trim()];
      return const [];
    }
    final text = notionRichTextToPlain(property['rich_text']).trim();
    if (text.isEmpty) return const [];
    return [
      for (final tag in text.split(','))
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
  }

  /// The summary a summary property holds.
  ///
  /// A text column is the obvious place for one, and a title column is a place
  /// a real reader was found using it: a short workspace that writes nothing
  /// but a headline has the summary already, and pointing the field at the
  /// title is how it says so. The two arrays are the same shape.
  String _summaryOf(Map<String, dynamic>? property) {
    if (property == null) return '';
    final text = notionRichTextToPlain(property['rich_text']).trim();
    if (text.isNotEmpty) return text;
    return notionRichTextToPlain(property['title']).trim();
  }

  /// The slug a slug property holds.
  ///
  /// Never made up from the title: a slug nobody wrote down is a slug that
  /// was never checked.
  String? _slugOf(Map<String, dynamic>? property) {
    if (property == null) return null;
    final rich = notionRichTextToPlain(property['rich_text']).trim();
    if (rich.isNotEmpty) return rich;
    final select = property['select'];
    if (select is Map<String, dynamic>) {
      final name = select['name'];
      if (name is String && name.trim().isNotEmpty) return name.trim();
    }
    final formula = property['formula'];
    if (formula is Map<String, dynamic>) {
      final value = formula['string'];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  /// Whether the page is a draft.
  ///
  /// The status property is a select, and `draft` means the same thing here
  /// that it means in the no-wave backend: the page is not published, so it
  /// does not belong in a public list.
  ///
  /// A `checkbox` is deliberately not read, even though a real workspace was
  /// found using one (`Published`, checked = live). A boolean needs a
  /// polarity, and the only evidence for it is the column's name: guess from
  /// `Published` and the app is right until somebody names the same column
  /// `Draft`, at which point every unpublished page appears in public. That
  /// is an exposure, not a cosmetic error, so the checkbox is reported as a
  /// type mismatch and the author is left to use a select/status column.
  bool _isDraft(Map<String, dynamic>? property) {
    if (property == null) return false;
    final select = property['select'];
    if (select is! Map<String, dynamic>) return false;
    final name = select['name'];
    if (name is! String) return false;
    return name.trim().toLowerCase() == 'draft';
  }

  /// Who wrote the page.
  ///
  /// Notion names the editor of a page by an id and gives no name for it, so
  /// the id is what the article carries - and a page with no editor at all
  /// gets the source's own name rather than an empty one.
  String _authorIdOf(Map<String, dynamic> page) {
    final created = page['created_by'];
    if (created is Map<String, dynamic>) {
      final id = created['id'];
      if (id is String && id.trim().isNotEmpty) return id.trim();
    }
    return ContentSourceId.notion.wireName;
  }

  /// The author's display name, when the workspace has a property for it.
  String? _authorNameOf(Map<String, dynamic>? property) {
    if (property == null) return null;
    final rich = notionRichTextToPlain(property['rich_text']).trim();
    if (rich.isNotEmpty) return rich;
    final people = property['people'];
    if (people is List) {
      for (final person in people) {
        if (person is! Map<String, dynamic>) continue;
        final name = person['name'];
        if (name is String && name.trim().isNotEmpty) return name.trim();
      }
    }
    return null;
  }

  /// When the page was last edited, when the workspace has no date property.
  DateTime _lastEditedOf(Map<String, dynamic> page) {
    final edited = page['last_edited_time'];
    if (edited is String) {
      final parsed = DateTime.tryParse(edited);
      if (parsed != null) return parsed.toUtc();
    }
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
}
