import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/domain/local_article.dart';

/// Reading-speed assumptions used to estimate reading time for mixed CJK and
/// Latin literary prose.
class ReadingSpeedProfile {
  const ReadingSpeedProfile({
    this.cjkCharsPerMinute = 420,
    this.latinWordsPerMinute = 220,
  }) : assert(cjkCharsPerMinute > 0),
       assert(latinWordsPerMinute > 0);

  /// Serious literary Chinese reading speed (characters per minute).
  final int cjkCharsPerMinute;

  /// Serious literary Latin-script reading speed (words per minute).
  final int latinWordsPerMinute;

  static const standard = ReadingSpeedProfile();
}

/// Quantitative composition metrics for a Markdown article.
class DocumentStats {
  const DocumentStats({
    required this.cjkCharacters,
    required this.latinWords,
    required this.charactersWithSpaces,
    required this.charactersWithoutSpaces,
    required this.lineCount,
    required this.paragraphCount,
    required this.headingCount,
    required this.codeBlockCount,
    required this.quoteBlockCount,
    required this.listItemCount,
    required this.imageCount,
    required this.linkCount,
    required this.estimatedReadingMinutes,
  });

  final int cjkCharacters;
  final int latinWords;
  final int charactersWithSpaces;
  final int charactersWithoutSpaces;
  final int lineCount;
  final int paragraphCount;
  final int headingCount;
  final int codeBlockCount;
  final int quoteBlockCount;
  final int listItemCount;
  final int imageCount;
  final int linkCount;

  /// Rounded up to at least 1 minute when any readable content exists, 0 when empty.
  final int estimatedReadingMinutes;

  /// Combined literary word count (CJK characters + Latin words).
  int get totalWordUnits => cjkCharacters + latinWords;

  bool get isEmpty => totalWordUnits == 0 && imageCount == 0;
}

/// A single heading extracted from a Markdown document.
class DocumentOutlineNode {
  const DocumentOutlineNode({
    required this.level,
    required this.title,
    required this.slug,
    required this.lineNumber,
    required this.characterOffset,
    this.children = const [],
  });

  /// Heading level in the range `1..6`.
  final int level;
  final String title;

  /// Unique anchor slug within the document (duplicates get `-2`, `-3`, ...).
  final String slug;

  /// 1-based line number in the source Markdown.
  final int lineNumber;

  /// 0-based UTF-16 code unit offset in the source Markdown.
  final int characterOffset;

  final List<DocumentOutlineNode> children;
}

/// Both flat and nested representations of a document's heading outline.
class DocumentOutline {
  const DocumentOutline({required this.flat, required this.roots});

  final List<DocumentOutlineNode> flat;
  final List<DocumentOutlineNode> roots;

  bool get isEmpty => flat.isEmpty;
}

/// Severity of a publishing readiness diagnostic.
enum ReadinessSeverity { error, warning, info }

/// Machine-readable diagnostic code for [DocumentReadinessIssue].
enum ReadinessIssueCode {
  missingTitle,
  emptyBody,
  summaryTooLong,
  unclosedCodeFence,
  skippedHeadingLevel,
  unsafeOrMalformedUrl,
  oversizedBlock,
  missingImageAltText,
  emptyLinkDestination,
  duplicateHeadingTitle,
}

/// A single structural or publishing-readiness finding on an article.
class DocumentReadinessIssue {
  const DocumentReadinessIssue({
    required this.code,
    required this.severity,
    required this.detail,
    this.lineNumber,
  });

  final ReadinessIssueCode code;
  final ReadinessSeverity severity;
  final String detail;
  final int? lineNumber;
}

/// Aggregate result of auditing a [LocalArticle] before publishing or export.
class DocumentReadinessReport {
  const DocumentReadinessReport({required this.issues});

  final List<DocumentReadinessIssue> issues;

  int get errorCount =>
      issues.where((i) => i.severity == ReadinessSeverity.error).length;
  int get warningCount =>
      issues.where((i) => i.severity == ReadinessSeverity.warning).length;
  int get infoCount =>
      issues.where((i) => i.severity == ReadinessSeverity.info).length;

  /// True only when there are zero [ReadinessSeverity.error] findings.
  bool get isPublishReady => errorCount == 0;
}

/// Combined analysis bundle for a single [LocalArticle].
class LocalDocumentAnalysis {
  const LocalDocumentAnalysis({
    required this.stats,
    required this.outline,
    required this.readiness,
  });

