import 'package:belog/features/blog/domain/notion/notion_wire.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/notion/notion_blocks.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';

/// Maps a Notion page onto the canonical [Article], and an [ArticleDraft] back
/// onto Notion properties.
///
/// Everything database-specific lives in the [NotionFieldMapping] the author
/// chose; this class never assumes a property name or type beyond what the
/// mapping and the freshly read schema say. Two consequences worth stating:
///
/// * an unmapped property is **preserved**: its raw value is kept in
///   [Article.sourceMetadata] under `notion.property.<name>` and written back
///   untouched on an update the author did not touch it in;
/// * a mapped property whose value has a shape this app cannot represent (an
///   unknown status option, a person, a relation) is read as text where it can
///   be and otherwise left out with a note - never replaced with a guess.
class NotionArticleMapper {
  const NotionArticleMapper();

  /// Reads [page] as an [Article]. [body] is the Markdown converted from the
  /// page's blocks; [bodyLoss] is what that conversion dropped.
  Article toArticle({
    required NotionPage page,
    required NotionDatabaseSchema schema,
    required NotionFieldMapping mapping,
    required String body,
    ContentLoss bodyLoss = ContentLoss.none,
    String? databaseName,
  }) {
    final metadata = <String, Object?>{};
    for (final entry in page.properties.entries) {
      // The title property's name is per database; it is not stored raw.
      if (entry.key == mapping.titleProperty) continue;
      metadata['notion.property.${entry.key}'] = entry.value;
    }
    metadata['notion.dataSourceId'] = schema.dataSourceId;
    if (databaseName != null) metadata['notion.databaseName'] = databaseName;
    if (page.url != null) metadata['notion.url'] = page.url!;
    // Kept beside the link so a later read can tell an expired cover address
    // from a stable external one (Notion signs hosted files for ~1 hour).
    if (page.coverUrl != null) metadata['notion.coverUrl'] = page.coverUrl!;

    final title = _title(page, mapping);
    final summary = _summary(page, schema, mapping, metadata);
    final tags = _tags(page, schema, mapping, metadata);
    final folder = _folder(page, schema, mapping);
    final isDraft = _isDraft(page, schema, mapping);
    final extraLoss = _unrepresentable(page, schema, mapping, metadata);
    return Article(
      ref: page.ref,
      title: title,
      body: body,
      summary: summary,
      tags: tags,
      folder: folder,
      isDraft: isDraft,
      updatedAt: page.lastEditedTime ?? DateTime.now().toUtc(),
      coverUrl: page.coverUrl,
      contentFormat: ArticleContentFormat.markdown,
      contentLoss: bodyLoss.merge(extraLoss),
      remote: ArticleRemoteLink(
        source: ArticleSourceId.notion,
        id: page.ref.id,
        url: page.url,
        revision: page.revision,
        expiresAt: _coverExpiry(page),
      ),
      sync: ArticleSyncState.synced,
      sourceMetadata: metadata,
    );
  }

  String _title(NotionPage page, NotionFieldMapping mapping) {
    final value = page.properties[mapping.titleProperty];
    final text = notionRichTextPlain(value);
    return text.trim().isEmpty ? 'Untitled' : text.trim();
  }

  String _summary(
    NotionPage page,
    NotionDatabaseSchema schema,
    NotionFieldMapping mapping,
    Map<String, Object?> metadata,
  ) {
    final name = mapping.summaryProperty;
    if (name == null) return '';
    final property = schema.property(name);
    if (property == null) return '';
    final value = page.properties[name];
    if (property.type == NotionPropertyType.richText) {
      return notionRichTextPlain(value).trim();
    }
    // A select or status used as the summary is read as its option name: it is
    // what the author sees, and inventing prose from it would be worse.
    final plain = _optionName(value);
    if (plain == null) metadata['notion.ignored.$name'] = 'type';
    return plain ?? '';
  }

