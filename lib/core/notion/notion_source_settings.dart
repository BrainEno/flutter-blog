import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/utils/app_logger.dart';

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

  /// A row this app created in Notion that the device has **not** yet managed to record
  /// as the origin of a local article.
  ///
  /// Why a queue rather than nothing: the create and its provenance row are two writes in
  /// two stores, and Notion has no transaction with SQLite. If the row is created and the
  /// record fails - a locked database, a disk that is full, a process killed between the
  /// two - the app has made a row it will never find again, and the next publish makes a
  /// second copy of the same article. Saying so on screen is necessary and not sufficient:
  /// the sheet can be closed, so the fact has to outlive it.
  ///
  /// Filed in the same metadata table the data source id and the column map use, on purpose.
  /// It is a handful of entries about one device's own writing, it is read by one id at a
  /// time, and the alternative is a migration for a table that exists to cover a failure.
  /// Nothing here is a credential, so a backup carrying it is the behaviour the class
  /// already documents for [dataSourceIdKey].
  static const String pendingCreatedRowsKey = 'notion_pending_created_rows';

  /// How many unfinished creates are kept. Past this the oldest are dropped, because the
  /// queue exists for the author's *next* launch, not as an archive, and an unbounded
  /// blob in a metadata row is its own kind of leak.
  static const int pendingCreatedRowsCap = 20;

  /// The unfinished create for the device row [localArticleId], if there is one.
  ///
  /// A stored entry that names no article or no row is dropped rather than returned: a
  /// half-written record is exactly the thing that would send an app to write into a page
  /// id of "" (see [NotionClient.createPage] on why a blank id is never a real one).
  Future<NotionPendingCreatedRow?> readPendingCreatedRow(
    String localArticleId,
  ) async {
    final all = await _readPendingCreatedRows();
    final found = all[localArticleId];
    return found == null || !found.isUsable ? null : found;
  }

  /// Files [row] as an unfinished create, replacing any earlier one for the same article.
  ///
  /// Replacing is the point: two events from one write - the progress line and the terminal
  /// one - must not become two rows the app has to reconcile.
  Future<void> writePendingCreatedRow(NotionPendingCreatedRow row) async {
    if (!row.isUsable) return;
    final all = await _readPendingCreatedRows();
    all[row.localArticleId] = row;
    if (all.length > pendingCreatedRowsCap) {
      // Oldest first, and an entry with no readable stamp sorts first - it is the least
      // useful thing to keep. The comparison is total (never null, never equal-by-accident),
      // because a `sort` that disagrees with `==` on the same list is allowed to throw.
      final excess = all.length - pendingCreatedRowsCap;
      final keys = all.keys.toList()
        ..sort((a, b) {
          final byAt = (all[a]!.at ?? _epoch).compareTo(all[b]!.at ?? _epoch);
          return byAt != 0 ? byAt : a.compareTo(b);
        });
      for (final key in keys.take(excess)) {
        all.remove(key);
      }
    }
    await database.writeMetadata(pendingCreatedRowsKey, _encodePending(all));
  }

  /// Removes the unfinished create for [localArticleId], once its record really landed.
  Future<void> clearPendingCreatedRow(String localArticleId) async {
    final all = await _readPendingCreatedRows();
    if (!all.containsKey(localArticleId)) return;
    all.remove(localArticleId);
    if (all.isEmpty) {
      await database.deleteMetadata(pendingCreatedRowsKey);
      return;
    }
    await database.writeMetadata(pendingCreatedRowsKey, _encodePending(all));
  }

  Future<Map<String, NotionPendingCreatedRow>> _readPendingCreatedRows() async {
    final raw = await database.readMetadata(pendingCreatedRowsKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, NotionPendingCreatedRow>{};
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      // An unreadable queue is not a reason to lose the article's own configuration, and it
      // is not a reason to pretend there is nothing outstanding either - the caller sees null
      // and the create path refuses on its own evidence. Logged so a support read can tell a
      // corrupt row from an empty one.
      AppLogger.debug('notion pending-created-rows: unreadable JSON, ignored');
      return <String, NotionPendingCreatedRow>{};
    }
    if (decoded is! Map) return <String, NotionPendingCreatedRow>{};
    final out = <String, NotionPendingCreatedRow>{};
    for (final entry in decoded.entries) {
      final row = NotionPendingCreatedRow.fromStored(entry.key, entry.value);
      // Keyed by the row's own id rather than by `entry.key`: the decoded map's keys are
      // `dynamic`, this app's analyzer rejects an implicit dynamic downcast (`strict-casts`),
      // and the trimmed id is the one `writePendingCreatedRow` writes with - so the two ends
      // of the queue cannot drift apart on a stray space.
      if (row != null && row.isUsable) out[row.localArticleId] = row;
    }
    return out;
  }

  String _encodePending(Map<String, NotionPendingCreatedRow> all) {
    final keys = all.keys.toList()..sort();
    final encoded = <String, Object?>{
      for (final key in keys) key: all[key]!.toStored(),
    };
    return jsonEncode(encoded);
  }
}

/// One create that landed in Notion and has not been recorded on the device yet.
/// The stand-in for "we cannot tell when", so an unreadable stamp is dropped first.
final DateTime _epoch = DateTime.utc(1970);

class NotionPendingCreatedRow {
  const NotionPendingCreatedRow({
    required this.localArticleId,
    required this.pageId,
    required this.tableId,
    required this.at,
  });

  /// Reads one entry back out of the stored JSON, answering null for anything that is not a
  /// row this app could act on. Never throws: this queue is read on the way into a write.
  static NotionPendingCreatedRow? fromStored(Object? key, Object? value) {
    final id = key is String ? key.trim() : '';
    if (id.isEmpty || value is! Map) return null;
    final page = value['pageId'];
    final table = value['tableId'];
    final stamp = value['at'];
    if (page is! String || page.trim().isEmpty) return null;
    return NotionPendingCreatedRow(
      localArticleId: id,
      pageId: page.trim(),
      tableId: table is String ? table.trim() : '',
      at: DateTime.tryParse(stamp is String ? stamp : '')?.toUtc(),
    );
  }

  final String localArticleId;

  /// The row Notion made. Never blank - see [isUsable].
  final String pageId;

  /// The table it was addressed to, when the app still knew. Empty means "not recorded",
  /// and a later adopt has to re-read the parent rather than trust it.
  final String tableId;

  /// When this app noticed, on this device's clock. Null when the stored stamp was not
  /// readable; ordering alone is not worth refusing a row over.
  final DateTime? at;

  /// Whether this entry names a row at all. An entry that does not is worse than none: it
  /// would let the app claim a write-back target that points nowhere.
  bool get isUsable =>
      localArticleId.trim().isNotEmpty && pageId.trim().isNotEmpty;

  Map<String, Object?> toStored() => <String, Object?>{
    'pageId': pageId,
    'tableId': tableId,
    'at': at?.toIso8601String(),
  };
}