  final DocumentStats stats;
  final DocumentOutline outline;
  final DocumentReadinessReport readiness;
}

/// Pure-Dart analyzer for bilingual literary Markdown documents.
///
/// Extracts accurate CJK/Latin word counts, hierarchical outlines, and
/// publishing readiness diagnostics aligned with [AppLimits].
abstract final class LocalDocumentAnalyzer {
  static final RegExp _headingPattern = RegExp(r'^(#{1,6})\s+(.+?)\s*#*$');
  static final RegExp _fencePattern = RegExp(r'^(`{3,}|~{3,})');
  static final RegExp _unorderedListPattern = RegExp(r'^\s*[-*+]\s+');
  static final RegExp _orderedListPattern = RegExp(r'^\s*\d+\.\s+');
  static final RegExp _quotePattern = RegExp(r'^\s*>\s?');
  static final RegExp _imagePattern = RegExp(r'!\[([^\]]*)\]\(([^)]*)\)');
  static final RegExp _linkPattern = RegExp(r'(?<!!)\[([^\]]+)\]\(([^)]*)\)');
  static final RegExp _latinWordPattern = RegExp(
    r"[A-Za-z0-9]+(?:['’-][A-Za-z0-9]+)*",
  );
  static final RegExp _cjkCharPattern = RegExp(
    r'[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF\u3040-\u30FF\uAC00-\uD7AF]',
  );

  static LocalDocumentAnalysis analyzeArticle(
    LocalArticle article, {
    ReadingSpeedProfile readingSpeed = ReadingSpeedProfile.standard,
  }) {
    final stats = computeStats(article.body, readingSpeed: readingSpeed);
    final outline = extractOutline(article.body);
    final readiness = checkReadiness(article, outline: outline);
    return LocalDocumentAnalysis(
      stats: stats,
      outline: outline,
      readiness: readiness,
    );
  }

  static DocumentStats computeStats(
    String markdown, {
    ReadingSpeedProfile readingSpeed = ReadingSpeedProfile.standard,
  }) {
    if (markdown.isEmpty) {
      return const DocumentStats(
        cjkCharacters: 0,
        latinWords: 0,
        charactersWithSpaces: 0,
        charactersWithoutSpaces: 0,
        lineCount: 0,
        paragraphCount: 0,
        headingCount: 0,
        codeBlockCount: 0,
        quoteBlockCount: 0,
        listItemCount: 0,
        imageCount: 0,
        linkCount: 0,
        estimatedReadingMinutes: 0,
      );
    }

    final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');

    var inFence = false;
    String? fenceMarker;
    var codeBlockCount = 0;
    var headingCount = 0;
    var quoteBlockCount = 0;
    var inQuote = false;
    var listItemCount = 0;
    var paragraphCount = 0;
    var inParagraph = false;
    var imageCount = 0;
    var linkCount = 0;

    final readableBuffer = StringBuffer();

    for (final line in lines) {
      final trimmed = line.trim();
      final fenceMatch = _fencePattern.firstMatch(trimmed);
      if (fenceMatch != null) {
        final marker = fenceMatch.group(1)!;
        if (!inFence) {
          inFence = true;
          fenceMarker = marker[0];
          codeBlockCount++;
          inParagraph = false;
          inQuote = false;
        } else if (fenceMarker == marker[0] && trimmed == marker) {
          inFence = false;
          fenceMarker = null;
        }
        continue;
      }

      if (inFence) {
        readableBuffer.writeln(line);
        continue;
      }

      if (trimmed.isEmpty) {
        inParagraph = false;
        inQuote = false;
        continue;
      }

      imageCount += _imagePattern.allMatches(line).length;
      linkCount += _linkPattern.allMatches(line).length;

      final headingMatch = _headingPattern.firstMatch(trimmed);
      if (headingMatch != null) {
        headingCount++;
        inParagraph = false;
        inQuote = false;
        readableBuffer.writeln(headingMatch.group(2)!);
        continue;
      }

      if (_quotePattern.hasMatch(line)) {
        if (!inQuote) {
          quoteBlockCount++;
          inQuote = true;
        }
        inParagraph = false;
        readableBuffer.writeln(line.replaceFirst(_quotePattern, ''));
        continue;
      }
      inQuote = false;

      if (_unorderedListPattern.hasMatch(line) ||
          _orderedListPattern.hasMatch(line)) {
        listItemCount++;
        inParagraph = false;
        final cleaned = line
            .replaceFirst(_unorderedListPattern, '')
            .replaceFirst(_orderedListPattern, '');
        readableBuffer.writeln(cleaned);
        continue;
      }

      if (!inParagraph) {
        paragraphCount++;
        inParagraph = true;
      }
      readableBuffer.writeln(line);
    }

    final plainText = _stripInlineMarkdown(readableBuffer.toString());
    final cjkCount = _cjkCharPattern.allMatches(plainText).length;
    final latinCount = _latinWordPattern
        .allMatches(plainText.replaceAll(_cjkCharPattern, ' '))
        .length;

    final charsWithSpaces = normalized.length;
    final charsWithoutSpaces = normalized.replaceAll(RegExp(r'\s+'), '').length;

    final rawMinutes =
        (cjkCount / readingSpeed.cjkCharsPerMinute) +
        (latinCount / readingSpeed.latinWordsPerMinute);
    final estimatedMinutes = (cjkCount == 0 && latinCount == 0)
        ? 0
        : (rawMinutes <= 1.0 ? 1 : rawMinutes.ceil());

    return DocumentStats(
      cjkCharacters: cjkCount,
      latinWords: latinCount,
      charactersWithSpaces: charsWithSpaces,
      charactersWithoutSpaces: charsWithoutSpaces,
      lineCount: lines.length,
      paragraphCount: paragraphCount,
      headingCount: headingCount,
      codeBlockCount: codeBlockCount,
      quoteBlockCount: quoteBlockCount,
      listItemCount: listItemCount,
      imageCount: imageCount,
      linkCount: linkCount,
      estimatedReadingMinutes: estimatedMinutes,
    );
  }

