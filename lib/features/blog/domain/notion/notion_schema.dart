import 'package:equatable/equatable.dart';

/// A Notion property type, as far as this app needs to tell one from another.
///
/// Notion's property list is longer than this; everything unrecognised becomes
/// [unsupported] and is preserved untouched on writes rather than rewritten.
enum NotionPropertyType {
  title('title'),
  richText('rich_text'),
  number('number'),
  select('select'),
  multiSelect('multi_select'),
  status('status'),
  date('date'),
  checkbox('checkbox'),
  url('url'),
  email('email'),
  phoneNumber('phone_number'),
  people('people'),
  files('files'),
  relation('relation'),
  formula('formula'),
  rollup('rollup'),
  createdTime('created_time'),
  createdBy('created_by'),
  lastEditedTime('last_edited_time'),
  lastEditedBy('last_edited_by'),
  uniqueId('unique_id'),
  verification('verification'),
  place('place'),
  button('button'),
  unsupported('unsupported');

  const NotionPropertyType(this.wireName);

  final String wireName;

  static NotionPropertyType parse(String? value) {
    for (final type in NotionPropertyType.values) {
      if (type.wireName == value) return type;
    }
    return NotionPropertyType.unsupported;
  }

  /// Whether an article field may be read from and written to a property of
  /// this type.
  ///
  /// This is exactly [isWritable] minus the types that only ever *hold* a file
  /// (a `files` property carries images, not the summary), so the two answers
  /// cannot drift: a property the settings screen offers as a mapping target is
  /// one the writer can fill, and the reverse. `number` and `date` are included
  /// because a word count or a publication date is a real article field; the
  /// mapper converts them and reports the conversion in [ContentLoss].
  bool get holdsText => isWritable && this != files;

  /// Whether this app can write a value back into the property. A formula, a
  /// rollup, a created-time or a button is computed by Notion: writing it would
  /// be rejected, so the mapping refuses instead of trying.
  bool get isWritable =>
      this == title ||
      this == richText ||
      this == select ||
      this == status ||
      this == multiSelect ||
      this == url ||
      this == email ||
      this == number ||
      this == date ||
      this == checkbox ||
      this == files;
}

/// One property of one data source.
class NotionProperty extends Equatable {
  const NotionProperty({
    required this.name,
    required this.id,
    required this.type,
    this.options = const [],
    this.readOnlyReason,
  });

  final String name;
  final String id;
  final NotionPropertyType type;

  /// The allowed option names for a select, status or multi-select property.
  final List<String> options;

  /// Why mapping this property to an article field would be a lie (a read-only
  /// type, or an unsupported one). Null when it can be mapped.
  final String? readOnlyReason;

  bool get isWritable => readOnlyReason == null && type.isWritable;

  @override
  List<Object?> get props => [name, id, type, options, readOnlyReason];
}

/// One data source's schema, read from `GET /v1/data_sources/{id}`.
///
/// Nothing about a particular database is assumed: the title property is
/// discovered (there is exactly one per data source, and its name is arbitrary
/// - "Name", "Title", "标题"), and every other article field is mapped by the
/// author in [NotionFieldMapping].
class NotionDatabaseSchema extends Equatable {
  const NotionDatabaseSchema({
    required this.dataSourceId,
    required this.title,
    required this.properties,
  });

  static const empty = NotionDatabaseSchema(
    dataSourceId: '',
    title: '',
    properties: [],
  );

  final String dataSourceId;

  /// The data source's display name, when the server sent one.
  final String title;

  /// Properties in the order Notion returned them.
  final List<NotionProperty> properties;

  NotionProperty? property(String? name) {
    if (name == null) return null;
    for (final property in properties) {
      if (property.name == name) return property;
    }
    return null;
  }

  /// The one property of type `title`, or null for a malformed schema.
  NotionProperty? get titleProperty {
    for (final property in properties) {
      if (property.type == NotionPropertyType.title) return property;
    }
    return null;
  }

  /// A stable signature of names and types. When it changes between two reads,
  /// the mapping the author chose may point at a property that no longer
  /// exists or changed type; [NotionFieldMapping.remap] resolves that.
  String get signature => [
    for (final property in properties)
      '${property.name}:${property.type.wireName}',
  ].join('|');

  factory NotionDatabaseSchema.fromJson(Map<String, Object?> json) {
    final raw = json['properties'];
    final properties = <NotionProperty>[];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final name = entry.key;
        final value = entry.value;
        if (name is! String || value is! Map) continue;
        final type = NotionPropertyType.parse(value['type'] as String?);
        final config = value[type.wireName];
        properties.add(
          NotionProperty(
            name: name,
            id: value['id'] is String ? value['id']! as String : '',
            type: type,
            options: _optionsOf(config),
            readOnlyReason: type.isWritable ? null : type.wireName,
          ),
        );
      }
    }
    final title = json['title'];
    return NotionDatabaseSchema(
      dataSourceId: (json['id'] as String?)?.replaceAll('-', '') ?? '',
      title: title is List
          ? _plainText(title)
          : (json['name'] as String? ?? ''),
      properties: properties,
    );
  }

  /// Select/status/multi-select option names, and nothing for other types.
  static List<String> _optionsOf(Object? config) {
    if (config is! Map) return const [];
    final options = config['options'];
    if (options is! List) return const [];
    return [
      for (final option in options)
        if (option is Map && option['name'] is String)
          option['name']! as String,
    ];
  }

  static String _plainText(List<Object?> richText) {
    final buffer = StringBuffer();
    for (final part in richText) {
      if (part is Map && part['plain_text'] is String) {
        buffer.write(part['plain_text']);
      }
    }
    return buffer.toString();
  }

  @override
  List<Object?> get props => [dataSourceId, title, properties];
}

