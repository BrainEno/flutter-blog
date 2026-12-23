import 'package:belog/features/local_library/domain/local_article.dart';

/// Kind of a single line inside a computed line-by-line document diff.
enum DiffLineKind {
  /// Line is identical in both persisted and incoming versions.
  context,

  /// Line exists in the persisted version but was removed in the incoming text.
  removed,

  /// Line was added in the incoming version and is absent from persisted text.
  added,
}

/// A single line in a unified diff between two versions of an article body.
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.persistedLineNumber,
    this.incomingLineNumber,
  });

  final DiffLineKind kind;
  final String text;

  /// 1-based line number in the persisted document, or null for [DiffLineKind.added].
  final int? persistedLineNumber;

  /// 1-based line number in the incoming document, or null for [DiffLineKind.removed].
  final int? incomingLineNumber;

  @override
  bool operator ==(Object other) =>
      other is DiffLine &&
      other.kind == kind &&
      other.text == text &&
      other.persistedLineNumber == persistedLineNumber &&
      other.incomingLineNumber == incomingLineNumber;

  @override
  int get hashCode =>
      Object.hash(kind, text, persistedLineNumber, incomingLineNumber);
}

/// A contiguous group of changed lines with surrounding context lines.
class DiffHunk {
  const DiffHunk({
    required this.index,
    required this.persistedStart,
    required this.persistedCount,
    required this.incomingStart,
    required this.incomingCount,
    required this.lines,
  });

  /// Zero-based index of this hunk within its parent diff.
  final int index;
  final int persistedStart;
  final int persistedCount;
  final int incomingStart;
  final int incomingCount;
  final List<DiffLine> lines;

  /// All lines from the persisted side inside this hunk (context + removed).
  List<String> get persistedLines => [
    for (final line in lines)
      if (line.kind != DiffLineKind.added) line.text,
  ];

  /// All lines from the incoming side inside this hunk (context + added).
  List<String> get incomingLines => [
    for (final line in lines)
      if (line.kind != DiffLineKind.removed) line.text,
  ];

  /// Number of removed lines in this hunk.
  int get removedCount =>
      lines.where((line) => line.kind == DiffLineKind.removed).length;

  /// Number of added lines in this hunk.
  int get addedCount =>
      lines.where((line) => line.kind == DiffLineKind.added).length;

  /// Standard unified diff hunk header (`@@ -a,b +c,d @@`).
  String get unifiedHeader =>
      '@@ -$persistedStart,$persistedCount +$incomingStart,$incomingCount @@';
}

/// Which side to apply for an individual [DiffHunk] during hunk-level merge.
enum HunkSelection {
  /// Keep the persisted version for this hunk.
  persisted,

  /// Adopt the incoming version for this hunk.
  incoming,

  /// Keep persisted lines followed by incoming lines so no text is lost.
  both,
}

/// Full result of comparing two multi-line texts.
class DocumentDiff {
  const DocumentDiff({
    required this.lines,
    required this.hunks,
    required this.addedLines,
    required this.removedLines,
    required this.unchangedLines,
  });

  final List<DiffLine> lines;
  final List<DiffHunk> hunks;
  final int addedLines;
  final int removedLines;
  final int unchangedLines;

  bool get isIdentical => addedLines == 0 && removedLines == 0;

