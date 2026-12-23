import 'package:flutter/foundation.dart';

/// Severity of a Markdown lint diagnostic.
enum MarkdownLintSeverity { info, warning, error }

/// Rule identifier for [LocalMarkdownLinter].
enum MarkdownLintRule {
  cjkLatinSpacing,
  headingSpacing,
  trailingWhitespace,
  consecutiveBlankLines,
  listMarkerConsistency,
  brokenReferenceLink,
  unusedReferenceDefinition,
  duplicateFootnote,
  unresolvedFootnote,
  unsafeLinkScheme,
  emptyLinkTarget,
  unbalancedFence,
}

/// A single diagnostic emitted by [LocalMarkdownLinter].
@immutable
class MarkdownLintIssue {
  const MarkdownLintIssue({
    required this.rule,
    required this.severity,
    required this.lineNumber,
    required this.message,
    this.column = 1,
    this.excerpt = '',
    this.isAutoFixable = false,
  });

  final MarkdownLintRule rule;
  final MarkdownLintSeverity severity;

  /// 1-based line number in the input document.
  final int lineNumber;

  /// 1-based column offset in the input line.
  final int column;

  final String message;
  final String excerpt;
  final bool isAutoFixable;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MarkdownLintIssue &&
          other.rule == rule &&
          other.severity == severity &&
          other.lineNumber == lineNumber &&
          other.column == column &&
          other.message == message &&
          other.excerpt == excerpt &&
          other.isAutoFixable == isAutoFixable;

  @override
  int get hashCode => Object.hash(
    rule,
    severity,
    lineNumber,
    column,
    message,
    excerpt,
    isAutoFixable,
  );
}

/// Configuration for [LocalMarkdownLinter].
@immutable
class MarkdownLintOptions {
  const MarkdownLintOptions({
    this.normalizeCjkLatinSpacing = true,
    this.preferredListMarker = '-',
    this.maxConsecutiveBlankLines = 1,
    this.disallowUnsafeSchemes = true,
    this.trimTrailingWhitespace = true,
    this.ensureTrailingNewline = true,
  });

  /// Inserts a single space between CJK ideographs and adjacent Latin words or
  /// digits outside of code spans and fenced code blocks.
  final bool normalizeCjkLatinSpacing;

  /// Unordered list bullet marker (`-`, `*`, or `+`).
  final String preferredListMarker;

  /// Maximum consecutive empty lines permitted outside fenced code blocks.
  final int maxConsecutiveBlankLines;

  /// Flags non-allowlisted link schemes such as `javascript:` or `data:`.
  final bool disallowUnsafeSchemes;

  /// Trims trailing spaces/tabs on lines outside fenced code blocks.
  final bool trimTrailingWhitespace;

  /// Ensures non-empty documents end with a single `\n`.
  final bool ensureTrailingNewline;
}

/// Combined diagnostic and auto-formatted output of [LocalMarkdownLinter].
@immutable
class MarkdownLintReport {
  const MarkdownLintReport({
    required this.issues,
    required this.fixedMarkdown,
    required this.changedLineCount,
    required this.appliedFixCount,
  });

  final List<MarkdownLintIssue> issues;
  final String fixedMarkdown;
  final int changedLineCount;
  final int appliedFixCount;

  bool get hasErrors =>
      issues.any((i) => i.severity == MarkdownLintSeverity.error);

  bool get hasWarnings =>
      issues.any((i) => i.severity == MarkdownLintSeverity.warning);

  int get autoFixableCount => issues.where((i) => i.isAutoFixable).length;

  List<MarkdownLintIssue> issuesForRule(MarkdownLintRule rule) =>
      issues.where((i) => i.rule == rule).toList(growable: false);
}

