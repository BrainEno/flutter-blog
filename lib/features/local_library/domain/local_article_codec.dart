import 'dart:convert';

import 'package:belog/features/local_library/domain/local_article.dart';

/// Thrown when an import file is not something this codec can read.
///
/// A malformed import is rejected as a whole; the codec never returns a
/// partial article list, so a half-readable backup cannot quietly drop rows.
/// Why a file could not be turned into library rows.
///
/// A screen reads this instead of [LocalArticleFormatException.message]: the
/// message is English prose for the log, and what the author can *do* differs
/// per case - pick another file, re-export it, or update the app. The codec is
/// the thing that knows which case it is, so the reason lives on its exception
/// and nowhere else; `local_import_copy_test.dart` demands wording for every
/// value, so a new one cannot ship without a sentence to show.
enum LocalArticleFormatIssue {
  /// Not a Local backup at all: the root is another shape, or its `format`
  /// names something else.
  notABackup,

  /// Its own checksum does not match the articles, or the checksum field is
  /// missing or broken in a file that promises one. Incomplete, or changed
  /// after it was written - which is exactly when importing would be unsafe.
  editedOrTruncated,

  /// Written by a newer app than this one.
  newerVersion,

  /// The file claims a checksum this build cannot compute, so nothing can be
  /// said about whether it is whole.
  unknownAlgorithm,

  /// A row the file says it has cannot be read.
  malformed,

  /// Refused before it was read: no file of this size is one author's library
  /// export, and reading it into memory is the failure being prevented.
  tooLarge,

  /// A Word document, recognized by the parts inside it rather than by its
  /// extension. This build writes those files and cannot yet read them, so the
  /// author is told which of the two directions is missing instead of being
  /// shown a decode error for bytes that are not text at all.
  wordDocument,
}

class LocalArticleFormatException implements Exception {
  final String message;

  /// What to tell the author. The default is
  /// [LocalArticleFormatIssue.malformed], so a refusal gets a label only where
  /// the label changes what the author can do about it.
  final LocalArticleFormatIssue issue;

  const LocalArticleFormatException(
    this.message, {
    this.issue = LocalArticleFormatIssue.malformed,
  });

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

  /// An image referenced from the body was left out, because writing a file is
  /// not a licence to fetch someone else's bytes.
  mediaDropped,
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

/// What a backup file handed over, and how much of it can be trusted.
///
/// The articles alone were not enough: an import has to be able to say "this
/// file predates checksums, so nothing here proves it arrived whole" without
/// dressing that up as a failure. `LocalArticleFormatException` stays reserved
/// for a file the codec refuses outright - a truncated or edited backup with a
/// checksum that does not match is that kind of file, and it never reaches this
/// object.
class LocalArticleBackup {
  const LocalArticleBackup({
    required this.articles,
    required this.version,
    required this.checksumState,
  });

  final List<LocalArticle> articles;

  /// The `version` the file carried, kept so an import can say which writer
  /// produced the file it is about to change.
  final int version;

  final LocalArticleBackupChecksum checksumState;
}

/// Whether a backup file proved itself complete.
enum LocalArticleBackupChecksum {
  /// The file's checksum covers exactly the articles read from it.
  verified,

  /// Written before backups carried a checksum: nothing proves the file is
  /// whole, so the import has to say so instead of pretending to have checked.
  absent,
}

/// Conversions between [LocalArticle] and the four supported file formats.
///
/// DOCX is deliberately not in this codec: it is a zip of WordprocessingML, so
/// it needs its own writer and its own loss report, which live in
/// `local_docx_document.dart` (ADR 0001 P2, ADR 0015). Keeping it out of a text
/// codec is also how this file refuses to pretend a renamed file is a
/// conversion.
abstract final class LocalArticleCodec {
  static const String backupFormat = 'belog-local-library';

  /// Bumped to 2 when the file started carrying [backupChecksumAlgorithm]: a
  /// version-1 file is still readable, and says so by having no checksum.
  static const int backupVersion = 2;

  /// The checksum's own name, written into the file with it.
  ///
  /// `fnv1a32` is a **completeness** check, not a security digest: it catches a
  /// truncated download, a half-saved file and a hand edit, and it is 8 hex
  /// digits of pure Dart with no key to manage. Making it a signature would
  /// mean an app that can verify it, and an app that can verify it can also
  /// forge it - so the field is deliberately not called that, and nothing may
  /// treat a matching checksum as proof of who wrote the file.
  static const String backupChecksumAlgorithm = 'fnv1a32';

  // ---------- JSON backup (complete, lossless, round-trips) ----------