  static DocumentOutline extractOutline(String markdown) {
    if (markdown.isEmpty) {
      return const DocumentOutline(flat: [], roots: []);
    }

    final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');

    final flat = <DocumentOutlineNode>[];
    final slugCounts = <String, int>{};

    var inFence = false;
    String? fenceChar;
    var offset = 0;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = line.trim();
      final fenceMatch = _fencePattern.firstMatch(trimmed);
      if (fenceMatch != null) {
        final marker = fenceMatch.group(1)!;
        if (!inFence) {
          inFence = true;
          fenceChar = marker[0];
        } else if (fenceChar == marker[0] && trimmed == marker) {
          inFence = false;
          fenceChar = null;
        }
        offset += line.length + 1;
        continue;
      }

      if (!inFence) {
        final headingMatch = _headingPattern.firstMatch(trimmed);
        if (headingMatch != null) {
          final level = headingMatch.group(1)!.length;
          final rawTitle = _stripInlineMarkdown(headingMatch.group(2)!).trim();
          final baseSlug = _slugify(rawTitle);
          final seen = (slugCounts[baseSlug] ?? 0) + 1;
          slugCounts[baseSlug] = seen;
          final uniqueSlug = seen == 1 ? baseSlug : '$baseSlug-$seen';

          flat.add(
            DocumentOutlineNode(
              level: level,
              title: rawTitle,
              slug: uniqueSlug,
              lineNumber: i + 1,
              characterOffset: offset,
            ),
          );
        }
      }

      offset += line.length + 1;
    }

