import 'dart:convert';
import 'dart:math' as math;

import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:flutter/foundation.dart';

/// Quantitative summary of edits between two revisions of a manuscript.
@immutable
class ManuscriptChurnMetrics {
  const ManuscriptChurnMetrics({
    required this.addedLines,
    required this.removedLines,
    required this.unchangedLines,
    required this.hunkCount,
    required this.metadataChangeCount,
    required this.churnRatio,
  });

  final int addedLines;
  final int removedLines;
  final int unchangedLines;
  final int hunkCount;
  final int metadataChangeCount;

  /// Fraction of total diff lines that were added or removed (`0.0` to `1.0`).
  final double churnRatio;

  int get totalChangedLines => addedLines + removedLines;

  bool get isEmptyChange => totalChangedLines == 0 && metadataChangeCount == 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'addedLines': addedLines,
    'removedLines': removedLines,
    'unchangedLines': unchangedLines,
    'hunkCount': hunkCount,
    'metadataChangeCount': metadataChangeCount,
    'churnRatio': double.parse(churnRatio.toStringAsFixed(4)),
  };
}

/// Options controlling how [LocalManuscriptDiffExporter] renders diffs.
@immutable
class ManuscriptDiffExportOptions {
  const ManuscriptDiffExportOptions({
    this.persistedLabel = 'saved',
    this.incomingLabel = 'incoming',
    this.includeMetadataSection = true,
    this.includeSummaryBanner = true,
    this.includeLineNumbers = true,
  });

  final String persistedLabel;
  final String incomingLabel;
  final bool includeMetadataSection;
  final bool includeSummaryBanner;
  final bool includeLineNumbers;
}

/// Result of attempting to verify or apply a [DocumentDiff] against a candidate
/// base text.
@immutable
class PatchVerificationResult {
  const PatchVerificationResult({
    required this.canApplyCleanly,
    required this.mismatchReasons,
    this.patchedText,
  });

  final bool canApplyCleanly;
  final List<String> mismatchReasons;
  final String? patchedText;
}

/// Exports [LocalArticleConflict] and [DocumentDiff] objects into human-readable
/// editorial redlines, standard unified diffs, and structured JSON audit logs,
/// and verifies whether a diff can be cleanly applied to a base manuscript.
abstract final class LocalManuscriptDiffExporter {
  /// Computes [ManuscriptChurnMetrics] for a [LocalArticleConflict].
  static ManuscriptChurnMetrics computeMetrics(LocalArticleConflict conflict) {
    final diff = conflict.bodyDiff;
    final total = diff.addedLines + diff.removedLines + diff.unchangedLines;
    final ratio = total == 0
        ? 0.0
        : ((diff.addedLines + diff.removedLines) / total).clamp(0.0, 1.0);
    return ManuscriptChurnMetrics(
      addedLines: diff.addedLines,
      removedLines: diff.removedLines,
      unchangedLines: diff.unchangedLines,
      hunkCount: diff.hunks.length,
      metadataChangeCount: conflict.changedFields.length,
      churnRatio: ratio,
    );
  }

  /// Renders a standard unified diff with optional metadata header comments.
  static String toUnifiedDiff(
    LocalArticleConflict conflict, {
    ManuscriptDiffExportOptions options = const ManuscriptDiffExportOptions(),
  }) {
    final buffer = StringBuffer();
    if (options.includeMetadataSection && conflict.changedFields.isNotEmpty) {
      buffer.writeln('# Metadata differences');
      for (final field in conflict.changedFields) {
        buffer.writeln(
          '# - ${field.field.name}: "${field.persistedValue}" -> "${field.incomingValue}"',
        );
      }
    }

    buffer.writeln('--- ${options.persistedLabel}');
    buffer.writeln('+++ ${options.incomingLabel}');

    for (final hunk in conflict.bodyDiff.hunks) {
      buffer.writeln(
        '@@ -${hunk.persistedStart},${hunk.persistedCount} '
        '+${hunk.incomingStart},${hunk.incomingCount} @@',
      );
      for (final line in hunk.lines) {
        final prefix = switch (line.kind) {
          DiffLineKind.context => ' ',
          DiffLineKind.removed => '-',
          DiffLineKind.added => '+',
        };
        buffer.writeln('$prefix${line.text}');
      }
    }
    return buffer.toString();
  }