  static String encodeBackup(List<LocalArticle> articles, DateTime exportedAt) {
    final canonical = canonicalBackupArticles(articles);
    final map = <String, Object?>{
      'format': backupFormat,
      'version': backupVersion,
      'exportedAt': exportedAt.toUtc().toIso8601String(),
      'checksum': '$backupChecksumAlgorithm:${backupDigest(canonical)}',
      'articles': jsonDecode(canonical),
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// The digest input: the article array, in the compact form of [jsonEncode].
  ///
  /// Canonical rather than "the file's own text", because the file is
  /// pretty-printed and a share target may re-wrap it; and canonical in *both*
  /// directions, because the reader re-encodes what it parsed. What that buys
  /// is a check over the *values*: re-indenting the file cannot break it, while
  /// a byte changed in a body, a dropped row or a truncated array cannot pass
  /// it. A timestamp rewritten as the same instant in another offset stays
  /// verified, and that is the right limit - the digest promises the library
  /// would receive what the author wrote, not that the bytes are the ones this
  /// app emitted.
  static String canonicalBackupArticles(List<LocalArticle> articles) =>
      jsonEncode([for (final article in articles) _articleToJson(article)]);

  static LocalArticleBackup decodeBackup(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (error) {
      throw LocalArticleFormatException(
        'not JSON: ${error.message}',
        issue: LocalArticleFormatIssue.notABackup,
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw const LocalArticleFormatException(
        'backup root is not an object',
        issue: LocalArticleFormatIssue.notABackup,
      );
    }
    if (decoded['format'] != backupFormat) {
      throw const LocalArticleFormatException(
        'not a Local library backup',
        issue: LocalArticleFormatIssue.notABackup,
      );
    }
    final version = decoded['version'];
    if (version is! int || version < 1) {
      throw const LocalArticleFormatException('backup version is missing');
    }
    if (version > backupVersion) {
      throw LocalArticleFormatException(
        'backup version $version is newer than supported $backupVersion',
        issue: LocalArticleFormatIssue.newerVersion,
      );
    }
    final rows = decoded['articles'];
    if (rows is! List) {
      throw const LocalArticleFormatException(
        'backup has no article list',
        issue: LocalArticleFormatIssue.malformed,
      );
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
    return LocalArticleBackup(
      articles: articles,
      version: version,
      checksumState: _checkChecksum(decoded, articles, version),
    );
  }

  /// A v2 file either proves itself or is refused; a v1 file only says it is
  /// unproven. Refusing to import is cheap here and expensive later: rows are
  /// about to be written into the library, and a half-read file is how an
  /// import ends up deleting an article the author never meant to touch.
  static LocalArticleBackupChecksum _checkChecksum(
    Map<String, Object?> decoded,
    List<LocalArticle> articles,
    int version,
  ) {
    final checksum = decoded['checksum'];
    if (version < 2) {
      // A file written before this field existed is not corrupt *because* of
      // that; and a v1 file that does carry one is not this app's to judge.
      return LocalArticleBackupChecksum.absent;
    }
    if (checksum is! String) {
      throw const LocalArticleFormatException(
        'a version-2 backup must carry a checksum',
        issue: LocalArticleFormatIssue.editedOrTruncated,
      );
    }
    final separator = checksum.indexOf(':');
    if (separator <= 0) {
      throw const LocalArticleFormatException(
        'backup checksum is malformed',
        issue: LocalArticleFormatIssue.editedOrTruncated,
      );
    }
    final algorithm = checksum.substring(0, separator);
    if (algorithm != backupChecksumAlgorithm) {
      // Guessing would mean accepting whatever follows, which is the opposite
      // of what a checksum is for.
      throw LocalArticleFormatException(
        'backup checksum algorithm $algorithm is not understood',
        issue: LocalArticleFormatIssue.unknownAlgorithm,
      );
    }
    final digest = backupDigest(canonicalBackupArticles(articles));
    if (checksum.substring(separator + 1) != digest) {
      throw const LocalArticleFormatException(
        'backup does not match its checksum - it was edited or truncated',
        issue: LocalArticleFormatIssue.editedOrTruncated,
      );
    }
    return LocalArticleBackupChecksum.verified;
  }

  /// The backup digest: FNV-1a over the UTF-8 bytes, 32-bit, 8 lower-case hex.
  ///
  /// Public because it is part of what a backup file *means*: a reader needs
  /// the same function, and `local_article_codec_test.dart` pins it to the
  /// published FNV-1a vectors, not to this implementation's own output.
  ///
  /// The multiply is split in half on purpose. Dart's `int` is 64-bit on the
  /// VM, where `(hash ^ byte) * prime` is exact, but it is a double on a JS
  /// compile, where 2^57 rounds - and a checksum whose value depends on the
  /// host's integer width is worse than no checksum at all. Each half stays
  /// exact, and the mask keeps the low 32 bits, which is all FNV-1a keeps
  /// anyway.
  static String backupDigest(String text) {
    const prime = 0x01000193;
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(text)) {
      hash ^= byte;
      final low = (hash & 0xFFFF) * prime;
      final high = ((hash >> 16) * prime) & 0xFFFF;
      hash = (low + (high << 16)) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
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