  /// Reconstructs a merged body by applying [selections] per hunk index.
  ///
  /// Any hunk index omitted from [selections] defaults to [defaultSelection].
  String applyHunkSelections(
    Map<int, HunkSelection> selections, {
    HunkSelection defaultSelection = HunkSelection.persisted,
  }) {
    if (lines.isEmpty) return '';
    if (isIdentical) {
      return lines.map((line) => line.text).join('\n');
    }

    final lineToHunk = <int, int>{};
    for (final hunk in hunks) {
      for (final line in hunk.lines) {
        final key = _lineIdentity(line);
        lineToHunk[key] = hunk.index;
      }
    }

    final output = <String>[];
    var i = 0;
    while (i < lines.length) {
      final current = lines[i];
      if (current.kind == DiffLineKind.context) {
        output.add(current.text);
        i++;
        continue;
      }

      // Collect one contiguous change block (removed and/or added lines).
      final blockRemoved = <String>[];
      final blockAdded = <String>[];
      final hunkIndex = lineToHunk[_lineIdentity(current)];
      while (i < lines.length && lines[i].kind != DiffLineKind.context) {
        if (lines[i].kind == DiffLineKind.removed) {
          blockRemoved.add(lines[i].text);
        } else {
          blockAdded.add(lines[i].text);
        }
        i++;
      }

      final choice = hunkIndex != null
          ? (selections[hunkIndex] ?? defaultSelection)
          : defaultSelection;

      switch (choice) {
        case HunkSelection.persisted:
          output.addAll(blockRemoved);
        case HunkSelection.incoming:
          output.addAll(blockAdded);
        case HunkSelection.both:
          output.addAll(blockRemoved);
          output.addAll(blockAdded);
      }
    }

    return output.join('\n');
  }

