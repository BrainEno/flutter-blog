import 'dart:convert';

import 'package:belog/features/local_library/domain/local_article.dart';

/// Thrown when an import file is not something this codec can read.
///
/// A malformed import is rejected as a whole; the codec never returns a
/// partial article list, so a half-readable backup cannot quietly drop rows.
class LocalArticleFormatException implements Exception {
  final String message;
  const LocalArticleFormatException(this.message);

  @override
  String toString() => 'LocalArticleFormatException: $message';
}

/// What a conversion could not carry across. Every lossy step produces one
/// note, so the UI can show the author exactly what changed (ADR 0001 D3).
enum ConversionNoteCode {
  /// Tags, summary or folder are not representable in the target format.
  metadataDropped,

  /// Markdown syntax was kept as plain characters (TXT has no structure).
  formatFlattened,

  /// The title was not in the file and was taken from its first line.
  titleInferred,

  /// A front-matter key this app does not know was ignored.
  unknownKey,
}

class ConversionNote {
  final ConversionNoteCode code;
  final String detail;
  const ConversionNote(this.code, this.detail);
}

class ConversionResult<T> {
  final T value;
  final List<ConversionNote> notes;
  const ConversionResult(this.value, [this.notes = const []]);
}

/// Conversions between [LocalArticle] and the four supported file formats.
///
/// DOCX is intentionally absent: it is a zip of WordprocessingML and needs
/// its own writer/reader with a loss report of its own (ADR 0001 P2). This
/// codec does not pretend that a renamed file is a conversion.
abstract final class LocalArticleCodec {
  static const String backupFormat = 'belog-local-library';
  static const int backupVersion = 1;

  // ---------- JSON backup (complete, lossless, round-trips) ----------

  static String encodeBackup(List<LocalArticle> articles, DateTime exportedAt) {
    final map = <String, Object?>{
      'format': backupFormat,
      'version': backupVersion,
      'exportedAt': exportedAt.toUtc().toIso8601String(),
      'articles': [for (final article in articles) _articleToJson(article)],
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  static List<LocalArticle> decodeBackup(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (error) {
      throw LocalArticleFormatException('not JSON: ${error.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const LocalArticleFormatException('backup root is not an object');
    }
    if (decoded['format'] != backupFormat) {
      throw const LocalArticleFormatException('not a Local library backup');
    }
    final version = decoded['version'];
    if (version is! int || version < 1) {
      throw const LocalArticleFormatException('backup version is missing');
    }
    if (version > backupVersion) {
      throw LocalArticleFormatException(
        'backup version $version is newer than supported $backupVersion',
      );
    }
    final rows = decoded['articles'];
    if (rows is! List) {
      throw const LocalArticleFormatException('backup has no article list');
    }
    final articles = <LocalArticle>[];
    final seen = <String>{};
    for (var i = 0; i < rows.length; i++) {
      final article = _articleFromJson(rows[i], i);
      if (!seen.add(article.id)) {
        throw LocalArticleFormatException(
          'duplicate article id at row $i: ${article.id}',
        );
      }
      articles.add(article);
    }
    return articles;
  }

  static Map<String, Object?> _articleToJson(LocalArticle article) => {
    'id': article.id,
    'title': article.title,
    'body': article.body,
    'summary': article.summary,
    'tags': article.tags,
    'folder': article.folder,
    'createdAt': article.createdAt.toUtc().toIso8601String(),
    'updatedAt': article.updatedAt.toUtc().toIso8601String(),
    'revision': article.revision,
  };

  static LocalArticle _articleFromJson(Object? raw, int index) {
    if (raw is! Map<String, Object?>) {
      throw LocalArticleFormatException('article $index is not an object');
    }
    return _readArticle(raw, index);
  }

  static LocalArticle _readArticle(Map<String, Object?> raw, int index) {
    final id = _requireString(raw, 'id', index);
    if (!LocalArticleIds.isLocalId(id)) {
      throw LocalArticleFormatException('article $index: id is not a Local id');
    }
    final tagsRaw = raw['tags'];
    if (tagsRaw is! List || tagsRaw.any((tag) => tag is! String)) {
      throw LocalArticleFormatException('article $index: tags must be strings');
    }
    final tags = <String>[
      for (final tag in tagsRaw)
        if (tag is String) tag,
    ];
    final folder = raw['folder'];
    if (folder != null && folder is! String) {
      throw LocalArticleFormatException('article $index: folder is invalid');
    }
    final summary = raw['summary'];
    final revision = raw['revision'];
    return LocalArticle(
      id: id,
      title: _requireString(raw, 'title', index),
      body: _requireString(raw, 'body', index),
      summary: summary is String ? summary : '',
      tags: tags,
      folder: folder is String ? folder : null,
      createdAt: _parseTime(_requireString(raw, 'createdAt', index), index),
      updatedAt: _parseTime(_requireString(raw, 'updatedAt', index), index),
      revision: revision is int && revision >= 0 ? revision : 0,
    );
  }

  static String _requireString(
    Map<String, Object?> raw,
    String key,
    int index,
  ) {
    final value = raw[key];
    if (value is! String) {
      throw LocalArticleFormatException('article $index: $key is missing');
    }
    return value;
  }

  static DateTime _parseTime(String text, int index) {
    final parsed = DateTime.tryParse(text);
    if (parsed == null) {
      throw LocalArticleFormatException('article $index: bad timestamp');
    }
    return parsed.toUtc();
  }

  // ---------- Markdown (native body, metadata in front matter) ----------

  static String encodeMarkdown(LocalArticle article) {
    final buffer = StringBuffer()
      ..writeln('---')
      ..writeln('title: ${jsonEncode(article.title)}');
    if (article.summary.isNotEmpty) {
      buffer.writeln('summary: ${jsonEncode(article.summary)}');
    }
    if (article.tags.isNotEmpty) {
      buffer.writeln('tags: ${jsonEncode(article.tags)}');
    }
    if (article.folder != null) {
      buffer.writeln('folder: ${jsonEncode(article.folder)}');
    }
    buffer
      ..writeln('---')
      ..writeln()
      ..write(article.body);
    return buffer.toString();
  }

  /// Reads a `.md` file into a new Local article. [newId] supplies the id;
  /// the file never carries one, so importing twice creates two articles
  /// on purpose (the author chose to import again).
  static ConversionResult<LocalArticle> decodeMarkdown(
    String text, {
    required String newId,
    required DateTime now,
  }) {
    final notes = <ConversionNote>[];
    final normalized = text.replaceAll('\r\n', '\n');
    var title = '';
    var summary = '';
    var tags = <String>[];
    String? folder;
    var body = normalized;

    final lines = normalized.split('\n');
    if (lines.isNotEmpty && lines.first == '---') {
      final close = lines.indexOf('---', 1);
      if (close > 0) {
        for (final line in lines.sublist(1, close)) {
          final colon = line.indexOf(':');
          if (colon <= 0) continue;
          final key = line.substring(0, colon).trim();
          final value = line.substring(colon + 1).trim();
          switch (key) {
            case 'title':
              title = _decodeScalar(value);
            case 'summary':
              summary = _decodeScalar(value);
            case 'tags':
              tags = _decodeTags(value);
            case 'folder':
              folder = _decodeScalar(value);
            default:
              notes.add(
                ConversionNote(
                  ConversionNoteCode.unknownKey,
                  'front matter: $key',
                ),
              );
          }
        }
        body = lines
            .sublist(close + 1)
            .join('\n')
            .replaceFirst(RegExp(r'^\n'), '');
      }
    }

    if (title.isEmpty) {
      final heading = RegExp(r'^#\s+(.+)$', multiLine: true).firstMatch(body);
      title = heading?.group(1)?.trim() ?? _firstNonEmptyLine(body);
      notes.add(ConversionNote(ConversionNoteCode.titleInferred, title));
    }

    return ConversionResult(
      LocalArticle(
        id: newId,
        title: title,
        body: body,
        summary: summary,
        tags: tags,
        folder: folder,
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
      ),
      notes,
    );
  }

  static String _decodeScalar(String value) {
    if (value.startsWith('"')) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is String) return decoded;
      } on FormatException {
        // Fall through to the raw text below.
      }
    }
    return value;
  }

