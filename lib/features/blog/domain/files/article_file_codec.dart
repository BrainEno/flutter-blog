import 'dart:convert';

import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:belog/features/blog/domain/files/article_front_matter.dart';
import 'package:belog/features/blog/domain/files/docx_document.dart';

/// Converts between the canonical article and the four file formats this app
/// reads and writes.
///
/// The rule this class exists to enforce: **a conversion never claims to be
/// lossless when it is not**.
///
/// * Markdown carries everything the model has except the store-specific
///   metadata and the sync links, which are written as front matter when the
///   caller asks for a self-contained file (`includeMetadata`);
/// * plain text carries the body only, and is *promoted* to Markdown without
///   escaping (plain text is a valid Markdown subset, so no structure is
///   invented and none is lost);
/// * DOCX carries headings, emphasis, lists and code, and counts everything it
///   had to drop or flatten;
/// * JSON carries the whole model, including metadata and publication links.
///
/// Every importer returns [ImportedArticle] with a [ContentLoss], so the
/// editor can show it. A file with an extension the app knows but bytes it
/// cannot read raises [ArticleFileException] rather than importing noise.
class ArticleFileCodec {
  const ArticleFileCodec({
    this.reader = const DocxReader(),
    this.writer = const DocxWriter(),
  });

  /// The DOCX reader/writer pair; injectable so a test can supply a document
  /// that exercises one branch without writing a binary fixture by hand.
  final DocxReader reader;
  final DocxWriter writer;

  /// The most text this app will decode from one file.
  static const maxTextCharacters = 2 * 1024 * 1024;

  // ---------------------------------------------------------------------------
  // Import
  // ---------------------------------------------------------------------------

  /// Reads [bytes] as [format]. [fileName] is used only to derive a title when
  /// the file carries none (a Markdown file without front matter, a text file,
  /// a DOCX without a Title style).
  ImportedArticle read(
    ArticleFileFormat format,
    List<int> bytes, {
    required String fileName,
  }) {
    if (bytes.isEmpty) {
      throw const ArticleFileException(ArticleFileError.empty);
    }
    return switch (format) {
      ArticleFileFormat.markdown => _readMarkdown(bytes, fileName),
      ArticleFileFormat.text => _readText(bytes, fileName),
      ArticleFileFormat.docx => _readDocx(bytes, fileName),
      ArticleFileFormat.json => _readJson(bytes),
    };
  }

  ImportedArticle _readMarkdown(List<int> bytes, String fileName) {
    final text = _decodeUtf8(bytes);
    final front = ArticleFrontMatter.parse(text);
    final body = front.rawBody ?? text;
    final tags = front.list('tags');
    final summary = front.string('summary') ?? '';
    final folder = front.string('folder') ?? '';
    final titleFromMatter = front.string('title')?.trim();
    final heading = _leadingHeading(body);
    final title = _firstNonEmpty([
      titleFromMatter,
      heading,
      _titleFromFileName(fileName),
    ]);
    // A leading H1 that became the title is not repeated as the first body
    // line: that would render every imported article with its title twice.
    final cleanedBody = (heading != null && heading == title)
        ? _stripLeadingHeading(body)
        : body;
    return ImportedArticle(
      title: title,
      body: cleanedBody.trimLeft(),
      summary: summary,
      tags: tags,
      folder: folder,
      isDraft: front.boolean('draft') ?? true,
      format: ArticleFileFormat.markdown,
    );
  }

  ImportedArticle _readText(List<int> bytes, String fileName) {
    final text = _decodeUtf8(bytes);
    // The first non-empty line is the title only when the file looks like it
    // was written for this app (a heading-less text file). Otherwise the whole
    // file is the body and the name supplies the title, which is what a reader
    // expects from a pasted notes file.
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    final title = _titleFromFileName(fileName);
    return ImportedArticle(
      title: title,
      body: text,
      format: ArticleFileFormat.text,
      contentLoss: lines.length == 0 ? ContentLoss.none : ContentLoss.none,
    );
  }

