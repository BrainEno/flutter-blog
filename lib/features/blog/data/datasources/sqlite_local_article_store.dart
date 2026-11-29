import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:drift/drift.dart';

/// The local article library's storage: the only reader and writer of
/// `local_articles`.
///
/// It is deliberately not a partition of `blog_cache`. The cache holds copies
/// of server rows, is bounded per locale and evicts least-recently-read rows
/// (see `docs/offline-library.md`); an author's own writing must never be
/// evicted to make room for a feed page. And the cache is namespaced by the
/// backend its rows came from, while these rows belong to no backend at all -
/// repointing the install at another API origin must not hide them
/// (docs/adr/0002).
class SqliteLocalArticleStore {
  SqliteLocalArticleStore(this.database);

  final AppDatabase database;

  Future<void> _writeTail = Future<void>.value();

  /// The stored columns, in the order [_toArticle] reads them back.
  static const String _columns =
      'id, title, content, tags, is_draft, created_at, updated_at, revision';

  /// `LIKE` needs two identical operands; a blank query needs none.
  static const String _searchClause =
      r"WHERE (lower(title) LIKE ? ESCAPE '\' OR lower(content) LIKE ? "
      r"ESCAPE '\')";

  /// Orders all mutations made through this store, even if an earlier write
  /// fails. A delayed autosave must not overtake the delete that came after
  /// it, and a list reloaded right after a save must see that save.
  Future<T> _serializeWrite<T>(Future<T> Function() operation) {
    final result = _writeTail.then((_) => operation());
    _writeTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<LocalArticle> insert({
    required LocalArticleId id,
    required String title,
    required String content,
    required List<String> tags,
    required bool isDraft,
    required DateTime now,
  }) => _serializeWrite(() async {
    final microseconds = now.microsecondsSinceEpoch;
    await database.customInsert(
      'INSERT INTO local_articles (id, title, content, tags, is_draft, '
      'created_at, updated_at, revision) VALUES (?, ?, ?, ?, ?, ?, ?, 1)',
      variables: [
        Variable<String>(id.value),
        Variable<String>(title),
        Variable<String>(content),
        Variable<String>(LocalArticle.encodeTags(tags)),
        Variable<int>(isDraft ? 1 : 0),
        Variable<int>(microseconds),
        Variable<int>(microseconds),
      ],
    );
    return LocalArticle(
      id: id,
      title: title,
      content: content,
      tags: List.unmodifiable(tags),
      isDraft: isDraft,
      createdAt: now,
      updatedAt: now,
      revision: 1,
    );
  });

  /// Writes the body of [id] only while the row still stands at
  /// [expectedRevision], and reports whether a row was written.
  ///
  /// A false return means "the row moved or went away". It is never retried
  /// here: re-reading and re-applying quietly is how one editor's text ends up
  /// in another editor's article.
  Future<bool> update({
    required LocalArticleId id,
    required String title,
    required String content,
    required List<String> tags,
    required bool isDraft,
    required DateTime now,
    required int expectedRevision,
  }) => _serializeWrite(
    () => database
        .customUpdate(
          'UPDATE local_articles SET title = ?, content = ?, tags = ?, '
          'is_draft = ?, updated_at = ?, revision = revision + 1 '
          'WHERE id = ? AND revision = ?',
          variables: [
            Variable<String>(title),
            Variable<String>(content),
            Variable<String>(LocalArticle.encodeTags(tags)),
            Variable<int>(isDraft ? 1 : 0),
            Variable<int>(now.microsecondsSinceEpoch),
            Variable<String>(id.value),
            Variable<int>(expectedRevision),
          ],
        )
        .then((changed) => changed > 0),
  );

  /// The row as it stands now, or null when it is gone.
  ///
  /// Reads wait for the write tail, so a screen that reloaded after a save
  /// cannot be served the pre-save row.
  Future<LocalArticle?> findById(LocalArticleId id) async {
    await _writeTail;
    final row = await database
        .customSelect(
          'SELECT $_columns FROM local_articles WHERE id = ? LIMIT 1',
          variables: [Variable<String>(id.value)],
        )
        .getSingleOrNull();
    return row == null ? null : _toArticle(row);
  }

  /// The library page, newest first. A blank [query] means "everything".
  Future<List<LocalArticle>> page({
    String query = '',
    int limit = AppLimits.localArticlePageSize,
    int offset = 0,
  }) async {
    await _writeTail;
    final trimmed = query.trim();
    final rows = await database
        .customSelect(
          'SELECT $_columns FROM local_articles ${trimmed.isEmpty ? '' : _searchClause} '
          'ORDER BY updated_at DESC, id ASC LIMIT ? OFFSET ?',
          variables: [
            for (final value in _searchValues(trimmed)) Variable<String>(value),
            Variable<int>(limit),
            Variable<int>(offset),
          ],
        )
        .get();
    return rows.map(_toArticle).toList();
  }

  Future<int> count({String query = ''}) async {
    final trimmed = query.trim();
    final row = await database
        .customSelect(
          'SELECT COUNT(*) AS total FROM local_articles '
          '${trimmed.isEmpty ? '' : _searchClause}',
          variables: [
            for (final value in _searchValues(trimmed)) Variable<String>(value),
          ],
        )
        .getSingle();
    return row.read<int>('total');
  }

  /// Deletes one article, reporting whether a row was there.
  Future<bool> delete(LocalArticleId id) => _serializeWrite(
    () => database
        .customUpdate(
          'DELETE FROM local_articles WHERE id = ?',
          variables: [Variable<String>(id.value)],
        )
        .then((changed) => changed > 0),
  );

  static List<String> _searchValues(String trimmedQuery) {
    if (trimmedQuery.isEmpty) return const [];
    final term = _likePattern(trimmedQuery);
    return [term, term];
  }

  /// Turns user input into a `LIKE` operand: `%`, `_` and the escape
  /// character itself stay literal, so searching for `100%` finds `100%`.
  static String _likePattern(String query) {
    final escaped = query
        .toLowerCase()
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    return '%$escaped%';
  }

  static LocalArticle _toArticle(QueryRow row) {
    final revision = row.read<int>('revision');
    return LocalArticle(
      id: LocalArticleId(row.read<String>('id')),
      title: row.read<String>('title'),
      content: row.read<String>('content'),
      tags: LocalArticle.decodeTags(row.read<String>('tags')),
      isDraft: row.read<int>('is_draft') != 0,
      createdAt: DateTime.fromMicrosecondsSinceEpoch(
        row.read<int>('created_at'),
      ),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(
        row.read<int>('updated_at'),
      ),
      revision: revision,
    );
  }
}