  /// Renders a deterministic unified diff string for diagnostics or export.
  String toUnifiedString({
    String persistedLabel = 'persisted',
    String incomingLabel = 'incoming',
  }) {
    if (isIdentical) return '';
    final buffer = StringBuffer()
      ..writeln('--- $persistedLabel')
      ..writeln('+++ $incomingLabel');
    for (final hunk in hunks) {
      buffer.writeln(hunk.unifiedHeader);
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

  static int _lineIdentity(DiffLine line) =>
      Object.hash(line.kind, line.persistedLineNumber, line.incomingLineNumber);
}

/// Pure-Dart line-level diff engine using longest common subsequence (LCS)
/// with prefix/suffix trimming so large articles diff quickly and cleanly.
abstract final class DocumentDiffEngine {
  static const int _defaultContextLines = 3;

  /// Upper bound on DP matrix cells before falling back to anchored chunk diff,
  /// preventing quadratic memory spikes on unusually large documents.
  static const int _dpCellBudget = 400000;

  static DocumentDiff diff(
    String persisted,
    String incoming, {
    int contextLines = _defaultContextLines,
  }) {
    final normalizedContext = contextLines < 0 ? 0 : contextLines;
    final a = _splitLines(persisted);
    final b = _splitLines(incoming);

    if (a.isEmpty && b.isEmpty) {
      return const DocumentDiff(
        lines: [],
        hunks: [],
        addedLines: 0,
        removedLines: 0,
        unchangedLines: 0,
      );
    }

    // Trim shared prefix and suffix to keep the core LCS small and fast.
    var prefix = 0;
    while (prefix < a.length && prefix < b.length && a[prefix] == b[prefix]) {
      prefix++;
    }

    var suffix = 0;
    while (suffix < a.length - prefix &&
        suffix < b.length - prefix &&
        a[a.length - 1 - suffix] == b[b.length - 1 - suffix]) {
      suffix++;
    }

    final midA = a.sublist(prefix, a.length - suffix);
    final midB = b.sublist(prefix, b.length - suffix);

    final diffLines = <DiffLine>[];
    for (var i = 0; i < prefix; i++) {
      diffLines.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: a[i],
          persistedLineNumber: i + 1,
          incomingLineNumber: i + 1,
        ),
      );
    }

    if (midA.isNotEmpty || midB.isNotEmpty) {
      final midDiff = (midA.length * midB.length <= _dpCellBudget)
          ? _lcsDiff(midA, midB, prefix + 1, prefix + 1)
          : _fallbackDiff(midA, midB, prefix + 1, prefix + 1);
      diffLines.addAll(midDiff);
    }

    final suffixStartA = a.length - suffix;
    final suffixStartB = b.length - suffix;
    for (var i = 0; i < suffix; i++) {
      diffLines.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: a[suffixStartA + i],
          persistedLineNumber: suffixStartA + i + 1,
          incomingLineNumber: suffixStartB + i + 1,
        ),
      );
    }

    var added = 0;
    var removed = 0;
    var unchanged = 0;
    for (final line in diffLines) {
      switch (line.kind) {
        case DiffLineKind.added:
          added++;
        case DiffLineKind.removed:
          removed++;
        case DiffLineKind.context:
          unchanged++;
      }
    }

    final hunks = _buildHunks(diffLines, normalizedContext);
    return DocumentDiff(
      lines: List.unmodifiable(diffLines),
      hunks: List.unmodifiable(hunks),
      addedLines: added,
      removedLines: removed,
      unchangedLines: unchanged,
    );
  }

  static List<String> _splitLines(String text) {
    if (text.isEmpty) return const [];
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return normalized.split('\n');
  }

  static List<DiffLine> _lcsDiff(
    List<String> a,
    List<String> b,
    int baseA,
    int baseB,
  ) {
    final m = a.length;
    final n = b.length;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));

    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (a[i] == b[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
        }
      }
    }

    final result = <DiffLine>[];
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (a[i] == b[j]) {
        result.add(
          DiffLine(
            kind: DiffLineKind.context,
            text: a[i],
            persistedLineNumber: baseA + i,
            incomingLineNumber: baseB + j,
          ),
        );
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        result.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: a[i],
            persistedLineNumber: baseA + i,
          ),
        );
        i++;
      } else {
        result.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: b[j],
            incomingLineNumber: baseB + j,
          ),
        );
        j++;
      }
    }
    while (i < m) {
      result.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: a[i],
          persistedLineNumber: baseA + i,
        ),
      );
      i++;
    }
    while (j < n) {
      result.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: b[j],
          incomingLineNumber: baseB + j,
        ),
      );
      j++;
    }
    return result;
  }

  static List<DiffLine> _fallbackDiff(
    List<String> a,
    List<String> b,
    int baseA,
    int baseB,
  ) {
    final result = <DiffLine>[];
    for (var i = 0; i < a.length; i++) {
      result.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: a[i],
          persistedLineNumber: baseA + i,
        ),
      );
    }
    for (var j = 0; j < b.length; j++) {
      result.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: b[j],
          incomingLineNumber: baseB + j,
        ),
      );
    }
    return result;
  }

  static List<DiffHunk> _buildHunks(List<DiffLine> lines, int contextLines) {
    final changeIndices = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].kind != DiffLineKind.context) {
        changeIndices.add(i);
      }
    }
    if (changeIndices.isEmpty) return const [];

    final ranges = <(int, int)>[];
    var start = (changeIndices.first - contextLines).clamp(0, lines.length - 1);
    var end = (changeIndices.first + contextLines).clamp(0, lines.length - 1);

    for (var k = 1; k < changeIndices.length; k++) {
      final idx = changeIndices[k];
      final nextStart = (idx - contextLines).clamp(0, lines.length - 1);
      final nextEnd = (idx + contextLines).clamp(0, lines.length - 1);
      if (nextStart <= end + 1) {
        end = nextEnd;
      } else {
        ranges.add((start, end));
        start = nextStart;
        end = nextEnd;
      }
    }
    ranges.add((start, end));

    final hunks = <DiffHunk>[];
    for (var h = 0; h < ranges.length; h++) {
      final (rStart, rEnd) = ranges[h];
      final slice = lines.sublist(rStart, rEnd + 1);
      int? firstA;
      int? firstB;
      var countA = 0;
      var countB = 0;
      for (final line in slice) {
        if (line.persistedLineNumber != null) {
          firstA ??= line.persistedLineNumber;
          countA++;
        }
        if (line.incomingLineNumber != null) {
          firstB ??= line.incomingLineNumber;
          countB++;
        }
      }
      hunks.add(
        DiffHunk(
          index: h,
          persistedStart: firstA ?? 1,
          persistedCount: countA,
          incomingStart: firstB ?? 1,
          incomingCount: countB,
          lines: List.unmodifiable(slice),
        ),
      );
    }
    return hunks;
  }
}