  List<String> _tags(
    NotionPage page,
    NotionDatabaseSchema schema,
    NotionFieldMapping mapping,
    Map<String, Object?> metadata,
  ) {
    final name = mapping.tagsProperty;
    if (name == null) return const [];
    final property = schema.property(name);
    if (property == null) return const [];
    final value = page.properties[name];
    switch (property.type) {
      case NotionPropertyType.multiSelect:
        if (value is! List) return const [];
        return [
          for (final option in value)
            if (option is Map && option['name'] is String)
              (option['name']! as String).trim(),
        ];
      case NotionPropertyType.select:
      case NotionPropertyType.status:
        final option = _optionName(value);
        return option == null ? const [] : [option];
      case NotionPropertyType.richText:
        final text = notionRichTextPlain(value);
        return [
          for (final tag in text.split(','))
            if (tag.trim().isNotEmpty) tag.trim(),
        ];
      default:
        metadata['notion.ignored.$name'] = 'type';
        return const [];
    }
  }

  String _folder(
    NotionPage page,
    NotionDatabaseSchema schema,
    NotionFieldMapping mapping,
  ) {
    final name = mapping.folderProperty;
    if (name == null || schema.property(name) == null) return '';
    return _optionName(page.properties[name]) ?? '';
  }

  /// Whether the page is a draft.
  ///
  /// A database that has no draft property has no drafts: every page is
  /// published. That is not a guess - it is the only reading that does not
  /// hide rows the author can see in Notion.
  bool _isDraft(
    NotionPage page,
    NotionDatabaseSchema schema,
    NotionFieldMapping mapping,
  ) {
    final name = mapping.draftProperty;
    if (name == null) return false;
    final property = schema.property(name);
    if (property == null) return false;
    final value = page.properties[name];
    if (property.type == NotionPropertyType.checkbox) {
      return value == true;
    }
    final option = _optionName(value);
    if (option == null) return false;
    final lower = option.toLowerCase();
    return NotionFieldMapping.defaultDraftValues.any(
      (candidate) => candidate.toLowerCase() == lower,
    );
  }

  /// Notes for mapped values the model cannot carry, so the UI can say so.
  ContentLoss _unrepresentable(
    NotionPage page,
    NotionDatabaseSchema schema,
    NotionFieldMapping mapping,
    Map<String, Object?> metadata,
  ) {
    final notes = <String>[];
    for (final name in [
      mapping.summaryProperty,
      mapping.tagsProperty,
      mapping.folderProperty,
    ]) {
      if (name == null) continue;
      final property = schema.property(name);
      if (property == null) {
        notes.add('notion.mapped_property_missing:$name');
      } else if (!property.type.holdsText) {
        notes.add('notion.mapped_property_unreadable:$name');
        metadata['notion.ignored.$name'] = property.type.wireName;
      }
    }
    if (page.inTrash) notes.add('notion.page_in_trash');
    return ContentLoss(notes: notes.isEmpty ? const [] : notes);
  }

