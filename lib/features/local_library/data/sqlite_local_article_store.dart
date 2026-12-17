import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:drift/drift.dart';

/// SQLite implementation of the Local article library. It depends only on
/// [AppDatabase] and never on an account, backend or network state.
///
/// Two rules shape every write below, because this table is the only copy of
/// what the author typed:
///
/// * **A write is a compare-and-swap.** [update] and [commit] name the revision
///   they were typed against and the database decides; a row that moved on
///   answers [LocalArticleConflictException], and a row that is gone answers
///   [LocalArticleMissingException]. Neither is retried here, and neither is
///   reported as a success.
/// * **Multi-row changes are one transaction.** [create], [commit] and [delete]
///   touch `local_articles` and `local_article_autosaves` together, so a process
///   killed mid-write cannot leave an article without its buffer or a buffer
///   without its article - which is the difference between "an autosave arrived
///   late" and "a deleted article grew back".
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
  ///
  /// An id that is already taken is a [LocalArticleConflictException], not a
  /// SQLite unique-constraint crash: two saves of the same never-yet-written
  /// article can reach here (the editor creates the row on the first keystroke
  /// and the debounced save follows it), and the loser must be able to tell the
  /// author that instead of showing a storage error.
  ///
  /// A create is also the one moment the new-draft slot gives up its text: the
  /// row now holds it, so keeping the buffer would mean the next `/local/new`
  /// offers the same draft again. See [_handOverNewDraft] for what has to be
  /// true before anything is deleted.
  Future<LocalArticle> create(LocalArticle article) async {
    LocalArticleIds.ensureLocalId(article.id);
    LocalArticleIds.ensureNotNewDraftSlot(article.id);
    return _db.transaction(() async {
      final existing = await _db
          .customSelect(
            'SELECT 1 FROM local_articles WHERE id = ?',
            variables: [Variable<String>(article.id)],
          )
          .get();
      if (existing.isNotEmpty) {
        throw LocalArticleConflictException(article.id, article.revision);
      }
      await _db.customStatement(
        'INSERT INTO local_articles (id, title, body, summary, tags, folder, '
        'created_at, updated_at, authored_at, revision) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0)',
        _values(article),
      );
      await _handOverNewDraft(article);
      return article.copyWith(revision: 0);
    });
  }

  /// Drops the new-draft buffer this row took over, in the insert's
  /// transaction.
  ///
  /// Two conditions, because a create is not always the writer's own handover:
  /// the slot has to hold *this* text, and it has to have been written no later
  /// than this row's `created_at` - the same clock reading the editor gave its
  /// own buffer write. A newer or different buffer belongs to another window
  /// that typed after this create started, and its text is not in this row;
  /// deleting it would be the silent loss every rule here exists to avoid. An
  /// import that inserts this exact text first is the case the timestamp
  /// covers, and the text alone would not.
  Future<void> _handOverNewDraft(LocalArticle article) => _db.customStatement(
    'DELETE FROM local_article_autosaves WHERE article_id = ? '
    'AND saved_at <= ? AND title = ? AND body = ?',
    [
      LocalArticleIds.newDraftSlot,
      article.createdAt.toUtc().millisecondsSinceEpoch,
      article.title,
      article.body,
    ],
  );

  /// Saves [article] only if the stored revision still equals
  /// [expectedRevision]. Returns the article at the next revision.
  ///
  /// A write that changed nothing re-reads the row to say *why*: a newer
  /// revision is a conflict, a vanished row is a missing article. Guessing
  /// "conflict" for both would tell the author to reconcile with a text that no
  /// longer exists anywhere, and an autosave arriving after a delete must never
  /// be treated as "retry me".
  Future<LocalArticle> update(
    LocalArticle article, {
    required int expectedRevision,
  }) async {
    LocalArticleIds.ensureLocalId(article.id);
    LocalArticleIds.ensureNotNewDraftSlot(article.id);
    final changed = await _db.customUpdate(
      // `authored_at` travels with the row on every write: it is a fact about
      // the article, so an editor that re-saves the text must not drop it, and
      // `copyWith` keeps it unless a caller clears it on purpose.
      'UPDATE local_articles SET title = ?, body = ?, summary = ?, tags = ?, '
      'folder = ?, updated_at = ?, authored_at = ?, revision = revision + 1 '
      'WHERE id = ? AND revision = ?',
      variables: [
        Variable<String>(article.title),
        Variable<String>(article.body),
        Variable<String>(article.summary),
        Variable<String>(jsonEncode(article.tags)),
        Variable<String>(article.folder),
        Variable<int>(article.updatedAt.toUtc().millisecondsSinceEpoch),
        // Drift's `Variable` is bounded on `Object` but holds a nullable
        // value, so an absent date is `Variable<int>(null)` -> SQL NULL.
        Variable<int>(article.authoredAt?.toUtc().millisecondsSinceEpoch),
        Variable<String>(article.id),
        Variable<int>(expectedRevision),
      ],
    );
    if (changed == 0) {
      final stillThere = await get(article.id);
      throw stillThere == null
          ? LocalArticleMissingException(article.id)
          : LocalArticleConflictException(article.id, expectedRevision);
    }
    return article.copyWith(revision: expectedRevision + 1);
  }

  /// Deletes the article and its autosave buffer as one step.
  ///
  /// The buffer goes first and both statements share a transaction, so there is
  /// no moment a crash can leave a buffer whose article is gone: that buffer
  /// would be restored on the next open as a "new" article, which is a deleted
  /// text coming back to life. Callers must confirm with the author first; this
  /// method does not ask.
  Future<void> delete(String id) async {
    LocalArticleIds.ensureLocalId(id);
    LocalArticleIds.ensureNotNewDraftSlot(id);
    await _db.transaction(() async {
      await clearAutosave(id);
      await _db.customStatement('DELETE FROM local_articles WHERE id = ?', [
        id,
      ]);
      // The copy record goes with the row, in this same transaction. Left
      // behind it would tell the next "copy this" that the device already has
      // the article - about a row the reader deleted on purpose - and the
      // article would be un-copyable until a repair found the orphan (ADR 0014).
      await _db.customStatement(
        'DELETE FROM article_provenance WHERE local_article_id = ?',
        [id],
      );
    });
  }

  /// Stores an unsaved buffer. Call before attempting [commit]; the buffer
  /// survives a crash or a failed save.
  ///
  /// The row is written only while the article exists (`INSERT ... SELECT
  /// ... WHERE EXISTS`). A debounced autosave that fires after a delete
  /// therefore cannot leave an orphan buffer behind, and cannot bring the
  /// article back. Returns false when nothing was stored.
  /// The one exception is [LocalArticleIds.newDraftSlot]: the text of an
  /// article that has never been written has no row to belong to, and a buffer
  /// is the only place it can be durable. For that id alone the row check is
  /// skipped, and empty text deletes the slot instead of storing it - with no
  /// row to differ from, "the author cleared both fields" and "there is no
  /// draft" are the same statement, and the next open should be blank.
  Future<bool> putAutosave(LocalAutosave autosave) async {
    LocalArticleIds.ensureLocalId(autosave.articleId);
    if (LocalArticleIds.isNewDraftSlot(autosave.articleId)) {
      if (autosave.title.trim().isEmpty && autosave.body.trim().isEmpty) {
        await clearAutosave(autosave.articleId);
        return true;
      }
      await _db.customStatement(
        'INSERT INTO local_article_autosaves '
        '(article_id, title, body, base_revision, saved_at) '
        'VALUES (?, ?, ?, ?, ?) '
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
      return true;
    }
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
  ///
  /// A successful commit clears the buffer, and a conflict clears nothing: the
  /// buffer is the record of "there is text not in the row", and this is the
  /// only place allowed to say it is no longer true.
  ///
  /// [absorbsAutosaveSavedAtOrBefore] bounds the clear: without it every buffer
  /// of this article goes, including one another window wrote while this commit
  /// was in flight. A caller that knows which buffer its write absorbed passes
  /// that buffer's `savedAt`, and only buffers up to that instant are dropped -
  /// later text survives as the recovery record it is. `LocalEditorCubit` passes
  /// the timestamp of the autosave it wrote moments earlier, which is exactly
  /// its own buffer; callers that cannot tell leave it null and keep the
  /// coarser contract.
  Future<LocalArticle> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) => _db.transaction(() async {
    final saved = await update(article, expectedRevision: expectedRevision);
    final absorbs = absorbsAutosaveSavedAtOrBefore;
    if (absorbs == null) {
      await clearAutosave(article.id);
    } else {
      await clearAutosaveUpTo(article.id, absorbs);
    }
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

  Future<void> clearAutosave(String articleId) => _db.customStatement(
    'DELETE FROM local_article_autosaves WHERE article_id = ?',
    [articleId],
  );

  /// Drops the buffered text [articleId] had at or before [savedAtOrBefore].
  ///
  /// `saved_at` is the writer's own claim about when the buffer was taken, and
  /// the row's `updated_at` is set from the same clock in the same statement, so
  /// comparing them is a comparison of two writes by one process - not a
  /// comparison against a wall clock another writer might be running ahead of.
  Future<void> clearAutosaveUpTo(String articleId, DateTime savedAtOrBefore) =>
      _db.customStatement(
        'DELETE FROM local_article_autosaves WHERE article_id = ? '
        'AND saved_at <= ?',
        [articleId, savedAtOrBefore.toUtc().millisecondsSinceEpoch],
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
    article.authoredAt?.toUtc().millisecondsSinceEpoch,
  ];

  LocalArticle _fromRow(QueryRow row) {
    return LocalArticle(
      id: row.read<String>('id'),
      title: row.read<String>('title'),
      body: row.read<String>('body'),
      summary: row.read<String>('summary'),
      tags: _decodeTags(row.read<String>('tags')),
      folder: row.read<String?>('folder'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('updated_at'),
        isUtc: true,
      ),
      // A row written before v26 has no such column at all, and a restored or
      // hand-repaired file can carry the column with a value that is not a
      // number. Neither is a reason to lose the article - the same rule
      // `_decodeTags` states for `tags` - so an unreadable date reads as
      // "no date", which is what a pre-v26 row means anyway.
      authoredAt: _readTime(row, 'authored_at'),
      revision: row.read<int>('revision'),
    );
  }

  /// A nullable epoch-milliseconds cell, or null for anything unreadable.
  ///
  /// Not `row.read<int?>()`, which casts: a cell holding text - an older build's
  /// row, a restored file, a hand-repaired database - would throw out of [list]
  /// and cost the author every article in the library for one bad date. A column
  /// that is absent reads as null too, which is exactly what a pre-v26 file means.
  DateTime? _readTime(QueryRow row, String column) {
    final raw = row.data[column];
    if (raw is! int) return null;
    return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
  }

  /// One unreadable cell must not cost the author the whole library.
  ///
  /// `tags` is a JSON array, but this table can also hold a row written by an
  /// older build, a restored file or a hand-repaired database. Decoding it
  /// strictly used to throw out of [list], so a single bad row made every
  /// article unreadable in the UI while the text beside it was intact; the tags
  /// are then read as none, and the body survives to be saved again.
  static List<String> _decodeTags(String stored) {
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! List) return const [];
      return [
        for (final tag in decoded)
          if (tag is String) tag else tag.toString(),
      ];
    } on FormatException {
      return const [];
    }
  }
}