  static List<String> _decodeTags(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return [
          for (final tag in decoded)
            if (tag is String && tag.isNotEmpty) tag,
        ];
      }
    } on FormatException {
      // Not a JSON array: treat as a comma-separated list.
    }
    return [
      for (final tag in value.split(','))
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
  }

  // ---------- Plain text (lossy: keeps body, drops structure) ----------

  static ConversionResult<String> encodeText(LocalArticle article) {
    final notes = <ConversionNote>[];
    if (article.tags.isNotEmpty ||
        article.summary.isNotEmpty ||
        article.folder != null) {
      notes.add(
        const ConversionNote(
          ConversionNoteCode.metadataDropped,
          'tags, summary and folder are not written to TXT',
        ),
      );
    }
    if (RegExp(
          r'^(#{1,6}\s|[*-]\s|>\s|```|\|)',
          multiLine: true,
        ).hasMatch(article.body) ||
        RegExp(r'[*_`\[\]]').hasMatch(article.body)) {
      notes.add(
        const ConversionNote(
          ConversionNoteCode.formatFlattened,
          'Markdown markers are kept as plain characters',
        ),
      );
    }
    return ConversionResult('${article.title}\n\n${article.body}', notes);
  }

  static ConversionResult<LocalArticle> decodeText(
    String text, {
    required String newId,
    required DateTime now,
  }) {
    final normalized = text.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final titleIndex = lines.indexWhere((line) => line.trim().isNotEmpty);
    final title = titleIndex < 0 ? '' : lines[titleIndex].trim();
    final body = titleIndex < 0
        ? ''
        : lines
              .sublist(titleIndex + 1)
              .join('\n')
              .replaceFirst(RegExp(r'^\n+'), '');
    return ConversionResult(
      LocalArticle(
        id: newId,
        title: title,
        body: body,
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
      ),
      [ConversionNote(ConversionNoteCode.titleInferred, title)],
    );
  }

  static String _firstNonEmptyLine(String text) {
    for (final line in text.split('\n')) {
      if (line.trim().isNotEmpty) return line.trim();
    }
    return '';
  }
}