  /// Renders an editorial Markdown redline suitable for human review or
  /// archival alongside a manuscript.
  static String toMarkdownRedline(
    LocalArticleConflict conflict, {
    ManuscriptDiffExportOptions options = const ManuscriptDiffExportOptions(),
  }) {
    final metrics = computeMetrics(conflict);
    final buffer = StringBuffer();
    final title = conflict.incoming.title.trim().isEmpty
        ? conflict.persisted.title.trim()
        : conflict.incoming.title.trim();
    final heading = title.isEmpty ? 'Untitled manuscript' : title;

    buffer.writeln('# Revision Redline: $heading');
    buffer.writeln();

    if (options.includeSummaryBanner) {
      final churnPct = (metrics.churnRatio * 100).round();
      buffer.writeln(
        '> +${metrics.addedLines} added / -${metrics.removedLines} removed '
        '(${metrics.hunkCount} hunks, $churnPct% churn)',
      );
      buffer.writeln();
    }

    if (options.includeMetadataSection && conflict.changedFields.isNotEmpty) {
      buffer.writeln('## Metadata changes');
      buffer.writeln();
      for (final field in conflict.changedFields) {
        buffer.writeln(
          '- **${field.field.name}**: ~~${_escapeInline(field.persistedValue)}~~ '
          '-> **${_escapeInline(field.incomingValue)}**',
        );
      }
      buffer.writeln();
    }

    buffer.writeln('## Body hunks');
    buffer.writeln();

    if (conflict.bodyDiff.hunks.isEmpty) {
      buffer.writeln('_No body text differences._');
      return buffer.toString();
    }

    for (final hunk in conflict.bodyDiff.hunks) {
      buffer.writeln(
        '### Hunk ${hunk.index + 1} '
        '(${options.persistedLabel} L${hunk.persistedStart}, '
        '${options.incomingLabel} L${hunk.incomingStart})',
      );
      buffer.writeln();
      for (final line in hunk.lines) {
        final numTag = options.includeLineNumbers ? _formatLineTag(line) : '';
        switch (line.kind) {
          case DiffLineKind.context:
            buffer.writeln('  $numTag${line.text}');
          case DiffLineKind.removed:
            buffer.writeln('- $numTag~~${_escapeInline(line.text)}~~');
          case DiffLineKind.added:
            buffer.writeln('+ $numTag**${_escapeInline(line.text)}**');
        }
      }
      buffer.writeln();
    }

    return buffer.toString();
  }

  /// Renders a deterministic JSON audit payload describing every metadata diff,
  /// hunk header, and line edit.
  static String toJsonAudit(LocalArticleConflict conflict) {
    final metrics = computeMetrics(conflict);
    final payload = <String, Object?>{
      'articleId': conflict.persisted.id,
      'persistedRevision': conflict.persisted.revision,
      'incomingRevision': conflict.incoming.revision,
      'metrics': metrics.toJson(),
      'metadataDiffs': conflict.changedFields
          .map(
            (m) => <String, Object?>{
              'field': m.field.name,
              'persisted': m.persistedValue,
              'incoming': m.incomingValue,
            },
          )
          .toList(growable: false),
      'hunks': conflict.bodyDiff.hunks
          .map(
            (h) => <String, Object?>{
              'index': h.index,
              'persistedStart': h.persistedStart,
              'persistedCount': h.persistedCount,
              'incomingStart': h.incomingStart,
              'incomingCount': h.incomingCount,
              'lines': h.lines
                  .map(
                    (l) => <String, Object?>{
                      'kind': l.kind.name,
                      'text': l.text,
                      'persistedLine': l.persistedLineNumber,
                      'incomingLine': l.incomingLineNumber,
                    },
                  )
                  .toList(growable: false),
            },
          )
          .toList(growable: false),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Verifies that [diff] applies cleanly to [baseText] and returns the
  /// resulting patched text when every context and removed line matches.
  static PatchVerificationResult verifyAndApply({
    required String baseText,
    required DocumentDiff diff,
  }) {
    final normalized = baseText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final baseLines = normalized.isEmpty ? <String>[] : normalized.split('\n');
    final reasons = <String>[];
    final output = <String>[];
    var baseCursor = 0;

    for (final line in diff.lines) {
      switch (line.kind) {
        case DiffLineKind.context:
          if (baseCursor >= baseLines.length) {
            reasons.add(
              'Expected context line "${line.text}" at line ${baseCursor + 1}, but base ended early.',
            );
            continue;
          }
          if (baseLines[baseCursor] != line.text) {
            reasons.add(
              'Context mismatch at line ${baseCursor + 1}: expected "${line.text}", found "${baseLines[baseCursor]}".',
            );
          }
          output.add(baseLines[baseCursor]);
          baseCursor++;
        case DiffLineKind.removed:
          if (baseCursor >= baseLines.length) {
            reasons.add(
              'Expected removed line "${line.text}" at line ${baseCursor + 1}, but base ended early.',
            );
            continue;
          }
          if (baseLines[baseCursor] != line.text) {
            reasons.add(
              'Deletion mismatch at line ${baseCursor + 1}: expected "${line.text}", found "${baseLines[baseCursor]}".',
            );
          }
          baseCursor++;
        case DiffLineKind.added:
          output.add(line.text);
      }
    }

    if (baseCursor < baseLines.length) {
      final remaining = baseLines.length - baseCursor;
      reasons.add(
        'Base text has $remaining trailing line(s) not covered by diff.',
      );
    }

    if (reasons.isNotEmpty) {
      return PatchVerificationResult(
        canApplyCleanly: false,
        mismatchReasons: List<String>.unmodifiable(reasons),
      );
    }

    return PatchVerificationResult(
      canApplyCleanly: true,
      mismatchReasons: const <String>[],
      patchedText: output.join('\n'),
    );
  }

  static String _formatLineTag(DiffLine line) {
    final p = line.persistedLineNumber?.toString() ?? '-';
    final i = line.incomingLineNumber?.toString() ?? '-';
    return '[$p:$i] ';
  }

  static String _escapeInline(String value) =>
      value.replaceAll('\n', ' ').trim();

  /// Computes a bounded similarity ratio (`0.0` to `1.0`) between two texts
  /// based on their diff lines.
  static double computeLineSimilarity(String first, String second) {
    if (first == second) return 1.0;
    final diff = DocumentDiffEngine.diff(first, second);
    final denom = math.max(
      1,
      diff.unchangedLines + math.max(diff.addedLines, diff.removedLines),
    );
    return (diff.unchangedLines / denom).clamp(0.0, 1.0);
  }
}
