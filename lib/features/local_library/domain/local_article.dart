import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';

/// An article that lives only on this device (the Local source).
///
/// Pure Dart: no persistence or UI types. It has no account, backend or
/// server revision - the Local source works fully offline and signed out.
/// Identity is a device-generated [id] (see [LocalArticleIds]), which is
/// deliberately namespaced apart from no-wave slugs and Notion page ids.
class LocalArticle {
  final String id;
  final String title;

  /// Markdown source. The Local source keeps the full Markdown text.
  final String body;
  final String summary;
  final List<String> tags;

  /// A folder path such as `essays/2026`, or null for the library root.
  final String? folder;
  final DateTime createdAt;

  /// When **this device** last wrote the row. Not a date about the article.
  ///
  /// Every writer of a row stamps it with the clock: the editor on each save
  /// (`local_editor_cubit.dart`), the copier at the moment of copying
  /// (`local_article_copy.dart`), the import codec. It is a bookkeeping field for
  /// the same reason `revision` is - it tells you when the device touched this row.
  ///
  /// It is therefore **not** an authored date, and must not be offered to anything
  /// that wants one. A Notion table's publication-date column is the author's claim
  /// about the article, and writing a save timestamp into it makes the claim up on
  /// the spot: the workspace shows the article as published today, and nothing there
  /// can later tell the two apart. The write-back path leaves that column alone and
  /// says so on screen (`notion_write_back_flow.dart`); a future one needs a date
  /// that arrives as authored data, which the copy flow does not keep today - the
  /// page's own date column is read into `Blog.updatedAt` for display and is then
  /// forgotten, while `ArticleProvenance.originUpdatedAt` holds the page's *edit*
  /// stamp rather than its date.
  final DateTime updatedAt;

  /// Increments on every saved change. Writers pass the revision they read
  /// and the store refuses a write against a newer one (no silent overwrite
  /// between two open editors).
  final int revision;

  /// The article's identity, as the source names it.
  ///
  /// The device id is the id; the local revision travels with it, so a
  /// write can name the revision it read. The server's work id is null:
  /// there is no server here.
  ArticleRef get ref => ArticleRef(
    source: ContentSourceId.local,
    id: id,
    revision: revision.toString(),
  );

  const LocalArticle({
    required this.id,
    required this.title,
    required this.body,
    this.summary = '',
    this.tags = const [],
    this.folder,
    required this.createdAt,
    required this.updatedAt,
    this.revision = 0,
  });

  LocalArticle copyWith({
    String? title,
    String? body,
    String? summary,
    List<String>? tags,
    String? folder,
    bool clearFolder = false,
    DateTime? updatedAt,
    int? revision,
  }) {
    return LocalArticle(
      id: id,
      title: title ?? this.title,
      body: body ?? this.body,
      summary: summary ?? this.summary,
      tags: tags ?? this.tags,
      folder: clearFolder ? null : (folder ?? this.folder),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      revision: revision ?? this.revision,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LocalArticle &&
      other.id == id &&
      other.title == title &&
      other.body == body &&
      other.summary == summary &&
      _listEquals(other.tags, tags) &&
      other.folder == folder &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    body,
    summary,
    Object.hashAll(tags),
    folder,
    createdAt,
    updatedAt,
    revision,
  );
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Identifiers for Local articles. Prefixed so a Local id can never be
/// mistaken for a no-wave slug or a Notion page id in a shared cache key.
abstract final class LocalArticleIds {
  static const String prefix = 'local:';

  static bool isLocalId(String id) => id.startsWith(prefix);

  /// The buffer slot of the article that does not exist yet.
  ///
  /// An autosave needs a row to belong to (ADR 0005, `docs/sqlite-storage.md`):
  /// a buffer whose article is gone is what lets a deleted text grow back, so
  /// the store refuses to write one. A brand-new draft is the one case where
  /// "no row yet" is not a deleted row - the author is typing into `/local/new`
  /// and the first keystroke's create is in flight, or has failed. With no home
  /// of its own, that text is durable only from the moment a row exists, and
  /// that window is where a crash or a relaunch lands.
  ///
  /// So one id is reserved for it. It holds a buffer and never a row: every row
  /// write refuses it. It cannot collide with a real article either, because
  /// [fromRandomHex] only produces `local:` plus 32 lowercase hex digits.
  static const String newDraftSlot = 'local:new';

  static bool isNewDraftSlot(String id) => id == newDraftSlot;

  /// The check a *row* write adds on top of [ensureLocalId]: the slot names a
  /// buffer, so a create, commit or delete that asks for it is a caller bug.
  static void ensureNotNewDraftSlot(String id) {
    if (isNewDraftSlot(id)) {
      throw ArgumentError.value(
        id,
        'id',
        'the new-draft slot holds unsaved text only - it never names a row',
      );
    }
  }

  /// The check every *write* path uses, so a no-wave slug or a hand-written
  /// location can never address a row here. Throwing (rather than returning
  /// false) is deliberate: these ids come from routes and import files, and a
  /// caller that got one has a bug to report, not a row to skip.
  static void ensureLocalId(String id) {
    if (!isLocalId(id)) {
      throw ArgumentError.value(id, 'id', 'not a Local id');
    }
  }

  static String fromRandomHex(String hex) {
    if (hex.isEmpty || !RegExp(r'^[0-9a-f]+$').hasMatch(hex)) {
      throw ArgumentError.value(hex, 'hex', 'must be lowercase hex');
    }
    return '$prefix$hex';
  }
}

/// Thrown when a write names an article that is no longer in the library -
/// deleted while the editor was open, or after a late autosave.
///
/// Distinct from [LocalArticleConflictException] because the two need different
/// answers: a conflict means someone else's text is on disk and the author can
/// choose; a missing article means there is nothing to update, and writing
/// anyway would resurrect a row the author deleted on purpose. The repository
/// port promises exactly this split (`notFound` for a deleted article).
class LocalArticleMissingException implements Exception {
  final String id;
  const LocalArticleMissingException(this.id);

  @override
  String toString() => 'LocalArticleMissingException($id)';
}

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
