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

  /// A date the file named could not be read as one, so the article arrived
  /// with no date rather than with a guessed one. Vaults write `date:` in a
  /// dozen dialects (`2024-05-01`, `May 4, 2024`, a wiki template, a number of
  /// days since an epoch) and this app reads ISO 8601 instants only: guessing
  /// across those would put an article under the wrong month, and a publication
  /// date that is wrong is worse than one that is missing - the write-back path
  /// hands exactly this value to a Notion table, where nobody can tell an
  /// invented date from an authored one afterwards.
  dateIgnored,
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
  ///
  /// Bumped to 3 when an article gained [LocalArticle.authoredAt]. The number
  /// moves because the *canonical form the checksum is taken over* moves: a
  /// version-2 file's digest covers the article array without that key, so
  /// re-encoding a v2 file with the new field would report a hand-written
  /// backup as an edited one - accusing an author of corrupting a file they
  /// never touched. [_articleToJson] therefore writes `authoredAt` only at v3
  /// and above, and [_readArticle] reads it only there; a v2 file's articles
  /// arrive with no date, which is the truth about a file written before the
  /// app kept one.
  static const int backupVersion = 3;

  /// The first backup version whose rows carry [LocalArticle.authoredAt].
  static const int backupVersionWithAuthoredAt = 3;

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
  static String canonicalBackupArticles(
    List<LocalArticle> articles, {
    int version = backupVersion,
  }) => jsonEncode([
    for (final article in articles) _articleToJson(article, version: version),
  ]);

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
      final article = _articleFromJson(rows[i], i, version: version);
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
    // The file's own version, not this build's: see [backupVersion].
    final digest = backupDigest(
      canonicalBackupArticles(articles, version: version),
    );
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

  static Map<String, Object?> _articleToJson(
    LocalArticle article, {
    required int version,
  }) => {
    'id': article.id,
    'title': article.title,
    'body': article.body,
    'summary': article.summary,
    'tags': article.tags,
    'folder': article.folder,
    'createdAt': article.createdAt.toUtc().toIso8601String(),
    'updatedAt': article.updatedAt.toUtc().toIso8601String(),
    // Written only from v3, so a v2 digest stays a digest over a v2 shape.
    if (version >= backupVersionWithAuthoredAt)
      'authoredAt': article.authoredAt?.toUtc().toIso8601String(),
    'revision': article.revision,
  };

  static LocalArticle _articleFromJson(
    Object? raw,
    int index, {
    required int version,
  }) {
    if (raw is! Map<String, Object?>) {
      throw LocalArticleFormatException('article $index is not an object');
    }
    return _readArticle(raw, index, version: version);
  }

  static LocalArticle _readArticle(
    Map<String, Object?> raw,
    int index, {
    required int version,
  }) {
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
      // Only a v3 row may claim one. A date the file's own version does not
      // define is not authored data this build may invent from it.
      authoredAt: version >= backupVersionWithAuthoredAt
          ? _readOptionalTime(raw['authoredAt'], index)
          : null,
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

  /// A date the file may or may not carry. `null` is an answer, not a failure:
  /// an article with no authored date is the normal case, and refusing the whole
  /// backup over one unreadable date would be the loudest way to lose a library.
  static DateTime? _readOptionalTime(Object? raw, int index) {
    if (raw is! String || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    return parsed?.toUtc();
  }

  static DateTime _parseTime(String text, int index) {
    final parsed = DateTime.tryParse(text);
    if (parsed == null) {
      throw LocalArticleFormatException('article $index: bad timestamp');
    }
    return parsed.toUtc();
  }

  // ---------- Markdown (native body, metadata in front matter) ----------

  /// The tag an imported file gets when it names none.
  ///
  /// The owner's rule for P5: an article must arrive as an article, and a file
  /// without a `tags:` line still has to be findable, so it lands in the
  /// catch-all rather than in an untagged limbo the library cannot filter on.
  ///
  /// This is the app's **stored** value, not a display string: `localizedTag`
  /// (`lib/core/l10n/tag_l10n.dart:10`) maps it to `tagOther`, so an English
  /// reader sees "Other" and a Chinese reader sees「其他」for the same rows. The
  /// four built-in values are the same ones `editorTagOptions` offers, so an
  /// imported article is filterable and re-editable like any hand-written one.
  static const String fallbackTag = '其他';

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
    // Written, not implied: an export that dropped the date would come back with
    // no way to tell "there was none" from "the writer forgot". The file's own
    // modification time is *not* a substitute - saving an export refreshes that.
    if (article.authoredAt != null) {
      buffer.writeln(
        'authored_at: ${jsonEncode(article.authoredAt!.toUtc().toIso8601String())}',
      );
    }
    buffer
      ..writeln('---')
      ..writeln()
      // `writeln`, not `write`: [canonicalMarkdownText] no longer keeps a file's
      // trailing newline in `body`, so writing the body verbatim would export a
      // text file with no final newline - the thing git and vim warn about, and
      // what a vault editor silently repairs on the first save. The newline is
      // still not content when the file comes back in, because the same canonical
      // form strips it again; an export round-trips through its own reader.
      ..writeln(article.body);
    return buffer.toString();
  }

  /// The platform half of [canonicalMarkdownText]: no byte-order mark, and one
  /// newline style. Private because nothing outside this codec should treat it as
  /// the whole rule - a file's trailing blank lines are the other half, and a caller
  /// that normalized only this would store text its own ids do not name.
  ///
  /// Both halves matter to *identity*, not only to reading. A Windows author's
  /// file and the same file from a Mac differ only in line endings; a BOM at the
  /// front of the file breaks the `---` on the first line, so the whole front
  /// matter silently becomes body text.
  static String _normalizePlatformShape(String text) {
    final stripped = text.startsWith('\uFEFF') ? text.substring(1) : text;
    return stripped.replaceAll('\r\n', '\n');
  }

  /// **The one canonical form of a Markdown file**, used by the two questions that
  /// have to agree: what a file *is* (its id, `markdownImportId`) and what its
  /// article *says* (the body this codec stores).
  ///
  /// The private half above handles the platform - a byte-order mark and CRLF
  /// endings are one text arrived at by two operating systems. `trimRight` then
  /// handles the end of the file, where an editor that saves with a final newline,
  /// or with a blank line more than last time, is not saying anything: nothing
  /// follows a hard break at the end of a document, so trailing whitespace there
  /// carries no meaning worth keeping.
  ///
  /// Interior lines are **left alone**, including their two trailing spaces, which
  /// are Markdown's hard break - that whitespace is content, so a note that gained
  /// one changes both its id and its body, and the two still agree.
  ///
  /// That agreement is the invariant, and it is what a repeat import depends on:
  /// the id digests this form, so two files that differ only at the end name the
  /// same row - and if the row's stored body were the untrimmed text, that row
  /// would then disagree with the article being imported into it, and the plan
  /// would report a collision on the author's own unchanged note instead of
  /// "already here". Deriving the article from the same string the id digests is
  /// what makes that impossible-by-construction rather than a case to remember.
  static String canonicalMarkdownText(String text) {
    return _normalizePlatformShape(text).trimRight();
  }

  /// Reads a `.md` file into a new Local article, and reports what it had to
  /// invent. Thin wrapper over [decodeMarkdownFile] for callers that only want
  /// the article; the import sheet wants the whole answer.
  static ConversionResult<LocalArticle> decodeMarkdown(
    String text, {
    required String newId,
    required DateTime now,
    DateTime? fileModifiedAt,
  }) {
    final decoded = decodeMarkdownFile(
      text,
      newId: newId,
      now: now,
      fileModifiedAt: fileModifiedAt,
    );
    return ConversionResult(decoded.article, decoded.notes);
  }

  /// Reads a `.md` file into a new Local article.
  ///
  /// [newId] is the article's identity, which a `.md` file never carries: the
  /// importer derives it from the file's own text ([markdownImportId]), so
  /// pressing the same twenty files in again names the same twenty rows instead
  /// of doubling the library. A file's name is deliberately not the input to
  /// that - two `draft.md` files in two vaults are two articles.
  ///
  /// [fileModifiedAt] is the picked file's modification time, used only when the
  /// front matter named no date, and [LocalArticleAuthoredDateSource] says which
  /// of the two a row got. It is the second choice rather than the first because
  /// saving a file rewrites it: a vault synced yesterday would otherwise report
  /// every article as published yesterday, which is a date nobody authored.
  /// Neither source giving one leaves [LocalArticle.authoredAt] null - `now` is
  /// never a candidate for it, whatever the caller's clock says.
  static LocalArticleMarkdownDecode decodeMarkdownFile(
    String text, {
    required String newId,
    required DateTime now,
    DateTime? fileModifiedAt,
  }) {
    final notes = <ConversionNote>[];
    // The canonical form, not merely the platform-normalized one: everything below
    // - the body, the inferred title, the front matter's own lines - is read out of
    // the same string `markdownImportId` digests, which is the invariant
    // [canonicalMarkdownText] exists to hold.
    final normalized = canonicalMarkdownText(text);
    var title = '';
    var summary = '';
    var tags = <String>[];
    String? folder;
    // The authored date and whether the file spoke of one at all: a file that
    // says `date: last tuesday` must not fall back to its own modification
    // time, because "we could not read your date" is information the screen
    // needs and "we picked one for you" is not.
    DateTime? authoredAt;
    var dateSeen = false;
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
            case 'authored_at':
            case 'date':
            case 'published':
            case 'created':
              // The four keys above mean the same thing - "this article has a
              // date" - and `authored_at` comes first because it is the key this
              // app writes, so an export round-trips through its own reader no
              // matter what a vault editor added beside it. Then the keys real
              // vaults already carry: `date` from Obsidian's templates and most
              // static-site generators, `published` from blog exports, `created`
              // from the rest. Reading only one of them would silently discard a
              // date the author did record; the first one in this order wins, and
              // a file that names two keeps the winner rather than merging them.
              if (!dateSeen) {
                dateSeen = true;
                final scalar = _decodeScalar(value);
                authoredAt = DateTime.tryParse(scalar)?.toUtc();
                if (authoredAt == null) {
                  notes.add(
                    ConversionNote(
                      ConversionNoteCode.dateIgnored,
                      '$key: $value',
                    ),
                  );
                }
              }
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

    // Where the date came from, recorded *before* the fallback is applied: this
    // is the only moment that knows. A screen cannot recover it afterwards by
    // comparing the article's date with the file's, because a front matter that
    // says exactly the instant the file was saved is a real answer that the
    // comparison would file under the wrong one.
    final usedFallbackTag = tags.isEmpty;
    final dateFromFrontMatter = authoredAt != null;
    // A file that *spoke* of a date and could not be read is not a file that said
    // nothing. Falling back to the modification time there would put a date the
    // author never wrote into the article - and then offer it, confidently, as the
    // file's own date. `dateIgnored` already says the truth on screen, so the date
    // stays absent; the clock only stands in for a file that never claimed one.
    // The clock only stands in when it *could* be the author's date. A modification
    // time after the moment the app received the file cannot describe work the author
    // did - it is a clock or copy artifact - and offering it as a publication date
    // would put a future day in their name. Note this is not a claim that a plausible
    // mtime is the original file's: on mobile the picker hands over a copy, and that
    // residue is exactly what `authoredDateSource == fileMetadata` exists to say.
    final hasUsableClock =
        fileModifiedAt != null && !fileModifiedAt.isAfter(now);
    final usableFileClock = hasUsableClock ? fileModifiedAt.toUtc() : null;
    final finalDate = authoredAt ?? (dateSeen ? null : usableFileClock);
    return LocalArticleMarkdownDecode(
      article: LocalArticle(
        id: newId,
        title: title,
        body: body,
        summary: summary,
        // A file that named no tags still has to be findable, so it lands in the
        // app's catch-all rather than in an untagged limbo the library cannot
        // filter on. The stored value is the taxonomy's, not a display string -
        // see [fallbackTag].
        tags: tags.isEmpty ? const [fallbackTag] : tags,
        folder: folder,
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
        authoredAt: finalDate,
      ),
      notes: notes,
      usedFallbackTag: usedFallbackTag,
      authoredDateSource: finalDate == null
          ? LocalArticleAuthoredDateSource.none
          : dateFromFrontMatter
          ? LocalArticleAuthoredDateSource.frontMatter
          : LocalArticleAuthoredDateSource.fileMetadata,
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
    final text = value.trim();
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return [
          for (final tag in decoded)
            if (tag is String && tag.isNotEmpty) tag,
        ];
      }
    } on FormatException {
      // Not a JSON array: treat as a comma-separated list.
    }
    // The fallback is a comma list, and the brackets belong to that syntax rather
    // than to a tag's name: `[city, 随笔]` with unquoted items is not JSON, and it is
    // how Obsidian and most static-site templates write tags. Splitting it without
    // stripping the pair would file the first tag as `[city` - invisible to a filter
    // on `city`, and permanent, because the id of that article is its text.
    final list = text.startsWith('[') && text.endsWith(']')
        ? text.substring(1, text.length - 1)
        : text;
    return [
      for (final tag in list.split(','))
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

/// What one `.md` file became, and how much of it was not in the file.
class LocalArticleMarkdownDecode {
  const LocalArticleMarkdownDecode({
    required this.article,
    required this.notes,
    required this.authoredDateSource,
    required this.usedFallbackTag,
  });

  final LocalArticle article;
  final List<ConversionNote> notes;

  /// Where [LocalArticle.authoredAt] came from - the author's front matter, the
  /// file system's clock, or nowhere. Said out loud because the write-back path
  /// hands exactly this value to a Notion table's publication column, and a date
  /// the file system made up should never be presented as one the author wrote.
  final LocalArticleAuthoredDateSource authoredDateSource;

  /// Whether [LocalArticle.fallbackTag] is here because the file named no tags,
  /// rather than because an author wrote that tag on purpose. Reported because the
  /// two look identical afterwards, and a sheet that said "N files named no tags"
  /// by counting the tag would be counting the wrong thing.
  final bool usedFallbackTag;
}

/// Why an imported article has the date it has.
enum LocalArticleAuthoredDateSource {
  /// The front matter named one and it parsed: the author's own claim.
  frontMatter,

  /// The file named none, so its modification time stands in: a date the machine
  /// knows, not one the author wrote.
  fileMetadata,

  /// Neither, so the article has no date and nothing filled one in.
  none,
}
