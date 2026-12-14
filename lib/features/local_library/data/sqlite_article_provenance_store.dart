import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/drift.dart';

/// SQLite records of which device rows came from copying another source.
///
/// The table is deliberately small and it holds **no article text**: the copy
/// is a row in `local_articles` like any other, and this is only the answer to
/// "where did that row come from, and what had it said when it was taken".
/// Storing the text here would make two copies of one article on one device and
/// force the app to decide which one an edit writes to - the exact thing ADR
/// 0014 exists to avoid.
///
/// Two constraints, and they are the design rather than a detail:
///
/// * `local_article_id` is the primary key - one row on this device came from at
///   most one article. (A row edited by hand into a merge of two sources has no
///   honest answer here, and the copy flow never makes one.)
/// * `(origin_namespace, origin_source, origin_id)` is unique - one article in
///   one workspace has at most one copy here. That is what makes "copy this"
///   idempotent, which is the promise P3's first slice has to keep.
///
/// It depends on [AppDatabase] and nothing else, like the rest of the Local
/// library: no account, no backend, no session, so it works in a Local-only
/// launch.
class SqliteArticleProvenanceStore implements ArticleProvenanceStore {
  final AppDatabase _db;
  const SqliteArticleProvenanceStore(this._db);

  @override
  Future<ArticleProvenance?> copyRecordOf({
    required ArticleRef origin,
    required String originNamespace,
  }) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM article_provenance '
          'WHERE origin_namespace = ? AND origin_source = ? AND origin_id = ?',
          variables: [
            Variable<String>(originNamespace),
            Variable<String>(origin.source.wireName),
            Variable<String>(origin.id),
          ],
        )
        .get();
    for (final row in rows) {
      final found = _fromRow(row);
      if (found != null) return found;
    }
    return null;
  }

  /// The record of a device row, by that row's id.
  ///
  /// [local_article_id] is the table's primary key, so this is a one-row lookup:
  /// a device row came from at most one article, which is the same constraint
  /// [record] writes.
  @override
  Future<ArticleProvenance?> copyRecordOfLocalArticle(
    String localArticleId,
  ) async {
    LocalArticleIds.ensureLocalId(localArticleId);
    final rows = await _db
        .customSelect(
          'SELECT * FROM article_provenance WHERE local_article_id = ?',
          variables: [Variable<String>(localArticleId)],
        )
        .get();
    for (final row in rows) {
      // The one case where a row exists and the answer is null: the record names
      // a source this build does not know. It is not "no copy" - the row *is* a
      // copy - it is a copy this app cannot act on. See [_fromRow].
      return _fromRow(row);
    }
    return null;
  }

  /// Points the origin at [provenance]'s row, and drops any older point.
  ///
  /// Explicit rather than `INSERT OR REPLACE`: the unique origin index alone
  /// would delete whichever row previously named that origin, and a store that
  /// silently strips *another* article's provenance deserves a sentence saying
  /// it is meant. It is meant - one origin has one copy, so the older row stops
  /// being a copy and becomes a plain device article, which is exactly what the
  /// reader can see on screen (both rows still exist, and neither is deleted).
  @override
  Future<void> record(ArticleProvenance provenance) async {
    LocalArticleIds.ensureLocalId(provenance.localArticleId);
    await _db.transaction(() async {
      await _db.customStatement(
        'DELETE FROM article_provenance '
        'WHERE origin_namespace = ? AND origin_source = ? AND origin_id = ?',
        [
          provenance.originNamespace,
          provenance.origin.source.wireName,
          provenance.origin.id,
        ],
      );
      await _db.customStatement(
        'DELETE FROM article_provenance WHERE local_article_id = ?',
        [provenance.localArticleId],
      );
      await _db.customStatement(
        'INSERT INTO article_provenance (local_article_id, origin_source, '
        'origin_id, origin_namespace, origin_title, copied_at, '
        'origin_updated_at, local_revision) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          provenance.localArticleId,
          provenance.origin.source.wireName,
          provenance.origin.id,
          provenance.originNamespace,
          provenance.originTitle,
          provenance.copiedAt.millisecondsSinceEpoch,
          provenance.originUpdatedAt.millisecondsSinceEpoch,
          provenance.localRevision,
        ],
      );
    });
  }

  /// The records whose row is a copy of something in [originNamespace].
  ///
  /// For a library page that wants to mark which rows came from elsewhere. It is
  /// keyed by namespace rather than by source because two workspaces are two
  /// sources that share an origin (ADR 0013), and a reader switching workspaces
  /// should not see the other one's copies flagged.
  Future<List<ArticleProvenance>> listForNamespace(
    String originNamespace,
  ) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM article_provenance WHERE origin_namespace = ? '
          'ORDER BY copied_at DESC',
          variables: [Variable<String>(originNamespace)],
        )
        .get();
    return [for (final row in rows) ?_fromRow(row)];
  }

  /// Drops the record naming [localArticleId].
  ///
  /// [SqliteLocalArticleStore.delete] runs this inside its own transaction, which
  /// is the only place it needs to run: a record whose row is gone would tell a
  /// later copy "you already have this" about an article the reader deleted.
  Future<void> forget(String localArticleId) async {
    LocalArticleIds.ensureLocalId(localArticleId);
    await _db.customStatement(
      'DELETE FROM article_provenance WHERE local_article_id = ?',
      [localArticleId],
    );
  }

  /// null when the row names a source this build does not know.
  ///
  /// The reading history defaults such a row to no-wave, which is right for it:
  /// a stale label on a row the device wrote itself. Here it would be a lie about
  /// where a copy came from, and the reader would be pointed at an article that
  /// is not the one they copied. An unknown source is a record this app cannot
  /// act on, so it is left out of every answer rather than guessed at.
  ArticleProvenance? _fromRow(QueryRow row) {
    final source = contentSourceIdFromWire(row.read<String>('origin_source'));
    if (source == null) return null;
    return ArticleProvenance(
      localArticleId: row.read<String>('local_article_id'),
      origin: ArticleRef(source: source, id: row.read<String>('origin_id')),
      originNamespace: row.read<String>('origin_namespace'),
      originTitle: row.read<String>('origin_title'),
      copiedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('copied_at'),
        isUtc: true,
      ),
      originUpdatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('origin_updated_at'),
        isUtc: true,
      ),
      localRevision: row.read<int>('local_revision'),
    );
  }
}