  /// Writes [draft] into Notion property JSON, touching only mapped fields.
  ///
  /// Unmapped properties are simply absent from [properties], and a Notion
  /// `PATCH /v1/pages` only changes the properties it is given - so a property
  /// the author set in Notion and this app never reads is kept by the server,
  /// not cleared. This is why [Article.sourceMetadata] keeping the raw values
  /// matters even though they are never written back: it is what lets the app
  /// show them.
  NotionPropertyWrite toProperties({
    required ArticleDraft draft,
    required NotionDatabaseSchema schema,
    required NotionFieldMapping mapping,
  }) {
    final properties = <String, Object?>{};
    final unsupported = <String>[];
    final title = schema.property(mapping.titleProperty);
    if (title == null || title.type != NotionPropertyType.title) {
      return const NotionPropertyWrite(
        properties: {},
        unsupported: ['notion.title_property_missing'],
      );
    }
    properties[title.name] = {'title': notionRichTextValue(draft.title)};

    void writeText(String? name, String value) {
      if (name == null) return;
      final property = schema.property(name);
      if (property == null) return;
      switch (property.type) {
        case NotionPropertyType.richText:
          properties[name] = {'rich_text': notionRichTextValue(value)};
        case NotionPropertyType.url:
          properties[name] = {'url': value.isEmpty ? null : value};
        default:
          unsupported.add('notion.property_not_writable:$name');
      }
    }

    writeText(mapping.summaryProperty, draft.summary);

    final tagsName = mapping.tagsProperty;
    if (tagsName != null && schema.property(tagsName) != null) {
      final property = schema.property(tagsName)!;
      switch (property.type) {
        case NotionPropertyType.multiSelect:
          properties[tagsName] = {
            'multi_select': [
              for (final tag in draft.tags)
                if (tag.trim().isNotEmpty) {'name': tag.trim()},
            ],
          };
        case NotionPropertyType.select:
          properties[tagsName] = {
            'select': draft.tags.isEmpty
                ? null
                : {'name': draft.tags.first.trim()},
          };
        case NotionPropertyType.richText:
          properties[tagsName] = {
            'rich_text': notionRichTextValue(draft.tags.join(', ')),
          };
        default:
          unsupported.add('notion.property_not_writable:$tagsName');
      }
    }

    final draftName = mapping.draftProperty;
    if (draftName != null && schema.property(draftName) != null) {
      final property = schema.property(draftName)!;
      switch (property.type) {
        case NotionPropertyType.checkbox:
          properties[draftName] = {'checkbox': draft.isDraft};
        case NotionPropertyType.select:
        case NotionPropertyType.status:
          final pool = property.options.isEmpty
              ? NotionFieldMapping.defaultDraftValues
              : property.options;
          // Never invent a status option: Notion rejects an unknown one, and a
          // create-then-fail loop is worse than leaving the property alone.
          final target = draft.isDraft
              ? pool.firstWhere(
                  (option) => NotionFieldMapping.defaultDraftValues.any(
                    (draftValue) =>
                        draftValue.toLowerCase() == option.toLowerCase(),
                  ),
                  orElse: () => '',
                )
              : _firstPublishedOption(pool);
          if (target.isEmpty) {
            unsupported.add('notion.draft_option_unknown:$draftName');
          } else {
            properties[draftName] = {
              property.type == NotionPropertyType.status ? 'status' : 'select':
                  {'name': target},
            };
          }
        default:
          unsupported.add('notion.property_not_writable:$draftName');
      }
    }

    return NotionPropertyWrite(
      properties: properties,
      unsupported: unsupported,
    );
  }

  static String _firstPublishedOption(List<String> pool) {
    for (final candidate in const [
      'Published',
      'Live',
      'Done',
      'Public',
      '已发布',
      '完成',
    ]) {
      for (final option in pool) {
        if (option.toLowerCase() == candidate.toLowerCase()) return option;
      }
    }
    // A pool of only draft-like options cannot express "published"; the caller
    // must tell the author rather than flip a random one.
    return '';
  }

  static String? _optionName(Object? value) {
    if (value is Map) {
      final option = value['name'];
      if (option is String) return option;
      final select = value['select'];
      if (select is Map && select['name'] is String)
        return select['name']! as String;
    }
    if (value is String) return value;
    return null;
  }

  /// A cover served from Notion's file store is signed; the address must be
  /// treated as short-lived. An external cover URL is stable, so it is not
  /// given an expiry.
  static DateTime? _coverExpiry(NotionPage page) {
    if (page.coverUrl == null) return null;
    final expiry = page.coverExpiresAt;
    return expiry;
  }
}

class NotionPropertyWrite {
  const NotionPropertyWrite({
    required this.properties,
    required this.unsupported,
  });

  final Map<String, Object?> properties;

  /// Notes for mapped fields Notion refuses to have written by this app.
  final List<String> unsupported;
}