/// Metadata fields compared alongside body text when resolving a conflict.
enum ConflictFieldKind { title, summary, tags, folder, authoredAt }

/// Difference on a single metadata field between persisted and incoming copies.
class ConflictFieldDiff {
  const ConflictFieldDiff({
    required this.field,
    required this.persistedValue,
    required this.incomingValue,
  });

  final ConflictFieldKind field;
  final String persistedValue;
  final String incomingValue;

  bool get differs => persistedValue != incomingValue;
}

/// Structured comparison between a persisted [LocalArticle] and an incoming
/// version (from a stale autosave buffer or a colliding backup import).
class LocalArticleConflict {
  const LocalArticleConflict({
    required this.persisted,
    required this.incoming,
    required this.fieldDiffs,
    required this.bodyDiff,
  });

  final LocalArticle persisted;
  final LocalArticle incoming;
  final List<ConflictFieldDiff> fieldDiffs;
  final DocumentDiff bodyDiff;

  bool get hasAnyDifference =>
      fieldDiffs.any((diff) => diff.differs) || !bodyDiff.isIdentical;

  List<ConflictFieldDiff> get changedFields =>
      fieldDiffs.where((diff) => diff.differs).toList(growable: false);

  int get totalChangedLines => bodyDiff.addedLines + bodyDiff.removedLines;
}

/// Strategy chosen by the author to resolve a [LocalArticleConflict].
enum ConflictResolutionChoice {
  /// Discard incoming changes and retain the persisted article as-is.
  keepPersisted,

  /// Overwrite the persisted article with the incoming version.
  keepIncoming,

  /// Keep the persisted article untouched and save the incoming version as a
  /// separate copy with a new device id so neither version is lost.
  keepBothAsCopy,

  /// Build a merged article by choosing persisted/incoming/both per diff hunk
  /// and per metadata field.
  mergeByHunk,
}

/// Deterministic output produced by [LocalConflictResolver.resolve].
class ConflictResolutionPlan {
  const ConflictResolutionPlan({
    required this.choice,
    required this.primaryArticle,
    this.secondaryCopy,
  });

  final ConflictResolutionChoice choice;

  /// The article written back to the original row (or kept unchanged).
  final LocalArticle primaryArticle;

  /// Populated only for [ConflictResolutionChoice.keepBothAsCopy].
  final LocalArticle? secondaryCopy;

  bool get createsSecondArticle => secondaryCopy != null;
}

/// Pure-Dart analyzer and resolver for local article revision conflicts.
///
/// Follows the Local-first safety invariant (ADR 0005): neither automatic silent
/// overwrite nor silent discard happens; every resolution is explicit and
/// deterministic.
abstract final class LocalConflictResolver {
  static LocalArticleConflict analyze({
    required LocalArticle persisted,
    required LocalArticle incoming,
    int contextLines = 3,
  }) {
    final fieldDiffs = <ConflictFieldDiff>[
      ConflictFieldDiff(
        field: ConflictFieldKind.title,
        persistedValue: persisted.title,
        incomingValue: incoming.title,
      ),
      ConflictFieldDiff(
        field: ConflictFieldKind.summary,
        persistedValue: persisted.summary,
        incomingValue: incoming.summary,
      ),
      ConflictFieldDiff(
        field: ConflictFieldKind.tags,
        persistedValue: persisted.tags.join(', '),
        incomingValue: incoming.tags.join(', '),
      ),
      ConflictFieldDiff(
        field: ConflictFieldKind.folder,
        persistedValue: persisted.folder ?? '',
        incomingValue: incoming.folder ?? '',
      ),
      ConflictFieldDiff(
        field: ConflictFieldKind.authoredAt,
        persistedValue: persisted.authoredAt?.toUtc().toIso8601String() ?? '',
        incomingValue: incoming.authoredAt?.toUtc().toIso8601String() ?? '',
      ),
    ];

    final bodyDiff = DocumentDiffEngine.diff(
      persisted.body,
      incoming.body,
      contextLines: contextLines,
    );

    return LocalArticleConflict(
      persisted: persisted,
      incoming: incoming,
      fieldDiffs: List.unmodifiable(fieldDiffs),
      bodyDiff: bodyDiff,
    );
  }

