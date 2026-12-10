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
}
