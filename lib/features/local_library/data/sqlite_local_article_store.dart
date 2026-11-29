import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/drift.dart';

/// Thrown when a save names a revision older than the stored one: another
/// editor saved first. The caller keeps its text and offers a reload; it
/// never retries with the newer revision silently.
class LocalArticleConflictException implements Exception {
  final String id;
  final int expectedRevision;
  const LocalArticleConflictException(this.id, this.expectedRevision);

  @override
  String toString() =>
      'LocalArticleConflictException($id, expected $expectedRevision)';
}

/// An unsaved buffer kept until the article row catches up with it.
class LocalAutosave {
  final String articleId;
  final String title;
  final String body;

  /// The article revision the buffer was typed against.
  final int baseRevision;
  final DateTime savedAt;

  const LocalAutosave({
    required this.articleId,
    required this.title,
    required this.body,
    required this.baseRevision,
    required this.savedAt,
  });
}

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

  /// Stores an unsaved buffer. Call before attempting [update]; the buffer
  /// survives a crash or a failed save.
  Future<void> putAutosave(LocalAutosave autosave) async {
    await _db.customStatement(
      'INSERT INTO local_article_autosaves '
      '(article_id, title, body, base_revision, saved_at) VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(article_id) DO UPDATE SET title = excluded.title, '
      'body = excluded.body, base_revision = excluded.base_revision, '
      'saved_at = excluded.saved_at',
      [
        autosave.articleId,
        autosave.title,
        autosave.body,
        autosave.baseRevision,
        autosave.savedAt.toUtc().millisecondsSinceEpoch,
      ],
    );
  }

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

  Future<void> clearAutosave(String articleId) => _db.customStatement(
    'DELETE FROM local_article_autosaves WHERE article_id = ?',
    [articleId],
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