/// Which article field each Notion property holds.
///
/// This is what makes the integration work on *any* database: the app never
/// guesses that the title is called "Name" or that tags live in a multi-select
/// called "Tags". A mapping is chosen once per data source (the settings screen
/// proposes one from types alone) and stored with the connection, so a
/// database whose fields are named in another language - or that has no tags
/// at all - works the same way.
class NotionFieldMapping extends Equatable {
  const NotionFieldMapping({
    required this.dataSourceId,
    required this.titleProperty,
    this.summaryProperty,
    this.tagsProperty,
    this.folderProperty,
    this.draftProperty,
  });

  static const none = NotionFieldMapping(dataSourceId: '', titleProperty: '');

  final String dataSourceId;

  /// The property that holds the article's title. Must be of type `title`.
  final String titleProperty;

  /// A `rich_text` property holding the summary, if the database has one.
  final String? summaryProperty;

  /// A `multi_select` (or `select`/`rich_text`) property holding the tags.
  final String? tagsProperty;

  /// A `select` property whose value becomes the article's folder, when the
  /// author wants the database's own grouping carried into the local store.
  final String? folderProperty;

  /// A `select`/`status`/`checkbox` property that marks a page as a draft.
  /// [draftValue] is the value that means "draft".
  final String? draftProperty;

  /// The option name (or `true` for a checkbox) that marks a page as a draft.
  static const defaultDraftValues = ['Draft', 'Drafting', '草稿', 'draft'];

  bool get isUsable => titleProperty.isNotEmpty;

  /// Proposes a mapping from types alone: the title comes from the one `title`
  /// property, and each optional field from the first property of a matching
  /// type whose name is a known spelling for it. Everything else is left for
  /// the author to choose - a guess that turns "Status" into "Tags" would be
  /// worse than no mapping at all.
  static NotionFieldMapping suggest(NotionDatabaseSchema schema) {
    String? firstWhere(NotionPropertyType type, List<String> names) {
      for (final property in schema.properties) {
        if (property.type != type) continue;
        for (final name in names) {
          if (property.name.toLowerCase() == name.toLowerCase()) {
            return property.name;
          }
        }
      }
      return null;
    }

    final title = schema.titleProperty?.name ?? '';
    return NotionFieldMapping(
      dataSourceId: schema.dataSourceId,
      titleProperty: title,
      summaryProperty:
          firstWhere(NotionPropertyType.richText, const [
            'Summary',
            'Excerpt',
            'Description',
            '摘要',
            '简介',
          ]) ??
          _firstRichTextNotNamed(schema, title),
      tagsProperty: firstWhere(NotionPropertyType.multiSelect, const [
        'Tags',
        'Tag',
        '标签',
        'Categories',
      ]),
      folderProperty:
          firstWhere(NotionPropertyType.select, const [
            'Folder',
            'Category',
            '分类',
            '文件夹',
          ]) ??
          (firstWhere(NotionPropertyType.status, const ['Status', '状态'])),
      draftProperty:
          firstWhere(NotionPropertyType.select, const ['Status', '状态']) ??
          firstWhere(NotionPropertyType.checkbox, const ['Draft', '草稿']),
    );
  }

  static String? _firstRichTextNotNamed(
    NotionDatabaseSchema schema,
    String excluded,
  ) {
    for (final property in schema.properties) {
      if (property.type == NotionPropertyType.richText &&
          property.name != excluded) {
        return property.name;
      }
    }
    return null;
  }

  /// Resolves this mapping against [schema], dropping any field whose property
  /// disappeared or changed to a type it cannot be read from.
  NotionFieldMapping remap(NotionDatabaseSchema schema) {
    String? keep(String? name, Set<NotionPropertyType> allowed) {
      final property = schema.property(name);
      if (property == null || !allowed.contains(property.type)) return null;
      return property.name;
    }

    final title = schema.property(titleProperty);
    return NotionFieldMapping(
      dataSourceId: schema.dataSourceId,
      titleProperty: title != null && title.type == NotionPropertyType.title
          ? title.name
          : (schema.titleProperty?.name ?? ''),
      summaryProperty: keep(summaryProperty, {NotionPropertyType.richText}),
      tagsProperty: keep(tagsProperty, {
        NotionPropertyType.multiSelect,
        NotionPropertyType.select,
        NotionPropertyType.richText,
      }),
      folderProperty: keep(folderProperty, {
        NotionPropertyType.select,
        NotionPropertyType.status,
      }),
      draftProperty: keep(draftProperty, {
        NotionPropertyType.select,
        NotionPropertyType.status,
        NotionPropertyType.checkbox,
      }),
    );
  }

  /// One line per field, for the settings summary and for a backup file.
  Map<String, String?> toJson() => {
    'title': titleProperty,
    'summary': summaryProperty,
    'tags': tagsProperty,
    'folder': folderProperty,
    'draft': draftProperty,
  };

  static NotionFieldMapping fromJson(
    String dataSourceId,
    Map<String, Object?> json,
  ) {
    String? read(String key) =>
        json[key] is String ? json[key]! as String : null;
    return NotionFieldMapping(
      dataSourceId: dataSourceId,
      titleProperty: read('title') ?? '',
      summaryProperty: read('summary'),
      tagsProperty: read('tags'),
      folderProperty: read('folder'),
      draftProperty: read('draft'),
    );
  }

  @override
  List<Object?> get props => [
    dataSourceId,
    titleProperty,
    summaryProperty,
    tagsProperty,
    folderProperty,
    draftProperty,
  ];
}