    final roots = _nestOutline(flat);
    return DocumentOutline(
      flat: List.unmodifiable(flat),
      roots: List.unmodifiable(roots),
    );
  }

  static DocumentReadinessReport checkReadiness(
    LocalArticle article, {
    DocumentOutline? outline,
  }) {
    final issues = <DocumentReadinessIssue>[];

    if (article.title.trim().isEmpty) {
      issues.add(
        const DocumentReadinessIssue(
          code: ReadinessIssueCode.missingTitle,
          severity: ReadinessSeverity.error,
          detail: 'Article title is empty.',
        ),
      );
    }

    if (article.body.trim().isEmpty) {
      issues.add(
        const DocumentReadinessIssue(
          code: ReadinessIssueCode.emptyBody,
          severity: ReadinessSeverity.error,
          detail: 'Article body is empty.',
        ),
      );
    }

    if (article.summary.length > AppLimits.articleSummaryMaxLength) {
      issues.add(
        DocumentReadinessIssue(
          code: ReadinessIssueCode.summaryTooLong,
          severity: ReadinessSeverity.error,
          detail:
              'Summary has ${article.summary.length} characters, exceeding '
              'the ${AppLimits.articleSummaryMaxLength} character limit.',
        ),
      );
    }

    final normalized = article.body
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = normalized.split('\n');

    var inFence = false;
    String? fenceChar;
    int? fenceStartLine;

    final currentBlock = StringBuffer();
    var currentBlockStartLine = 1;

    void flushBlock() {
      final text = currentBlock.toString();
      if (text.length > AppLimits.articleBlockMaxTextLength) {
        issues.add(
          DocumentReadinessIssue(
            code: ReadinessIssueCode.oversizedBlock,
            severity: ReadinessSeverity.error,
            lineNumber: currentBlockStartLine,
            detail:
                'Block starting at line $currentBlockStartLine has '
                '${text.length} characters, exceeding '
                '${AppLimits.articleBlockMaxTextLength}.',
          ),
        );
      }
      currentBlock.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lineNumber = i + 1;
      final trimmed = line.trim();

      final fenceMatch = _fencePattern.firstMatch(trimmed);
      if (fenceMatch != null) {
        final marker = fenceMatch.group(1)!;
        if (!inFence) {
          flushBlock();
          inFence = true;
          fenceChar = marker[0];
          fenceStartLine = lineNumber;
          currentBlockStartLine = lineNumber;
        } else if (fenceChar == marker[0] && trimmed == marker) {
          flushBlock();
          inFence = false;
          fenceChar = null;
          fenceStartLine = null;
        }
        continue;
      }

      if (inFence) {
        currentBlock.writeln(line);
        continue;
      }

      if (trimmed.isEmpty) {
        flushBlock();
        currentBlockStartLine = lineNumber + 1;
        continue;
      }

      if (currentBlock.isEmpty) {
        currentBlockStartLine = lineNumber;
      }
      currentBlock.writeln(line);

      for (final img in _imagePattern.allMatches(line)) {
        final alt = (img.group(1) ?? '').trim();
        final dest = _extractUrlTarget(img.group(2) ?? '');
        if (alt.isEmpty) {
          issues.add(
            DocumentReadinessIssue(
              code: ReadinessIssueCode.missingImageAltText,
              severity: ReadinessSeverity.info,
              lineNumber: lineNumber,
              detail: 'Image at line $lineNumber is missing alt text.',
            ),
          );
        }
        if (dest.isEmpty) {
          issues.add(
            DocumentReadinessIssue(
              code: ReadinessIssueCode.emptyLinkDestination,
              severity: ReadinessSeverity.warning,
              lineNumber: lineNumber,
              detail: 'Image at line $lineNumber has an empty URL.',
            ),
          );
        } else if (!_isSafeDestination(dest)) {
          issues.add(
            DocumentReadinessIssue(
              code: ReadinessIssueCode.unsafeOrMalformedUrl,
              severity: ReadinessSeverity.warning,
              lineNumber: lineNumber,
              detail: 'Image URL "$dest" at line $lineNumber is not safe.',
            ),
          );
        }
      }

      for (final link in _linkPattern.allMatches(line)) {
        final dest = _extractUrlTarget(link.group(2) ?? '');
        if (dest.isEmpty) {
          issues.add(
            DocumentReadinessIssue(
              code: ReadinessIssueCode.emptyLinkDestination,
              severity: ReadinessSeverity.warning,
              lineNumber: lineNumber,
              detail: 'Link at line $lineNumber has an empty destination.',
            ),
          );
        } else if (!_isSafeDestination(dest)) {
          issues.add(
            DocumentReadinessIssue(
              code: ReadinessIssueCode.unsafeOrMalformedUrl,
              severity: ReadinessSeverity.warning,
              lineNumber: lineNumber,
              detail: 'Link URL "$dest" at line $lineNumber is not safe.',
            ),
          );
        }
      }
    }

    flushBlock();

    if (inFence) {
      issues.add(
        DocumentReadinessIssue(
          code: ReadinessIssueCode.unclosedCodeFence,
          severity: ReadinessSeverity.error,
          lineNumber: fenceStartLine,
          detail: 'Code fence opened at line $fenceStartLine is never closed.',
        ),
      );
    }

    final resolvedOutline = outline ?? extractOutline(article.body);
    var previousLevel = 0;
    final seenTitles = <String>{};
    for (final node in resolvedOutline.flat) {
      if (previousLevel > 0 && node.level > previousLevel + 1) {
        issues.add(
          DocumentReadinessIssue(
            code: ReadinessIssueCode.skippedHeadingLevel,
            severity: ReadinessSeverity.warning,
            lineNumber: node.lineNumber,
            detail:
                'Heading "${node.title}" jumps from H$previousLevel to '
                'H${node.level}.',
          ),
        );
      }
      previousLevel = node.level;

      final lowered = node.title.toLowerCase();
      if (!seenTitles.add(lowered)) {
        issues.add(
          DocumentReadinessIssue(
            code: ReadinessIssueCode.duplicateHeadingTitle,
            severity: ReadinessSeverity.info,
            lineNumber: node.lineNumber,
            detail:
                'Duplicate heading "${node.title}" at line ${node.lineNumber}.',
          ),
        );
      }
    }

    return DocumentReadinessReport(issues: List.unmodifiable(issues));
  }

  static String _stripInlineMarkdown(String input) {
    var result = input;
    result = result.replaceAllMapped(_imagePattern, (m) => m.group(1) ?? '');
    result = result.replaceAllMapped(_linkPattern, (m) => m.group(1) ?? '');
    result = result.replaceAll(RegExp(r'[*_~`#]'), '');
    result = result.replaceAll(RegExp(r'</?u>'), '');
    return result;
  }

  static String _extractUrlTarget(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final spaceIndex = trimmed.indexOf(RegExp(r'\s'));
    final url = spaceIndex == -1 ? trimmed : trimmed.substring(0, spaceIndex);
    if (url.startsWith('<') && url.endsWith('>') && url.length >= 2) {
      return url.substring(1, url.length - 1).trim();
    }
    return url;
  }

  static bool _isSafeDestination(String destination) {
    if (destination.startsWith('#') || destination.startsWith('/')) {
      return true;
    }
    final uri = Uri.tryParse(destination);
    if (uri == null) return false;
    if (!uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https' && scheme != 'mailto') {
      return false;
    }
    if (uri.userInfo.isNotEmpty) return false;
    if ((scheme == 'http' || scheme == 'https') && uri.host.isEmpty) {
      return false;
    }
    return true;
  }

  static String _slugify(String title) {
    final lower = title.toLowerCase().trim();
    final buffer = StringBuffer();
    var lastWasDash = false;
    for (final rune in lower.runes) {
      final char = String.fromCharCode(rune);
      final isAsciiAlphaNum =
          (rune >= 0x30 && rune <= 0x39) || (rune >= 0x61 && rune <= 0x7A);
      final isCjk = _cjkCharPattern.hasMatch(char);
      if (isAsciiAlphaNum || isCjk) {
        buffer.write(char);
        lastWasDash = false;
      } else if (!lastWasDash && buffer.isNotEmpty) {
        buffer.write('-');
        lastWasDash = true;
      }
    }
    var slug = buffer.toString();
    while (slug.endsWith('-')) {
      slug = slug.substring(0, slug.length - 1);
    }
    return slug.isEmpty ? 'section' : slug;
  }

  static List<DocumentOutlineNode> _nestOutline(
    List<DocumentOutlineNode> flat,
  ) {
    if (flat.isEmpty) return const [];
    final stack = <_MutableOutlineNode>[];
    final roots = <_MutableOutlineNode>[];

    for (final node in flat) {
      final mutable = _MutableOutlineNode(node);
      while (stack.isNotEmpty && stack.last.source.level >= node.level) {
        stack.removeLast();
      }
      if (stack.isEmpty) {
        roots.add(mutable);
      } else {
        stack.last.children.add(mutable);
      }
      stack.add(mutable);
    }

    return roots.map((r) => r.freeze()).toList(growable: false);
  }
}

class _MutableOutlineNode {
  _MutableOutlineNode(this.source);

  final DocumentOutlineNode source;
  final List<_MutableOutlineNode> children = [];

  DocumentOutlineNode freeze() => DocumentOutlineNode(
    level: source.level,
    title: source.title,
    slug: source.slug,
    lineNumber: source.lineNumber,
    characterOffset: source.characterOffset,
    children: List.unmodifiable(children.map((c) => c.freeze())),
  );
}
