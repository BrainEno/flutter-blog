import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';

/// The Notion source's configuration on this device.
///
/// Two facts, and they are kept apart on purpose:
///
/// * the **data source id** - which table of which workspace the app reads.
///   It is not a secret: it appears in the workspace's own URLs, and it is
///   the thing the reader named when they pointed the app here. So it lives
///   in the app's own metadata table, where a backup carries it and no
///   credential goes with it.
/// * the **integration token** - which is a credential, and lives in the
///   platform's secure storage instead ([NotionCredentialStore]). It is
///   never written here, never logged and never put in a bundle.
///
/// The split is the point: a reader who copies this app's database off the
/// device gets a table id and no key.
class NotionSourceSettings {
  const NotionSourceSettings(this.database);

  /// The metadata key the data source id is filed under.
  static const String dataSourceIdKey = 'notion_data_source_id';

  final AppDatabase database;

  /// The configured data source id, or null when none is configured.
  ///
  /// A blank string counts as none: it is what a half-typed paste leaves
  /// behind, and a target built from it would name nothing.
  Future<String?> readDataSourceId() async {
    final raw = await database.readMetadata(dataSourceIdKey);
    final id = raw?.trim();
    if (id == null || id.isEmpty) return null;
    return id;
  }

  /// Files [dataSourceId] as the configured one.
  Future<void> writeDataSourceId(String dataSourceId) =>
      database.writeMetadata(dataSourceIdKey, dataSourceId.trim());

  /// Forgets the configured data source id.
  Future<void> clearDataSourceId() => database.deleteMetadata(dataSourceIdKey);

  /// The metadata key the column map is filed under.
  static const String propertyMapKey = 'notion_property_map';

  /// Which Notion column carries which article field, as the reader named them.
  ///
  /// A Notion database is a table somebody built for themselves, so its column
  /// names are not knowable in advance: one workspace calls its title column
  /// `Page` and its date `Date`, and calls `Published` a checkbox rather than a
  /// date. The app has to be told, and the answer belongs on the device - it is
  /// a fact about a table, not a credential, which is why it sits in the same
  /// metadata table as the data source id and travels with a backup.
  ///
  /// Stored as JSON with the app's own field names as keys, and read back
  /// **leniently by design**: this value survives a database restore, and a
  /// truncated or hand-edited one must fall back to the defaults rather than
  /// take the whole source page down with it.  Two states are kept apart,
  /// because they are two different decisions:  * a key that is **absent** was
  /// never configured, and the field keeps its default column name; * a key
  /// whose value is **empty** was turned off on purpose - the workspace has no
  /// such column, and the reader said so - and the field stays empty.
  /// Collapsing the two would put a field back on its default the moment
  /// somebody cleared it, which is the one configuration change that silently
  /// un-does itself. Non-string entries are skipped: they are what a hand-edit
  /// leaves behind, and guessing a column name from `42` is worse than ignoring
  /// it.
  Future<Map<String, String>> readPropertyMap() async {
    final raw = await database.readMetadata(propertyMapKey);
    if (raw == null || raw.trim().isEmpty) return const {};
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const {};
    }
    if (decoded is! Map) return const {};
    final map = <String, String>{};
    for (final entry in decoded.entries) {
      if (entry.key is! String || entry.value is! String) continue;
      final field = (entry.key as String).trim();
      // A key has to name a field; a blank one addresses nothing, and keeping
      // it would smuggle a no-op entry past the "absent means default" rule.
      if (field.isEmpty) continue;
      // The value is kept even when it is empty: that is a turned-off field.
      map[field] = (entry.value as String).trim();
    }
    return map;
  }

  /// Files [propertyMap] as the configured one.
  ///
  /// The keys are written in sorted order so the stored text for one
  /// configuration is one string: a settings screen that saves twice in a row
  /// then leaves the metadata row byte-identical instead of churning it.
  /// Blank names are kept - see [readPropertyMap] for what an empty value
  /// means. The keys are written in sorted order so that one configuration is
  /// one string: saving the same map twice leaves the metadata row byte-
  /// identical instead of churning it, which is what makes "did my save land?"
  /// answerable from the row.
  Future<void> writePropertyMap(Map<String, String> propertyMap) {
    // Trimming on the way in is what keeps a half-typed paste from becoming a
    // column that does not exist.
    final clean = {
      for (final entry in propertyMap.entries) entry.key: entry.value.trim(),
    };
    final keys = clean.keys.toList()..sort();
    final encoded = <String, String>{for (final key in keys) key: clean[key]!};
    return database.writeMetadata(propertyMapKey, jsonEncode(encoded));
  }

  /// Forgets the configured column names, which puts every field back on its
  /// default.
  Future<void> clearPropertyMap() => database.deleteMetadata(propertyMapKey);
}