/// Pure-Dart Markdown linter and typography normalizer tailored for bilingual
/// CJK + Latin literary manuscripts in the local library.
///
/// Design invariants:
/// - Never mutates content inside fenced code blocks (`` ``` `` or `~~~`) or
///   inline code spans (`` `code` ``).
/// - Produces deterministic, idempotent auto-fixes: running [lint] on
///   [MarkdownLintReport.fixedMarkdown] yields zero auto-fixable issues.
abstract final class LocalMarkdownLinter {
  static final RegExp _fencePattern = RegExp(r'^\s*(`{3,}|~{3,})');
  static final RegExp _atxMissingSpacePattern = RegExp(
    r'^(\s{0,3})(#{1,6})([^\s#].*)$',
  );
  static final RegExp _unorderedListPattern = RegExp(
    r'^(\s*)([-*+])(\s+)(.*)$',
  );
  static final RegExp _refDefPattern = RegExp(
    r'^\s{0,3}\[([^\^\]]+)\]:\s*(\S+)(?:\s+.*)?$',
  );
  static final RegExp _footnoteDefPattern = RegExp(
    r'^\s{0,3}\[\^([^\s\]]+)\]:\s*(.*)$',
  );
  static final RegExp _inlineLinkPattern = RegExp(r'!?\[([^\]]*)\]\(([^)]*)\)');
  static final RegExp _refLinkUsePattern = RegExp(
    r'!?\[([^\]]+)\]\[([^\]]*)\]',
  );
  static final RegExp _footnoteUsePattern = RegExp(r'\[\^([^\s\]]+)\]');
  static final RegExp _cjkThenLatin = RegExp(
    r'([\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u30FF\uAC00-\uD7AF])([A-Za-z0-9])',
  );
  static final RegExp _latinThenCjk = RegExp(
    r'([A-Za-z0-9])([\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u30FF\uAC00-\uD7AF])',
  );
  static final RegExp _schemePattern = RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*):');

  static const Set<String> _safeSchemes = {'http', 'https', 'mailto'};

  /// Analyzes [markdown] and produces diagnostics alongside a clean auto-fixed
  /// copy of the text.
  static MarkdownLintReport lint(
    String markdown, {
    MarkdownLintOptions options = const MarkdownLintOptions(),
  }) {
    if (markdown.isEmpty) {
      return const MarkdownLintReport(
        issues: <MarkdownLintIssue>[],
        fixedMarkdown: '',
        changedLineCount: 0,
        appliedFixCount: 0,
      );
    }

    final normalizedNewlines = markdown.replaceAll('\r\n', '\n');
    final hadTrailingNewline = normalizedNewlines.endsWith('\n');
    final rawLines = normalizedNewlines.split('\n');
    if (hadTrailingNewline && rawLines.isNotEmpty && rawLines.last.isEmpty) {
      rawLines.removeLast();
    }

    final issues = <MarkdownLintIssue>[];
    final outLines = <String>[];
    var changedLineCount = 0;
    var appliedFixCount = 0;

    final refDefinitions = <String, _DefinitionRecord>{};
    final refUsages = <String, List<_UsageRecord>>{};
    final footnoteDefinitions = <String, List<int>>{};
    final footnoteUsages = <String, List<int>>{};

    String? openFenceMarker;
    var openFenceLine = 0;
    var consecutiveBlankLines = 0;

    final preferredMarker = _sanitizeListMarker(options.preferredListMarker);

    for (var idx = 0; idx < rawLines.length; idx++) {
      final lineNumber = idx + 1;
      final originalLine = rawLines[idx];
      var workingLine = originalLine;

      final fenceMatch = _fencePattern.firstMatch(originalLine);
      if (fenceMatch != null) {
        final marker = fenceMatch.group(1)!;
        if (openFenceMarker == null) {
          openFenceMarker = marker;
          openFenceLine = lineNumber;
        } else if (marker[0] == openFenceMarker[0] &&
            marker.length >= openFenceMarker.length) {
          openFenceMarker = null;
          openFenceLine = 0;
        }
        consecutiveBlankLines = 0;
        outLines.add(workingLine);
        continue;
      }

      if (openFenceMarker != null) {
        outLines.add(workingLine);
        continue;
      }

      // Blank line collapsing.
      if (workingLine.trim().isEmpty) {
        if (options.trimTrailingWhitespace && workingLine.isNotEmpty) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.trailingWhitespace,
              severity: MarkdownLintSeverity.info,
              lineNumber: lineNumber,
              column: 1,
              message: 'Blank line contains trailing whitespace.',
              isAutoFixable: true,
            ),
          );
          workingLine = '';
          appliedFixCount++;
        }
        consecutiveBlankLines++;
        if (consecutiveBlankLines > options.maxConsecutiveBlankLines) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.consecutiveBlankLines,
              severity: MarkdownLintSeverity.info,
              lineNumber: lineNumber,
              message:
                  'More than ${options.maxConsecutiveBlankLines} consecutive blank lines.',
              isAutoFixable: true,
            ),
          );
          appliedFixCount++;
          changedLineCount++;
          continue;
        }
        if (workingLine != originalLine) {
          changedLineCount++;
        }
        outLines.add(workingLine);
        continue;
      }

      consecutiveBlankLines = 0;

      // 1. Trailing whitespace.
      if (options.trimTrailingWhitespace) {
        final trimmedRight = _trimTrailingSpacesAndTabs(workingLine);
        if (trimmedRight != workingLine) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.trailingWhitespace,
              severity: MarkdownLintSeverity.info,
              lineNumber: lineNumber,
              column: trimmedRight.length + 1,
              message: 'Line has trailing whitespace.',
              excerpt: workingLine,
              isAutoFixable: true,
            ),
          );
          workingLine = trimmedRight;
          appliedFixCount++;
        }
      }

      // 2. ATX heading missing space (`##Title` -> `## Title`).
      final headingMatch = _atxMissingSpacePattern.firstMatch(workingLine);
      if (headingMatch != null) {
        final indent = headingMatch.group(1)!;
        final hashes = headingMatch.group(2)!;
        final rest = headingMatch.group(3)!;
        issues.add(
          MarkdownLintIssue(
            rule: MarkdownLintRule.headingSpacing,
            severity: MarkdownLintSeverity.warning,
            lineNumber: lineNumber,
            column: indent.length + hashes.length + 1,
            message: 'ATX heading requires a space after "$hashes".',
            excerpt: workingLine,
            isAutoFixable: true,
          ),
        );
        workingLine = '$indent$hashes $rest';
        appliedFixCount++;
      }

      // 3. Unordered list marker normalization.
      final listMatch = _unorderedListPattern.firstMatch(workingLine);
      if (listMatch != null) {
        final indent = listMatch.group(1)!;
        final marker = listMatch.group(2)!;
        final gap = listMatch.group(3)!;
        final content = listMatch.group(4)!;
        if (marker != preferredMarker) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.listMarkerConsistency,
              severity: MarkdownLintSeverity.info,
              lineNumber: lineNumber,
              column: indent.length + 1,
              message:
                  'Unordered list uses "$marker" instead of preferred "$preferredMarker".',
              excerpt: workingLine,
              isAutoFixable: true,
            ),
          );
          workingLine = '$indent$preferredMarker$gap$content';
          appliedFixCount++;
        }
      }

      // 4. Reference definitions & footnote definitions.
      final footnoteDefMatch = _footnoteDefPattern.firstMatch(workingLine);
      if (footnoteDefMatch != null) {
        final id = footnoteDefMatch.group(1)!.toLowerCase();
        footnoteDefinitions.putIfAbsent(id, () => <int>[]).add(lineNumber);
      } else {
        final refDefMatch = _refDefPattern.firstMatch(workingLine);
        if (refDefMatch != null) {
          final key = refDefMatch.group(1)!.trim().toLowerCase();
          final target = _stripAngleBrackets(refDefMatch.group(2)!.trim());
          refDefinitions[key] = _DefinitionRecord(
            key: key,
            target: target,
            lineNumber: lineNumber,
          );
          _validateLinkTarget(
            target: target,
            lineNumber: lineNumber,
            column: workingLine.indexOf(target) + 1,
            excerpt: workingLine,
            options: options,
            issues: issues,
          );
        }
      }

      // 5. Inspect non-code segments for links, footnotes, and CJK-Latin spacing.
      final segments = _splitInlineCodeSpans(workingLine);
      final rebuilt = StringBuffer();
      var cjkSpacingFixedOnLine = false;
      var cursor = 0;

      for (final segment in segments) {
        if (segment.isCode) {
          rebuilt.write(segment.text);
          cursor += segment.text.length;
          continue;
        }

        final text = segment.text;

        // Validate inline links `[label](target)`.
        for (final match in _inlineLinkPattern.allMatches(text)) {
          final rawTarget = match.group(2)!.trim();
          final urlPart = _extractUrlFromInlineTarget(rawTarget);
          _validateLinkTarget(
            target: urlPart,
            lineNumber: lineNumber,
            column: cursor + match.start + 1,
            excerpt: match.group(0)!,
            options: options,
            issues: issues,
          );
        }

        // Track reference-style link usages `[text][ref]`.
        for (final match in _refLinkUsePattern.allMatches(text)) {
          final label = match.group(1)!.trim();
          final explicitRef = match.group(2)!.trim();
          final resolvedKey = (explicitRef.isEmpty ? label : explicitRef)
              .toLowerCase();
          refUsages
              .putIfAbsent(resolvedKey, () => <_UsageRecord>[])
              .add(
                _UsageRecord(
                  lineNumber: lineNumber,
                  column: cursor + match.start + 1,
                  excerpt: match.group(0)!,
                ),
              );
        }

        // Track footnote usages `[^id]` (skipping footnote definition prefix).
        for (final match in _footnoteUsePattern.allMatches(text)) {
          final isDefinitionPrefix =
              footnoteDefMatch != null && cursor + match.start <= 3;
          if (isDefinitionPrefix) continue;
          final id = match.group(1)!.toLowerCase();
          footnoteUsages.putIfAbsent(id, () => <int>[]).add(lineNumber);
        }

        // Normalize CJK <-> Latin spacing outside links/URLs and code.
        if (options.normalizeCjkLatinSpacing && footnoteDefMatch == null) {
          final spaced = _normalizeCjkLatinOutsideLinks(text);
          if (spaced != text) {
            cjkSpacingFixedOnLine = true;
          }
          rebuilt.write(spaced);
        } else {
          rebuilt.write(text);
        }

        cursor += text.length;
      }

      if (cjkSpacingFixedOnLine) {
        issues.add(
          MarkdownLintIssue(
            rule: MarkdownLintRule.cjkLatinSpacing,
            severity: MarkdownLintSeverity.info,
            lineNumber: lineNumber,
            message: 'Missing space between CJK ideographs and Latin/digits.',
            excerpt: workingLine,
            isAutoFixable: true,
          ),
        );
        workingLine = rebuilt.toString();
        appliedFixCount++;
      }

      if (workingLine != originalLine) {
        changedLineCount++;
      }
      outLines.add(workingLine);
    }

    // Check unbalanced fence.
    if (openFenceMarker != null) {
      issues.add(
        MarkdownLintIssue(
          rule: MarkdownLintRule.unbalancedFence,
          severity: MarkdownLintSeverity.error,
          lineNumber: openFenceLine,
          message:
              'Unclosed fenced code block starting with "$openFenceMarker".',
          isAutoFixable: false,
        ),
      );
    }

    // Cross-document checks: reference links.
    for (final entry in refUsages.entries) {
      if (!refDefinitions.containsKey(entry.key)) {
        for (final usage in entry.value) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.brokenReferenceLink,
              severity: MarkdownLintSeverity.error,
              lineNumber: usage.lineNumber,
              column: usage.column,
              message: 'Reference link "[${entry.key}]" has no definition.',
              excerpt: usage.excerpt,
              isAutoFixable: false,
            ),
          );
        }
      }
    }

    for (final entry in refDefinitions.entries) {
      if (!refUsages.containsKey(entry.key)) {
        issues.add(
          MarkdownLintIssue(
            rule: MarkdownLintRule.unusedReferenceDefinition,
            severity: MarkdownLintSeverity.warning,
            lineNumber: entry.value.lineNumber,
            message: 'Reference definition "[${entry.key}]" is never used.',
            isAutoFixable: false,
          ),
        );
      }
    }

    // Cross-document checks: footnotes.
    for (final entry in footnoteDefinitions.entries) {
      if (entry.value.length > 1) {
        for (final dupLine in entry.value.skip(1)) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.duplicateFootnote,
              severity: MarkdownLintSeverity.error,
              lineNumber: dupLine,
              message: 'Footnote "[^${entry.key}]" is defined more than once.',
              isAutoFixable: false,
            ),
          );
        }
      }
    }

    for (final entry in footnoteUsages.entries) {
      if (!footnoteDefinitions.containsKey(entry.key)) {
        for (final useLine in entry.value) {
          issues.add(
            MarkdownLintIssue(
              rule: MarkdownLintRule.unresolvedFootnote,
              severity: MarkdownLintSeverity.error,
              lineNumber: useLine,
              message:
                  'Footnote "[^${entry.key}]" is referenced without a definition.',
              isAutoFixable: false,
            ),
          );
        }
      }
    }

    // Trim trailing blank lines produced at EOF.
    while (outLines.isNotEmpty && outLines.last.isEmpty) {
      outLines.removeLast();
    }

    var fixed = outLines.join('\n');
    if (options.ensureTrailingNewline && fixed.isNotEmpty) {
      fixed = '$fixed\n';
    }

    issues.sort((a, b) {
      final lineCmp = a.lineNumber.compareTo(b.lineNumber);
      if (lineCmp != 0) return lineCmp;
      final colCmp = a.column.compareTo(b.column);
      if (colCmp != 0) return colCmp;
      return a.rule.index.compareTo(b.rule.index);
    });

    return MarkdownLintReport(
      issues: List<MarkdownLintIssue>.unmodifiable(issues),
      fixedMarkdown: fixed,
      changedLineCount: changedLineCount,
      appliedFixCount: appliedFixCount,
    );
  }

  /// Convenience helper that returns only the auto-formatted Markdown text.
  static String format(
    String markdown, {
    MarkdownLintOptions options = const MarkdownLintOptions(),
  }) => lint(markdown, options: options).fixedMarkdown;

  static String _sanitizeListMarker(String marker) {
    if (marker == '-' || marker == '*' || marker == '+') {
      return marker;
    }
    return '-';
  }

  static String _trimTrailingSpacesAndTabs(String line) {
    var end = line.length;
    while (end > 0 &&
        (line.codeUnitAt(end - 1) == 0x20 ||
            line.codeUnitAt(end - 1) == 0x09)) {
      end--;
    }
    return end == line.length ? line : line.substring(0, end);
  }

  static String _stripAngleBrackets(String value) {
    if (value.startsWith('<') && value.endsWith('>') && value.length >= 2) {
      return value.substring(1, value.length - 1).trim();
    }
    return value;
  }

  static String _extractUrlFromInlineTarget(String rawTarget) {
    if (rawTarget.isEmpty) return '';
    if (rawTarget.startsWith('<')) {
      final closeIdx = rawTarget.indexOf('>');
      if (closeIdx > 1) {
        return rawTarget.substring(1, closeIdx).trim();
      }
    }
    final firstSpace = rawTarget.indexOf(RegExp(r'\s'));
    return firstSpace == -1 ? rawTarget : rawTarget.substring(0, firstSpace);
  }

  static void _validateLinkTarget({
    required String target,
    required int lineNumber,
    required int column,
    required String excerpt,
    required MarkdownLintOptions options,
    required List<MarkdownLintIssue> issues,
  }) {
    if (target.isEmpty) {
      issues.add(
        MarkdownLintIssue(
          rule: MarkdownLintRule.emptyLinkTarget,
          severity: MarkdownLintSeverity.warning,
          lineNumber: lineNumber,
          column: column,
          message: 'Link or image has an empty target URL.',
          excerpt: excerpt,
          isAutoFixable: false,
        ),
      );
      return;
    }
    if (!options.disallowUnsafeSchemes) return;
    if (target.startsWith('#') || target.startsWith('/')) return;

    final schemeMatch = _schemePattern.firstMatch(target);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      if (!_safeSchemes.contains(scheme)) {
        issues.add(
          MarkdownLintIssue(
            rule: MarkdownLintRule.unsafeLinkScheme,
            severity: MarkdownLintSeverity.error,
            lineNumber: lineNumber,
            column: column,
            message: 'Disallowed link scheme "$scheme:".',
            excerpt: excerpt,
            isAutoFixable: false,
          ),
        );
      }
    }
  }

  static String _normalizeCjkLatinOutsideLinks(String text) {
    final matches = _inlineLinkPattern.allMatches(text).toList(growable: false);
    if (matches.isEmpty) {
      return _applyCjkLatinSpacing(text);
    }

    final buffer = StringBuffer();
    var lastEnd = 0;
    for (final match in matches) {
      if (match.start > lastEnd) {
        buffer.write(
          _applyCjkLatinSpacing(text.substring(lastEnd, match.start)),
        );
      }
      // Keep the link URL intact; normalize only the visible label.
      final full = match.group(0)!;
      final prefix = full.startsWith('!') ? '![' : '[';
      final label = _applyCjkLatinSpacing(match.group(1)!);
      final target = match.group(2)!;
      buffer.write('$prefix$label]($target)');
      lastEnd = match.end;
    }
    if (lastEnd < text.length) {
      buffer.write(_applyCjkLatinSpacing(text.substring(lastEnd)));
    }
    return buffer.toString();
  }

  static String _applyCjkLatinSpacing(String input) {
    var result = input.replaceAllMapped(
      _cjkThenLatin,
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    result = result.replaceAllMapped(
      _latinThenCjk,
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    return result;
  }

  /// Splits [line] into alternating plain-text and inline-code segments while
  /// honoring multi-backtick spans (e.g. `` ``a ` b`` ``).
  static List<_InlineSegment> _splitInlineCodeSpans(String line) {
    final segments = <_InlineSegment>[];
    var i = 0;
    var plainStart = 0;

    while (i < line.length) {
      if (line.codeUnitAt(i) != 0x60 /* ` */ ) {
        i++;
        continue;
      }

      var tickCount = 0;
      final tickStart = i;
      while (i < line.length && line.codeUnitAt(i) == 0x60) {
        tickCount++;
        i++;
      }

      final closeToken = '`' * tickCount;
      final closeIndex = line.indexOf(closeToken, i);
      if (closeIndex == -1) {
        // Unclosed backtick sequence: treat as plain text.
        continue;
      }

      if (tickStart > plainStart) {
        segments.add(
          _InlineSegment(line.substring(plainStart, tickStart), isCode: false),
        );
      }
      final spanEnd = closeIndex + tickCount;
      segments.add(
        _InlineSegment(line.substring(tickStart, spanEnd), isCode: true),
      );
      i = spanEnd;
      plainStart = spanEnd;
    }

    if (plainStart < line.length) {
      segments.add(_InlineSegment(line.substring(plainStart), isCode: false));
    }
    return segments;
  }
}

class _InlineSegment {
  const _InlineSegment(this.text, {required this.isCode});
  final String text;
  final bool isCode;
}

class _DefinitionRecord {
  const _DefinitionRecord({
    required this.key,
    required this.target,
    required this.lineNumber,
  });

  final String key;
  final String target;
  final int lineNumber;
}

class _UsageRecord {
  const _UsageRecord({
    required this.lineNumber,
    required this.column,
    required this.excerpt,
  });

  final int lineNumber;
  final int column;
  final String excerpt;
}