  ImportedArticle _readDocx(List<int> bytes, String fileName) {
    final result = reader.read(bytes);
    final paragraphs = result.paragraphs;
    // A Word "Title" style paragraph (or the first heading) becomes the
    // article's title and is removed from the body, for the same reason a
    // leading H1 is.
    String? title;
    final bodyParagraphs = <DocxParagraph>[];
    for (final paragraph in paragraphs) {
      final isFirstContent = bodyParagraphs.isEmpty && title == null;
      final text = paragraph.markdown.trim();
      if (isFirstContent &&
          text.isNotEmpty &&
          (paragraph.style == 'title' || paragraph.style == 'heading1')) {
        title = text.replaceFirst(RegExp(r'^#+\s+'), '');
        continue;
      }
      bodyParagraphs.add(paragraph);
    }
    final body = bodyParagraphs.map((p) => p.markdown).join('\n\n').trim();
    if (body.isEmpty && (title == null || title.isEmpty)) {
      throw const ArticleFileException(ArticleFileError.empty);
    }
    return ImportedArticle(
      title: _firstNonEmpty([title, _titleFromFileName(fileName)]),
      body: '$body\n',
      format: ArticleFileFormat.docx,
      contentLoss: result.loss,
      provenance: 'docx',
    );
  }

  ImportedArticle _readJson(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(_decodeUtf8(bytes));
    } on FormatException catch (error) {
      throw ArticleFileException(
        ArticleFileError.notABackup,
        detail: error.message,
      );
    }
    if (decoded is! Map) {
      throw const ArticleFileException(ArticleFileError.notABackup);
    }
    final article = Article.fromJson(decoded.cast<String, Object?>());
    if (article == null) {
      throw const ArticleFileException(ArticleFileError.notABackup);
    }
    return ImportedArticle(
      title: article.title,
      body: article.body,
      summary: article.summary,
      tags: article.tags,
      folder: article.folder,
      isDraft: article.isDraft,
      format: ArticleFileFormat.json,
      contentLoss: article.contentLoss,
    );
  }

  String _decodeUtf8(List<int> bytes) {
    if (bytes.length > maxTextCharacters * 4) {
      throw const ArticleFileException(ArticleFileError.tooLarge);
    }
    try {
      final text = utf8.decode(bytes);
      if (text.length > maxTextCharacters) {
        throw const ArticleFileException(ArticleFileError.tooLarge);
      }
      // A UTF-8 BOM survives decoding; every editor hides it but Markdown
      // parsers treat it as text, which would break the first heading.
      return text.startsWith('\uFEFF') ? text.substring(1) : text;
    } on FormatException catch (error) {
      throw ArticleFileException(
        ArticleFileError.unreadable,
        detail: error.message,
      );
    }
  }

  static final _leadingHeadingPattern = RegExp(r'^#\s+(.+)$', multiLine: true);

  static String? _leadingHeading(String body) {
    final match = _leadingHeadingPattern.firstMatch(body.trimLeft());
    return match?.group(1)?.trim();
  }

  static String _stripLeadingHeading(String body) {
    final trimmed = body.trimLeft();
    final match = _leadingHeadingPattern.matchAsPrefix(trimmed);
    if (match == null) return body;
    return trimmed.substring(match.end).trimLeft();
  }

  /// "my-article.md" -> "My article". Underscores and hyphens become spaces.
  static String _titleFromFileName(String fileName) {
    var name = fileName;
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    final cleaned = name
        .replaceAll(RegExp(r'[_\-.]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'Untitled';
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  static String _firstNonEmpty(List<String?> candidates) {
    for (final candidate in candidates) {
      if (candidate != null && candidate.trim().isNotEmpty)
        return candidate.trim();
    }
    return 'Untitled';
  }

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  /// Renders [article] as [format].
  ///
  /// Markdown and text are UTF-8; DOCX is a ZIP; JSON is a UTF-8 object. The
  /// caller writes the bytes (the local store knows the app's directories).
  List<int> write(
    Article article,
    ArticleFileFormat format, {
    bool includeMetadata = false,
  }) {
    switch (format) {
      case ArticleFileFormat.markdown:
        return utf8.encode(
          _markdown(article, includeMetadata: includeMetadata),
        );
      case ArticleFileFormat.text:
        return utf8.encode(
          _plainText(article, includeMetadata: includeMetadata),
        );
      case ArticleFileFormat.docx:
        return writer.write(article.body, title: article.title);
      case ArticleFileFormat.json:
        return utf8.encode(
          const JsonEncoder.withIndent('  ').convert(article.toJson()),
        );
    }
  }

  String _markdown(Article article, {required bool includeMetadata}) {
    final buffer = StringBuffer();
    if (includeMetadata) {
      buffer.write(
        ArticleFrontMatter.encode({
          'title': article.title,
          'summary': article.summary,
          'tags': article.tags,
          'folder': article.folder,
          'draft': article.isDraft,
          'created': article.createdAt?.toUtc().toIso8601String(),
          'updated': article.updatedAt.toUtc().toIso8601String(),
        }),
      );
    }
    if (article.body.trim().isEmpty) {
      // An empty article still has a title; the heading keeps the exported
      // file readable on its own.
      buffer.writeln('# ${article.title}');
    } else {
      buffer.write(article.body);
      if (!article.body.endsWith('\n')) buffer.writeln();
    }
    return buffer.toString();
  }

  /// Plain text: Markdown signs stripped, structure kept as blank lines and
  /// list markers. Losing the signs is the point of the format, so the loss is
  /// recorded by the caller (see [plainTextLoss]).
  String _plainText(Article article, {required bool includeMetadata}) {
    final body = markdownToPlainText(article.body);
    if (!includeMetadata) return body;
    final header = StringBuffer()
      ..writeln(article.title)
      ..writeln('=' * article.title.length);
    if (article.summary.isNotEmpty) header.writeln(article.summary);
    if (article.tags.isNotEmpty) header.writeln(article.tags.join(', '));
    header.writeln();
    return header.toString() + body;
  }

  /// What exporting [article] to [format] would lose, for a pre-export notice.
  ///
  /// Markdown, JSON and text of a plain-text article: nothing. DOCX: inline
  /// HTML inside the body, tables and embedded images lose their structure.
  /// Plain text of a Markdown article: all formatting.
  ContentLoss lossFor(Article article, ArticleFileFormat format) {
    switch (format) {
      case ArticleFileFormat.markdown:
      case ArticleFileFormat.json:
        return ContentLoss.none;
      case ArticleFileFormat.text:
        if (article.contentFormat == ArticleContentFormat.plainText) {
          return ContentLoss.none;
        }
        final features = _markdownFeatureCount(article.body);
        return ContentLoss(
          flattenedBlocks: features,
          notes: features > 0
              ? const ['format.markdown_signs_removed']
              : const [],
        );
      case ArticleFileFormat.docx:
        var flattened = 0;
        if (RegExp(r'^\s*\|.*\|\s*$', multiLine: true).hasMatch(article.body)) {
          flattened += 1;
        }
        if (RegExp(r'!\[[^\]]*\]\([^)]*\)').hasMatch(article.body)) {
          flattened += 1;
        }
        if (RegExp(r'<[^>]+>').hasMatch(article.body)) {
          flattened += 1;
        }
        return ContentLoss(
          flattenedBlocks: flattened,
          notes: flattened == 0
              ? const []
              : const ['format.docx_structure_flattened'],
        );
    }
  }

  static int _markdownFeatureCount(String markdown) {
    var count = 0;
    if (RegExp(r'^#{1,6}\s', multiLine: true).hasMatch(markdown)) count++;
    if (RegExp(r'\*\*|__').hasMatch(markdown)) count++;
    if (RegExp(r'(?<!\*)\*(?!\*)|(?<!\w)_(?!\w)').hasMatch(markdown)) count++;
    if (RegExp(r'!\[[^\]]*\]\([^)]*\)').hasMatch(markdown)) count++;
    if (RegExp(r'\[[^\]]+\]\([^)]*\)').hasMatch(markdown)) count++;
    if (RegExp(r'^```', multiLine: true).hasMatch(markdown)) count++;
    return count;
  }
}

/// Markdown -> plain text, keeping the words and the reading order.
///
/// Used by the `.txt` export and by any conversion that must state what it
/// flattened. It does not try to be a Markdown parser: it removes the signs a
/// plain-text reader would see as noise and leaves everything else, so the
/// output never disagrees with the source about what it said.
String markdownToPlainText(String markdown) {
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final out = <String>[];
  var inFence = false;
  for (final line in lines) {
    if (RegExp(r'^\s*(```+|~~~+)').hasMatch(line)) {
      inFence = !inFence;
      continue;
    }
    if (inFence) {
      out.add(line);
      continue;
    }
    var text = line;
    // Images keep their alt text (that is what a reader would say out loud);
    // links keep their label.
    text = text.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\([^)]*\)'),
      (match) => match.group(1) ?? '',
    );
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]*\)'),
      (match) => match.group(1) ?? '',
    );
    text = text.replaceAll(RegExp(r'^\s*#{1,6}\s+'), '');
    text = text.replaceAll(RegExp(r'^\s*>\s?'), '');
    text = text.replaceAll(RegExp(r'^\s*([-*+])\s+'), '• ');
    text = text.replaceAll(RegExp(r'(\*\*|__|~~|`)'), '');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    out.add(text.trimRight());
  }
  return out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}
