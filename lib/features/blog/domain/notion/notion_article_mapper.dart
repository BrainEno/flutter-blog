import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_block.dart';
import 'package:belog/features/blog/domain/notion/notion_block_markdown.dart';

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
}

/// A page that was read as an article.
class NotionMappedArticle {
  const NotionMappedArticle({
    required this.article,
    this.unmappedProperties = const [],
    this.slug,
  });

  /// The article the page became.
  final Blog article;

  /// The properties the map asked for and the page did not have.
  ///
  /// Named so the app can say so rather than leave the reader wondering why
  /// an article has no date. An empty list means every asked-for property
  /// was there.
  final List<String> unmappedProperties;

  /// The workspace's own slug, when it has one.
  ///
  /// For display and sharing only - never the identity. Null when the
  /// workspace has no such property, and never a slug made up from the
  /// title.
  final String? slug;
}

/// Turns a Notion page into an article.
///
/// The mapping is the honest part of a second source: a Notion page is not a
/// no-wave article, and the fields do not line up one for one. So:
///
/// * the title comes from the property Notion marks as the title;
/// * the date, the tags, the summary and the status come from the
///   properties the workspace was asked for by name, and stay empty when
///   those are not there - **nothing is borrowed from another field**;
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
    final title = _titleOf(page, unmapped);
    if (title == null || title.isEmpty) return null;

    final dateProperty = _propertyNamed(page, properties.date, unmapped);
    final tagsProperty = _propertyNamed(page, properties.tags, unmapped);
    final summaryProperty = _propertyNamed(page, properties.summary, unmapped);
    final statusProperty = _propertyNamed(page, properties.status, unmapped);
    final slugProperty = _propertyNamed(page, properties.slug, unmapped);
    final authorProperty = _propertyNamed(page, properties.author, unmapped);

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
      updatedAt: _dateOf(dateProperty) ?? _lastEditedOf(page),
      source: ContentSourceId.notion,
      isDraft: _isDraft(statusProperty),
    );
    return NotionMappedArticle(
      article: article,
      unmappedProperties: List.unmodifiable(unmapped),
      slug: _slugOf(slugProperty),
    );
  }

  /// The page's title.
  ///
  /// The configured name when the workspace has one, and the property
  /// Notion marks as the title otherwise. When a name was configured and the
  /// page does not have it, the name is reported as unmapped and the marked
  /// title is used - the reader gets a title, and the app says the name it
  /// was told to look for was not there.
  String? _titleOf(Map<String, dynamic> page, List<String> unmapped) {
    final pageProperties = page['properties'];
    if (pageProperties is! Map<String, dynamic>) return null;
    final configuredName = properties.title;
    if (configuredName != null && configuredName.isNotEmpty) {
      final configured = pageProperties[configuredName];
      if (configured is Map<String, dynamic>) {
        return _titleTextOf(configured);
      }
      // The workspace was told this column carries the title and does not
      // have it. The marked title is used instead, and the name that was not
      // found is reported - a reader who was told "the title is in X" and
      // sees something else deserves to know.
      unmapped.add(configuredName);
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

  /// The property called [name], or null when the page has no such one.
  ///
  /// A name the map asked for and the page does not have is recorded in
  /// [unmapped]: the field stays empty, and the app says why instead of
  /// borrowing another column's value.
  Map<String, dynamic>? _propertyNamed(
    Map<String, dynamic> page,
    String? name,
    List<String> unmapped,
  ) {
    if (name == null || name.isEmpty) return null;
    final pageProperties = page['properties'];
    if (pageProperties is! Map<String, dynamic>) return null;
    final value = pageProperties[name];
    if (value is! Map<String, dynamic>) {
      unmapped.add(name);
      return null;
    }
    return value;
  }

  /// The date a date property holds.
  DateTime? _dateOf(Map<String, dynamic>? property) {
    if (property == null) return null;
    final date = property['date'];
    if (date is! Map<String, dynamic>) return null;
    final start = date['start'];
    if (start is! String || start.isEmpty) return null;
    return DateTime.tryParse(start)?.toUtc();
  }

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
  String _summaryOf(Map<String, dynamic>? property) {
    if (property == null) return '';
    return notionRichTextToPlain(property['rich_text']).trim();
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
