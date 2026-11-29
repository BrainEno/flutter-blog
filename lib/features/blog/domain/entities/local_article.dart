import 'dart:convert';

import 'package:belog/features/blog/domain/entities/article_source.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';

/// An article this device owns: written offline, stored in SQLite, never
/// requires a token.
///
/// Deliberately not `Blog`. `Blog` carries the shape of a no-wave row - a slug
/// for public addressing, a poster, a server revision - and a local article has
/// none of those. Keeping them apart is what stops a local row from being
/// addressed against the backend; [localArticleToBlog] is the one-way view that
/// lets the shared markdown rendering read a local article.
class LocalArticle {
  const LocalArticle({
    required this.id,
    required this.title,
    required this.content,
    required this.tags,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    this.isDraft = true,
  });

  /// The source this row belongs to, spelled out so a caller never has to
  /// infer it from which repository handed it the article.
  static const ArticleSource source = ArticleSource.local;

  final LocalArticleId id;
  final String title;

  /// The body in the app's markdown dialect - the same text the no-wave editor
  /// edits, so an article can move between the stores without a re-authoring.
  final String content;
  final List<String> tags;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// False once the author has published this article to no-wave from here.
  /// It is a label on the local copy, never a server state.
  final bool isDraft;

  /// Counts every accepted write, starting at 1.
  ///
  /// An autosave carries the revision it started from, so a stale write is
  /// rejected by the database rather than by a UI flag (see
  /// `LocalArticleEdit.expectedRevision`).
  final int revision;

  /// The stored encoding of [tags]: a JSON array, matching how every other
  /// tag list in this database is kept.
  static String encodeTags(List<String> tags) => jsonEncode(tags);

  /// Reads back [encodeTags]; anything unparseable is no tags rather than a
  /// crashed list, because a corrupt tag cell must not hide the text beside it.
  static List<String> decodeTags(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final tag in decoded)
          if (tag is String) tag else tag.toString(),
      ];
    } on FormatException {
      return const [];
    }
  }

  LocalArticle copyWith({
    String? title,
    String? content,
    List<String>? tags,
    bool? isDraft,
    DateTime? updatedAt,
    int? revision,
  }) => LocalArticle(
    id: id,
    title: title ?? this.title,
    content: content ?? this.content,
    tags: tags ?? this.tags,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    revision: revision ?? this.revision,
    isDraft: isDraft ?? this.isDraft,
  );
}

/// Splits the tag field of the local library into stored tags.
///
/// Comma, full-width comma or one per line; blanks and duplicates collapse, so
/// typing the same tag three times does not store (or render) three chips for
/// one thing. Lives next to [LocalArticleEdit] because that list is exactly what
/// a save carries - the editor, the tests and any future importer must agree.
List<String> parseLocalArticleTags(String raw) {
  final parts = raw.split(_tagSeparators);
  return List.unmodifiable({
    for (final part in parts)
      if (part.trim().isNotEmpty) part.trim(),
  });
}

final RegExp _tagSeparators = RegExp(r'[,，\n]');
