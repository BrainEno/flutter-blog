import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/drift.dart';

/// SQLite implementation of the Local article library. It depends only on
/// [AppDatabase] and never on an account, backend or network state.
class SqliteLocalArticleStore {
  final AppDatabase _db;
  const SqliteLocalArticleStore(this._db);

  /// Articles newest first (`updated_at DESC, id ASC`). [folder] matches
  /// exactly; [query] is a case-insensitive substring of title or body.
  Future<List<LocalArticle>> list({
    String? folder,
    String? query,
    int limit = 200,
  }) async {
    final where = <String>[];
    final args = <Variable>[];
    if (folder != null) {
      where.add('folder = ?');
      args.add(Variable<String>(folder));
    }
    final needle = query?.trim().toLowerCase() ?? '';
    if (needle.isNotEmpty) {
      where.add('(instr(lower(title), ?) > 0 OR instr(lower(body), ?) > 0)');
      args
        ..add(Variable<String>(needle))
        ..add(Variable<String>(needle));
    }
    final clause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    args.add(Variable<int>(limit));
    final rows = await _db
        .customSelect(
          'SELECT * FROM local_articles $clause '
          'ORDER BY updated_at DESC, id ASC LIMIT ?',
          variables: args,
        )
        .get();
    return [for (final row in rows) _fromRow(row)];
  }

  Future<LocalArticle?> get(String id) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM local_articles WHERE id = ?',
          variables: [Variable<String>(id)],
        )
        .get();
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  /// Inserts a new article at revision 0. The id must be a Local id.
  Future<LocalArticle> create(LocalArticle article) async {
    if (!LocalArticleIds.isLocalId(article.id)) {
      throw ArgumentError.value(article.id, 'id', 'not a Local id');
    }
    await _db.customStatement(
      'INSERT INTO local_articles (id, title, body, summary, tags, folder, '
      'created_at, updated_at, revision) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0)',
      _values(article),
    );
    return article.copyWith(revision: 0);
  }

  /// Saves [article] only if the stored revision still equals
  /// [expectedRevision]. Returns the article at the next revision.
  Future<LocalArticle> update(
    LocalArticle article, {
    required int expectedRevision,
  }) async {
    final changed = await _db.customUpdate(
      'UPDATE local_articles SET title = ?, body = ?, summary = ?, tags = ?, '
      'folder = ?, updated_at = ?, revision = revision + 1 '
      'WHERE id = ? AND revision = ?',
      variables: [
        Variable<String>(article.title),
        Variable<String>(article.body),
        Variable<String>(article.summary),
        Variable<String>(jsonEncode(article.tags)),
        Variable<String>(article.folder),
        Variable<int>(article.updatedAt.toUtc().millisecondsSinceEpoch),
        Variable<String>(article.id),
        Variable<int>(expectedRevision),
      ],
    );
    if (changed == 0) {
      throw LocalArticleConflictException(article.id, expectedRevision);
    }
    return article.copyWith(revision: expectedRevision + 1);
  }

  /// Deletes the article and its autosave buffer. Callers must confirm with
  /// the author first; this method does not ask.
  Future<void> delete(String id) async {
    await _db.customStatement(
      'DELETE FROM local_article_autosaves WHERE article_id = ?',
      [id],
    );
    await _db.customStatement('DELETE FROM local_articles WHERE id = ?', [id]);
  }

  /// Stores an unsaved buffer. Call before attempting [commit]; the buffer
  /// survives a crash or a failed save.
  ///
  /// The row is written only while the article exists (`INSERT ... SELECT
  /// ... WHERE EXISTS`). A debounced autosave that fires after a delete
  /// therefore cannot leave an orphan buffer behind, and cannot bring the
  /// article back. Returns false when nothing was stored.
  Future<bool> putAutosave(LocalAutosave autosave) async {
    final changed = await _db.customUpdate(
      'INSERT INTO local_article_autosaves '
      '(article_id, title, body, base_revision, saved_at) '
      'SELECT ?, ?, ?, ?, ? WHERE EXISTS '
      '(SELECT 1 FROM local_articles WHERE id = ?) '
      'ON CONFLICT(article_id) DO UPDATE SET title = excluded.title, '
      'body = excluded.body, base_revision = excluded.base_revision, '
      'saved_at = excluded.saved_at',
      variables: [
        Variable<String>(autosave.articleId),
        Variable<String>(autosave.title),
        Variable<String>(autosave.body),
        Variable<int>(autosave.baseRevision),
        Variable<int>(autosave.savedAt.toUtc().millisecondsSinceEpoch),
        Variable<String>(autosave.articleId),
      ],
    );
    return changed > 0;
  }

  /// Saves [article] and clears its autosave buffer in one transaction, so a
  /// reader can never see the new text together with a stale buffer, or the
  /// reverse. A conflict rolls both back.
  Future<LocalArticle> commit(
    LocalArticle article, {
    required int expectedRevision,
  }) => _db.transaction(() async {
    final saved = await update(article, expectedRevision: expectedRevision);
    await clearAutosave(
      article.id,
      title: article.title,
      body: article.body,
    );
    return saved;
  });

  Future<LocalAutosave?> getAutosave(String articleId) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM local_article_autosaves WHERE article_id = ?',
          variables: [Variable<String>(articleId)],
        )
        .get();
    if (rows.isEmpty) return null;
    final row = rows.single;
    return LocalAutosave(
      articleId: row.read<String>('article_id'),
      title: row.read<String>('title'),
      body: row.read<String>('body'),
      baseRevision: row.read<int>('base_revision'),
      savedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('saved_at'),
        isUtc: true,
      ),
    );
  }

  /// Removes the buffer only if it holds exactly [title] and [body]: the text
  /// a commit wrote, or the text of a copy that was just kept. A buffer with
  /// other text is newer work by another editor and stays.
  Future<void> clearAutosave(
    String articleId, {
    required String title,
    required String body,
  }) => _db.customStatement(
    'DELETE FROM local_article_autosaves '
    'WHERE article_id = ? AND title = ? AND body = ?',
    [articleId, title, body],
  );

  List<Object?> _values(LocalArticle article) => [
    article.id,
    article.title,
    article.body,
    article.summary,
    jsonEncode(article.tags),
    article.folder,
    article.createdAt.toUtc().millisecondsSinceEpoch,
    article.updatedAt.toUtc().millisecondsSinceEpoch,
  ];

  LocalArticle _fromRow(QueryRow row) {
    final tags = (jsonDecode(row.read<String>('tags')) as List).cast<String>();
    return LocalArticle(
      id: row.read<String>('id'),
      title: row.read<String>('title'),
      body: row.read<String>('body'),
      summary: row.read<String>('summary'),
      tags: tags,
      folder: row.read<String?>('folder'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('updated_at'),
        isUtc: true,
      ),
      revision: row.read<int>('revision'),
    );
  }
}
