import 'dart:convert';

import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';

/// An article that lives only on this device (the Local source).
///
/// Pure Dart: no persistence or UI types. It has no account, backend or
/// server revision - the Local source works fully offline and signed out.
/// Identity is a device-generated [id] (see [LocalArticleIds]), which is
/// deliberately namespaced apart from no-wave slugs and Notion page ids. An
/// imported file gets its id from its own content instead
/// ([LocalArticleIds.fromDigest]), which is what makes re-importing the same
/// article land on the same row.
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

  /// The date **the article claims for itself**, as authored data.
  ///
  /// This is the field [updatedAt] refuses to be: a date that arrived *about the
  /// article* rather than one the device stamped while writing a row. It is null
  /// when nothing authored one - an article written in this app has no date until
  /// its author gives it one, and inventing one is the failure this split exists
  /// to prevent (see the long note on [updatedAt]).
  ///
  /// It arrives from a file's front matter (`authored_at`, or the `date` a
  /// vault already carries) and, failing that, from the file's own modification
  /// time at import - never from `DateTime.now()`, which is [createdAt]'s job.
  /// Keeping the two apart is what lets the write-back path offer this date to a
  /// Notion table's publication column and still refuse to offer [updatedAt].
  final DateTime? authoredAt;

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
    this.authoredAt,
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
    DateTime? authoredAt,
    bool clearAuthoredAt = false,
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
      authoredAt: clearAuthoredAt ? null : (authoredAt ?? this.authoredAt),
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
      other.authoredAt == authoredAt &&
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
    authoredAt,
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

  /// An id that **is** the content: the same payload always names the same row.
  ///
  /// A `.md` file carries no id, and neither the file name nor its path may
  /// stand in for one - two different articles in two vaults share a name all
  /// the time, and naming is exactly what this repository refuses to treat as
  /// identity (`local_article_import.dart` matches an import by id and nothing
  /// else, "because two articles with the same title are two articles"). So the
  /// id comes from what the file *says*. That buys the only thing a batch import
  /// needs: pressing the same twenty files in again reports them as already
  /// here, not as twenty more copies.
  ///
  /// **What it costs, stated plainly**: an edited file is a different article.
  /// Content identity has no other answer - there is nothing left to recognise
  /// the earlier version by, once the name is refused as a key. The import sheet
  /// says so before the author confirms, and nothing here deletes the older row:
  /// two versions of one article on the device is a mess the author can see and
  /// clean up, while one version silently replaced is not.
  ///
  /// The digest is FNV-1a 64 ([_fnv1a64Hex]) over [payload], 16 lower-case hex
  /// digits, plus the payload's byte length. The length is not decoration: FNV
  /// is a checksum, not a hash built for collisions, and appending the length
  /// closes the class of pairs where one input is the other with trailing bytes
  /// that cancel out. 2^64 of space makes a real collision a birthday event far
  /// past any personal library, and the importer still refuses a same-id row
  /// whose content differs rather than trusting the digest alone.
  static String fromDigest(String payload) {
    return '$prefix${_fnv1a64Hex(payload)}${_byteLengthHex(payload)}';
  }

  /// The payload's UTF-8 length in 4 hex digits: 65 535 bytes is far past any
  /// article this app can hold (`AppLimits.editorMaxBodyLength`), so a longer
  /// one saturates rather than silently truncating the discriminator.
  static String _byteLengthHex(String payload) {
    final length = utf8.encode(payload).length;
    final capped = length > 0xFFFF ? 0xFFFF : length;
    return _limbHex(capped);
  }

  /// FNV-1a, 64-bit, 16 lower-case hex digits.
  ///
  /// The state is four 16-bit limbs and the multiply is schoolbook arithmetic
  /// on them, because a Dart `int` is exact on the VM but a double on a web
  /// compile, where `hash * 0x100000001b3` has already left the integers past
  /// 2^53. Every product below stays far under that, and the split and carry
  /// use `%` and `~/` rather than `&` and `>>` for the same reason: on a double
  /// the bitwise operators truncate to 32 bits first, which would make the
  /// digest depend on the host again - the exact failure this function exists
  /// to avoid, since an id that changes between platforms is an id that stops
  /// recognising its own article.
  ///
  /// `local_article_markdown_import_test.dart` pins it to the published FNV-1a
  /// 64 vectors rather than to its own output, for the reason `backupDigest` is
  /// pinned: an identity function checked against itself proves nothing.
  static String _fnv1a64Hex(String payload) {
    // 0xcbf29ce484222325, least significant limb first.
    final limb = <int>[0x2325, 0x8422, 0x9ce4, 0xcbf2];
    // 0x100000001b3, same order; the top limb of a 33-bit prime is zero.
    const prime = <int>[0x01b3, 0x0000, 0x0100, 0x0000];
    const base = 0x10000;
    final next = <int>[0, 0, 0, 0];
    for (final byte in utf8.encode(payload)) {
      limb[0] = limb[0] ^ byte; // one byte, so only the lowest limb moves
      var carry = 0;
      for (var i = 0; i < 4; i++) {
        var acc = carry;
        for (var j = 0; j <= i; j++) {
          acc += limb[j] * prime[i - j];
        }
        next[i] = acc % base;
        carry = acc ~/ base;
      }
      // The carry out of the top limb is the `mod 2^64` FNV itself does.
      for (var i = 0; i < 4; i++) {
        limb[i] = next[i];
      }
    }
    final buffer = StringBuffer();
    for (var i = 3; i >= 0; i--) {
      buffer.write(_limbHex(limb[i]));
    }
    return buffer.toString();
  }

  static String _limbHex(int value) => value.toRadixString(16).padLeft(4, '0');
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
