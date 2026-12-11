import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:drift/drift.dart';

class SqliteReadingHistoryStore
    implements ReadingHistoryStore, UnattributedHistoryMaintenance {
  SqliteReadingHistoryStore(this.database, {required this.namespace});

  final AppDatabase database;

  /// The namespace the rows are filed under, asked for on every call.
  ///
  /// Handed in by the composition root, like every other namespaced store
  /// (ADR 0002): the rows' scope is a value a store is given, not a fact it
  /// re-derives from a URL.
  ///
  /// A function rather than a value because this store belongs to the device
  /// half and the device half outlives the origin (ADR 0012): the database
  /// stays open across a runtime backend switch, so the rows stay and the
  /// namespace moves with the origin that is talking now. A store that
  /// captured the namespace once would keep reading the old origin's rows
  /// under the new origin - which is what ADR 0002 forbids.
  final String Function() namespace;

  @override
  Future<void> record({required ReadingAudience audience, required Blog blog}) {
    final ref = blog.ref;
    return database.customStatement(
      'INSERT INTO reading_history(backend, source, user_id, blog_id, title, poster_name, image_url, read_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(backend, source, user_id, blog_id) DO UPDATE SET title = excluded.title, '
      'poster_name = excluded.poster_name, image_url = excluded.image_url, '
      'read_at = excluded.read_at',
      [
        namespace(),
        ref.source.wireName,
        audience.key,
        ref.id,
        blog.title,
        blog.posterName ?? '',
        blog.imageUrl,
        DateTime.now().microsecondsSinceEpoch,
      ],
    );
  }

  @override
  Future<List<ReadingHistoryEntry>> list({
    required ReadingAudience audience,
    int limit = AppLimits.readingHistoryPageSize,
  }) async {
    final rows = await database
        .customSelect(
          'SELECT source, blog_id, title, poster_name, image_url, read_at, progress '
          'FROM reading_history WHERE backend = ? AND user_id = ? '
          'ORDER BY read_at DESC, blog_id ASC LIMIT ?',
          variables: [
            Variable<String>(namespace()),
            Variable<String>(audience.key),
            Variable<int>(limit),
          ],
        )
        .get();
    return rows
        .map(
          (row) => ReadingHistoryEntry(
            source:
                contentSourceIdFromWire(row.read<String>('source')) ??
                ContentSourceId.nowave,
            blogId: row.read<String>('blog_id'),
            title: row.read<String>('title'),
            posterName: row.read<String>('poster_name'),
            imageUrl: row.read<String>('image_url'),
            readAt: DateTime.fromMicrosecondsSinceEpoch(
              row.read<int>('read_at'),
            ),
            progress: row.read<double?>('progress'),
          ),
        )
        .toList();
  }

  @override
  Future<void> saveProgress({
    required ReadingAudience audience,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) => database.customStatement(
    'UPDATE reading_history SET progress = ? '
    'WHERE backend = ? AND source = ? AND user_id = ? AND blog_id = ?',
    [
      progress.clamp(0.0, 1.0),
      namespace(),
      source.wireName,
      audience.key,
      blogId,
    ],
  );

  @override
  Future<double?> progressOf({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    final row = await database
        .customSelect(
          'SELECT progress FROM reading_history '
          'WHERE backend = ? AND source = ? AND user_id = ? AND blog_id = ?',
          variables: [
            Variable<String>(namespace()),
            Variable<String>(source.wireName),
            Variable<String>(audience.key),
            Variable<String>(blogId),
          ],
        )
        .getSingleOrNull();
    return row?.read<double?>('progress');
  }

  @override
  Future<void> remove({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) => database.customStatement(
    'DELETE FROM reading_history WHERE backend = ? AND source = ? AND user_id = ? AND blog_id = ?',
    [namespace(), source.wireName, audience.key, blogId],
  );

  @override
  Future<void> clear({required ReadingAudience audience}) =>
      database.customStatement(
        'DELETE FROM reading_history WHERE backend = ? AND user_id = ?',
        [namespace(), audience.key],
      );
  @override
  Future<bool> hasUnattributedHistory() async =>
      (await database
          .customSelect(
            "SELECT 1 AS present FROM reading_history WHERE backend = '' LIMIT 1",
          )
          .getSingleOrNull()) !=
      null;

  @override
  Future<void> clearUnattributedHistory() => database.customStatement(
    "DELETE FROM reading_history WHERE backend = ''",
  );
}