  static ConflictResolutionPlan resolve({
    required LocalArticleConflict conflict,
    required ConflictResolutionChoice choice,
    required DateTime now,
    String? copyId,
    String copyTitleSuffix = ' (Conflict Copy)',
    Map<int, HunkSelection> hunkSelections = const {},
    Map<ConflictFieldKind, bool> takeIncomingField = const {},
  }) {
    final persisted = conflict.persisted;
    final incoming = conflict.incoming;

    switch (choice) {
      case ConflictResolutionChoice.keepPersisted:
        return ConflictResolutionPlan(
          choice: choice,
          primaryArticle: persisted,
        );

      case ConflictResolutionChoice.keepIncoming:
        return ConflictResolutionPlan(
          choice: choice,
          primaryArticle: persisted.copyWith(
            title: incoming.title,
            body: incoming.body,
            summary: incoming.summary,
            tags: List<String>.unmodifiable(incoming.tags),
            folder: incoming.folder,
            clearFolder: incoming.folder == null,
            authoredAt: incoming.authoredAt,
            clearAuthoredAt: incoming.authoredAt == null,
            updatedAt: now,
            revision: persisted.revision + 1,
          ),
        );

      case ConflictResolutionChoice.keepBothAsCopy:
        final effectiveCopyId = (copyId != null && copyId.trim().isNotEmpty)
            ? copyId.trim()
            : '${persisted.id}-copy-${now.toUtc().millisecondsSinceEpoch}';
        final baseTitle = incoming.title.trim().isEmpty
            ? persisted.title
            : incoming.title;
        final copyArticle = LocalArticle(
          id: effectiveCopyId,
          title: '$baseTitle$copyTitleSuffix',
          body: incoming.body,
          summary: incoming.summary,
          tags: List<String>.unmodifiable(incoming.tags),
          folder: incoming.folder,
          createdAt: now,
          updatedAt: now,
          authoredAt: incoming.authoredAt,
          revision: 0,
        );
        return ConflictResolutionPlan(
          choice: choice,
          primaryArticle: persisted,
          secondaryCopy: copyArticle,
        );

      case ConflictResolutionChoice.mergeByHunk:
        final mergedBody = conflict.bodyDiff.applyHunkSelections(
          hunkSelections,
        );
        final useIncomingTitle =
            takeIncomingField[ConflictFieldKind.title] ?? false;
        final useIncomingSummary =
            takeIncomingField[ConflictFieldKind.summary] ?? false;
        final useIncomingTags =
            takeIncomingField[ConflictFieldKind.tags] ?? false;
        final useIncomingFolder =
            takeIncomingField[ConflictFieldKind.folder] ?? false;
        final useIncomingAuthoredAt =
            takeIncomingField[ConflictFieldKind.authoredAt] ?? false;

        final chosenFolder = useIncomingFolder
            ? incoming.folder
            : persisted.folder;
        final chosenAuthoredAt = useIncomingAuthoredAt
            ? incoming.authoredAt
            : persisted.authoredAt;

        return ConflictResolutionPlan(
          choice: choice,
          primaryArticle: persisted.copyWith(
            title: useIncomingTitle ? incoming.title : persisted.title,
            summary: useIncomingSummary ? incoming.summary : persisted.summary,
            tags: List<String>.unmodifiable(
              useIncomingTags ? incoming.tags : persisted.tags,
            ),
            folder: chosenFolder,
            clearFolder: chosenFolder == null,
            authoredAt: chosenAuthoredAt,
            clearAuthoredAt: chosenAuthoredAt == null,
            body: mergedBody,
            updatedAt: now,
            revision: persisted.revision + 1,
          ),
        );
    }
  }
}
