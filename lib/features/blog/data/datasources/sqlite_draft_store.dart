import 'dart:convert';

import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/repositories/blog_draft_store.dart';
import 'package:belog/features/blog/domain/entities/blog_draft.dart';
import 'package:drift/drift.dart';

/// Account-scoped drafts. The old `drafts` table is deliberately never read
/// for an account: no version of that table recorded an owner.
class SqliteBlogDraftStore implements BlogDraftStore {
  SqliteBlogDraftStore(this.database, {required this.namespace});

  final AppDatabase database;

  /// The namespace these rows belong to, handed in by the composition root.
  ///
  /// A store that derived one of its own could not be checked against the one
  /// the rest of the app uses, and `_backend`-shaped knowledge of URLs is what
  /// ADR 0002 retires: a row's scope is a value, not something to compute.
  final String namespace;
  Future<void> _writeTail = Future<void>.value();

  static void _requireUserId(String userId) {
    if (userId.isEmpty || userId != userId.trim()) {
      throw ArgumentError('A non-empty, unmodified account id is required.');
    }
  }

  /// Order all mutations made through this store, even if an earlier write
  /// fails. A publish cleanup cannot overtake a pending auto-save, and a
  /// newly opened editor's load waits for earlier saves from the old editor.
  Future<T> _serializeWrite<T>(Future<T> Function() operation) {
    final result = _writeTail.then((_) => operation());
    _writeTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  @override
  Future<BlogDraft?> load(String? blogId, {required String userId}) async {
    _requireUserId(userId);
    await _writeTail;
    return _load(blogId, userId);
  }

  Future<BlogDraft?> _load(String? blogId, String userId) async {
    final row = await database
        .customSelect(
          'SELECT * FROM account_drafts '
          'WHERE backend = ? AND user_id = ? AND blog_id IS ? LIMIT 1',
          variables: [
            Variable<String>(namespace),
            Variable<String>(userId),
            Variable<String>(blogId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return _draftFromRow(row);
  }

  /// Reading one row is the same job whoever wrote the `WHERE` clause, so the
  /// scoped query and the cross-namespace probe share it. The filter stays the
  /// caller's business: only [newestDraftFromOtherBackend] may hand this a row
  /// whose `backend` is not [namespace].
  BlogDraft _draftFromRow(QueryRow row) {
    return BlogDraft(
      userId: row.read<String>('user_id'),
      blogId: row.readNullable<String>('blog_id'),
      title: row.read<String>('title'),
      content: row.read<String>('content'),
      tags: (jsonDecode(row.read<String>('tags')) as List).cast<String>(),
      // NULL is "the picker was never touched", which is not the same as an
      // empty list: the first leaves the article's categories alone.
      categoryIds: switch (row.readNullable<String>('category_ids')) {
        final String encoded => (jsonDecode(encoded) as List).cast<String>(),
        null => null,
      },
      // A legacy or damaged condition is deliberately unavailable; the
      // editor preserves this draft but must refuse an unfenced remote write.
      expectedRevision: ArticleRevision.parse(
        row.readNullable<String>('expected_revision'),
      ),
      // NULL is "the summary was left alone", as for the categories.
      summary: row.readNullable<String>('summary'),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(
        row.read<int>('updated_at'),
      ),
    )..id = row.read<int>('id');
  }

  @override
  Future<void> save(BlogDraft draft) {
    _requireUserId(draft.userId);
    // Capture the mutable tag list before this write waits for its turn.
    final tags = jsonEncode(draft.tags);
    final categoryIds = switch (draft.categoryIds) {
      final List<String> ids => jsonEncode(ids),
      null => null,
    };
    final expectedRevision = draft.expectedRevision?.value;
    return _serializeWrite(() async {
      await database.transaction(() async {
        final existing = await _load(draft.blogId, draft.userId);
        if (existing != null) {
          draft.id = existing.id;
          await database.customStatement(
            'UPDATE account_drafts SET title = ?, content = ?, tags = ?, '
            'category_ids = ?, expected_revision = ?, summary = ?, '
            'updated_at = ? '
            'WHERE id = ? AND backend = ? AND user_id = ? AND blog_id IS ?',
            [
              draft.title,
              draft.content,
              tags,
              categoryIds,
              expectedRevision,
              draft.summary,
              draft.updatedAt.microsecondsSinceEpoch,
              draft.id,
              namespace,
              draft.userId,
              draft.blogId,
            ],
          );
        } else {
          final id = await database.customInsert(
            'INSERT INTO account_drafts(backend, user_id, blog_id, title, '
            'content, tags, category_ids, expected_revision, summary, '
            'updated_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            variables: [
              Variable<String>(namespace),
              Variable<String>(draft.userId),
              Variable<String>(draft.blogId),
              Variable(draft.title),
              Variable(draft.content),
              Variable(tags),
              Variable<String>(categoryIds),
              Variable<String>(expectedRevision),
              Variable<String>(draft.summary),
              Variable(draft.updatedAt.microsecondsSinceEpoch),
            ],
          );
          draft.id = id;
        }
      });
    });
  }

  @override
  Future<OtherBackendDraft?> newestDraftFromOtherBackend(
    String? blogId, {
    required String userId,
  }) async {
    _requireUserId(userId);
    await _writeTail;
    // The one read in this file allowed to leave `namespace` behind, and
    // it leaves it only to answer "is there something to recover": no write path
    // in this file takes a row from another scope. `ORDER BY updated_at DESC`
    // picks the freshest orphan, which is the one worth asking about.
    final row = await database
        .customSelect(
          'SELECT * FROM account_drafts '
          'WHERE backend <> ? AND user_id = ? AND blog_id IS ? '
          'ORDER BY updated_at DESC LIMIT 1',
          variables: [
            Variable<String>(namespace),
            Variable<String>(userId),
            Variable<String>(blogId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return OtherBackendDraft(
      draft: _draftFromRow(row),
      backend: row.read<String>('backend'),
    );
  }

  @override
  Future<bool> saveIfAbsent(BlogDraft draft) {
    _requireUserId(draft.userId);
    // Same capture discipline as `save`: the controllers can change while this
    // write waits for its turn.
    final tags = jsonEncode(draft.tags);
    final categoryIds = switch (draft.categoryIds) {
      final List<String> ids => jsonEncode(ids),
      null => null,
    };
    final expectedRevision = draft.expectedRevision?.value;
    var written = false;
    return _serializeWrite(() async {
      await database.transaction(() async {
        // The unique index on (backend, user_id, blog_id) makes this check
        // atomic anyway; asking first is what turns a lost race into `false`
        // instead of an exception the recovery prompt would have to explain.
        if (await _load(draft.blogId, draft.userId) != null) return;
        final id = await database.customInsert(
          'INSERT INTO account_drafts(backend, user_id, blog_id, title, '
          'content, tags, category_ids, expected_revision, summary, '
          'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            Variable<String>(namespace),
            Variable<String>(draft.userId),
            Variable<String>(draft.blogId),
            Variable(draft.title),
            Variable(draft.content),
            Variable(tags),
            Variable<String>(categoryIds),
            Variable<String>(expectedRevision),
            Variable<String>(draft.summary),
            Variable(draft.updatedAt.microsecondsSinceEpoch),
          ],
        );
        draft.id = id;
        written = true;
      });
      return written;
    });
  }

  @override
  Future<bool> discardIfUnchanged(BlogDraft draft) {
    _requireUserId(draft.userId);
    final id = draft.id;
    return _serializeWrite(() async {
      final deleted = await database.customUpdate(
        'DELETE FROM account_drafts '
        'WHERE id = ? AND backend = ? AND user_id = ? AND blog_id IS ? '
        'AND updated_at = ? AND title = ? AND content = ? AND tags = ? '
        'AND category_ids IS ? AND expected_revision IS ? AND summary IS ?',
        variables: [
          Variable(id),
          Variable<String>(namespace),
          Variable<String>(draft.userId),
          Variable<String>(draft.blogId),
          Variable<int>(draft.updatedAt.microsecondsSinceEpoch),
          Variable<String>(draft.title),
          Variable<String>(draft.content),
          Variable<String>(jsonEncode(draft.tags)),
          Variable<String>(
            draft.categoryIds == null ? null : jsonEncode(draft.categoryIds),
          ),
          Variable<String>(draft.expectedRevision?.value),
          Variable<String>(draft.summary),
        ],
      );
      return deleted == 1;
    });
  }

  @override
  Future<bool> hasUnclaimedDrafts() async {
    final rows = await database
        .customSelect('SELECT 1 FROM drafts LIMIT 1')
        .get();
    return rows.isNotEmpty;
  }

  @override
  Future<int> deleteDraftsFor(
    String? blogId, {
    required String userId,
    DateTime? olderThan,
  }) {
    _requireUserId(userId);
    return _serializeWrite(() {
      if (olderThan == null) {
        return database.customUpdate(
          'DELETE FROM account_drafts WHERE backend = ? AND user_id = ? AND blog_id IS ?',
          variables: [
            Variable<String>(namespace),
            Variable<String>(userId),
            Variable<String>(blogId),
          ],
        );
      }
      return database.customUpdate(
        'DELETE FROM account_drafts WHERE backend = ? AND user_id = ? AND blog_id IS ? AND updated_at < ?',
        variables: [
          Variable<String>(namespace),
          Variable<String>(userId),
          Variable<String>(blogId),
          Variable<int>(olderThan.microsecondsSinceEpoch),
        ],
      );
    });
  }
}
