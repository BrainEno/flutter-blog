import 'package:belog/features/local_library/domain/local_article.dart';

/// Structured representation of a user search query against the Local library.
///
/// Supports:
/// - Plain keywords (`beckett prose`)
/// - Exact quoted phrases (`"serious literature"`)
/// - Tag filters (`#essay`, `tag:fiction`)
/// - Folder filters (`folder:essays/2026`)
/// - Negated exclusions (`-draft`, `-"old version"`)
class ParsedLibraryQuery {
  const ParsedLibraryQuery({
    required this.raw,
    required this.terms,
    required this.phrases,
    required this.excludedTerms,
    required this.requiredTags,
    required this.folderPrefix,
  });

  final String raw;
  final List<String> terms;
  final List<String> phrases;
  final List<String> excludedTerms;
  final List<String> requiredTags;
  final String? folderPrefix;

  bool get isEmpty =>
      terms.isEmpty &&
      phrases.isEmpty &&
      excludedTerms.isEmpty &&
      requiredTags.isEmpty &&
      folderPrefix == null;

  bool get hasTextCriteria => terms.isNotEmpty || phrases.isNotEmpty;
}

/// Character span `[start, end)` inside a snippet that matched a query token.
class MatchSpan {
  const MatchSpan({required this.start, required this.end})
    : assert(start >= 0 && end >= start);

  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is MatchSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// Contextual excerpt from an article body or summary with match highlight spans.
class SearchSnippet {
  const SearchSnippet({
    required this.text,
    required this.highlights,
    required this.truncatedStart,
    required this.truncatedEnd,
  });

  final String text;
  final List<MatchSpan> highlights;
  final bool truncatedStart;
  final bool truncatedEnd;
}

/// A scored match returned by [LocalLibraryQueryEngine.search].
class LocalArticleSearchHit {
  const LocalArticleSearchHit({
    required this.article,
    required this.score,
    required this.matchedFields,
    this.snippet,
  });

  final LocalArticle article;

  /// Higher score means stronger relevance; deterministic tie-breaking uses
  /// `updatedAt` descending and then `id` ascending.
  final double score;

  /// Names of fields that matched (`title`, `summary`, `tags`, `folder`, `body`).
  final Set<String> matchedFields;

  final SearchSnippet? snippet;
}

/// A single facet bucket count (e.g., tag name -> article count).
class FacetCount {
  const FacetCount({required this.label, required this.count});

  final String label;
  final int count;

  @override
  bool operator ==(Object other) =>
      other is FacetCount && other.label == label && other.count == count;

  @override
  int get hashCode => Object.hash(label, count);
}

/// Aggregated facets over a set of [LocalArticle] rows.
class LocalLibraryFacetSummary {
  const LocalLibraryFacetSummary({
    required this.totalArticles,
    required this.tags,
    required this.folders,
    required this.authoredYears,
    required this.withAuthoredDateCount,
    required this.withoutFolderCount,
  });

  final int totalArticles;
  final List<FacetCount> tags;
  final List<FacetCount> folders;
  final List<FacetCount> authoredYears;
  final int withAuthoredDateCount;
  final int withoutFolderCount;
}

/// Pure-Dart search, ranking, snippet highlighting, and facet aggregation engine
/// for the Local library.
abstract final class LocalLibraryQueryEngine {
  static const double _titleWeight = 6.0;
  static const double _tagWeight = 4.5;
  static const double _summaryWeight = 3.0;
  static const double _folderWeight = 2.0;
  static const double _bodyWeight = 1.0;
  static const double _phraseBonus = 2.5;
  static const int _defaultSnippetRadius = 64;

  static ParsedLibraryQuery parseQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const ParsedLibraryQuery(
        raw: '',
        terms: [],
        phrases: [],
        excludedTerms: [],
        requiredTags: [],
        folderPrefix: null,
      );
    }

    final terms = <String>[];
    final phrases = <String>[];
    final excluded = <String>[];
    final requiredTags = <String>[];
    String? folderPrefix;

    final tokens = _tokenize(trimmed);
    for (final token in tokens) {
      if (token.isEmpty) continue;

      if (token.startsWith('-"') && token.endsWith('"') && token.length > 3) {
        final phrase = token.substring(2, token.length - 1).trim();
        if (phrase.isNotEmpty) excluded.add(phrase.toLowerCase());
        continue;
      }

      if (token.startsWith('"') && token.endsWith('"') && token.length > 2) {
        final phrase = token.substring(1, token.length - 1).trim();
        if (phrase.isNotEmpty) phrases.add(phrase.toLowerCase());
        continue;
      }

      if (token.startsWith('-') && token.length > 1) {
        final neg = token.substring(1).trim().toLowerCase();
        if (neg.isNotEmpty) excluded.add(neg);
        continue;
      }

      if (token.startsWith('#') && token.length > 1) {
        final tag = token.substring(1).trim().toLowerCase();
        if (tag.isNotEmpty) requiredTags.add(tag);
        continue;
      }

      final lower = token.toLowerCase();
      if (lower.startsWith('tag:') && token.length > 4) {
        final tag = lower.substring(4).trim();
        if (tag.isNotEmpty) requiredTags.add(tag);
        continue;
      }

      if (lower.startsWith('folder:') && token.length > 7) {
        final folder = _normalizeFolder(lower.substring(7));
        if (folder.isNotEmpty) folderPrefix = folder;
        continue;
      }

      terms.add(lower);
    }

    return ParsedLibraryQuery(
      raw: trimmed,
      terms: List.unmodifiable(terms),
      phrases: List.unmodifiable(phrases),
      excludedTerms: List.unmodifiable(excluded),
      requiredTags: List.unmodifiable(requiredTags),
      folderPrefix: folderPrefix,
    );
  }

  static List<LocalArticleSearchHit> search(
    List<LocalArticle> articles,
    String rawQuery, {
    int snippetRadius = _defaultSnippetRadius,
  }) {
    final query = parseQuery(rawQuery);
    if (query.isEmpty) {
      final sorted = [...articles]
        ..sort((a, b) {
          final byDate = b.updatedAt.compareTo(a.updatedAt);
          if (byDate != 0) return byDate;
          return a.id.compareTo(b.id);
        });
      return sorted
          .map(
            (article) => LocalArticleSearchHit(
              article: article,
              score: 0,
              matchedFields: const {},
            ),
          )
          .toList(growable: false);
    }

    final hits = <LocalArticleSearchHit>[];
    for (final article in articles) {
      final hit = _evaluateArticle(article, query, snippetRadius);
      if (hit != null) {
        hits.add(hit);
      }
    }

    hits.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byDate = b.article.updatedAt.compareTo(a.article.updatedAt);
      if (byDate != 0) return byDate;
      return a.article.id.compareTo(b.article.id);
    });

    return List.unmodifiable(hits);
  }

  static LocalLibraryFacetSummary summarizeFacets(List<LocalArticle> articles) {
    final tagCounts = <String, int>{};
    final folderCounts = <String, int>{};
    final yearCounts = <String, int>{};
    var withAuthoredDate = 0;
    var withoutFolder = 0;

    for (final article in articles) {
      for (final tag in article.tags) {
        final clean = tag.trim();
        if (clean.isEmpty) continue;
        tagCounts[clean] = (tagCounts[clean] ?? 0) + 1;
      }

      final folder = article.folder?.trim() ?? '';
      if (folder.isEmpty) {
        withoutFolder++;
      } else {
        folderCounts[folder] = (folderCounts[folder] ?? 0) + 1;
      }

      final authored = article.authoredAt;
      if (authored != null) {
        withAuthoredDate++;
        final year = authored.year.toString();
        yearCounts[year] = (yearCounts[year] ?? 0) + 1;
      }
    }

    List<FacetCount> toSortedFacets(
      Map<String, int> counts, {
      bool descendingLabel = false,
    }) {
      final list = counts.entries
          .map((e) => FacetCount(label: e.key, count: e.value))
          .toList();
      list.sort((a, b) {
        final byCount = b.count.compareTo(a.count);
        if (byCount != 0) return byCount;
        return descendingLabel
            ? b.label.compareTo(a.label)
            : a.label.compareTo(b.label);
      });
      return List.unmodifiable(list);
    }

    return LocalLibraryFacetSummary(
      totalArticles: articles.length,
      tags: toSortedFacets(tagCounts),
      folders: toSortedFacets(folderCounts),
      authoredYears: toSortedFacets(yearCounts, descendingLabel: true),
      withAuthoredDateCount: withAuthoredDate,
      withoutFolderCount: withoutFolder,
    );
  }

  static LocalArticleSearchHit? _evaluateArticle(
    LocalArticle article,
    ParsedLibraryQuery query,
    int snippetRadius,
  ) {
    final titleLower = article.title.toLowerCase();
    final summaryLower = article.summary.toLowerCase();
    final bodyLower = article.body.toLowerCase();
    final tagsLower = article.tags
        .map((tag) => tag.trim().toLowerCase())
        .where((tag) => tag.isNotEmpty)
        .toList(growable: false);
    final folderLower = _normalizeFolder(article.folder ?? '');

    // Folder filter must match exact folder or nested subfolder.
    if (query.folderPrefix != null) {
      final prefix = query.folderPrefix!;
      final matchesFolder =
          folderLower == prefix || folderLower.startsWith('$prefix/');
      if (!matchesFolder) return null;
    }

    // All required tags must be present.
    for (final requiredTag in query.requiredTags) {
      if (!tagsLower.contains(requiredTag)) return null;
    }

    // Any excluded term disqualifies the article immediately.
    for (final excluded in query.excludedTerms) {
      if (titleLower.contains(excluded) ||
          summaryLower.contains(excluded) ||
          bodyLower.contains(excluded) ||
          tagsLower.any((t) => t.contains(excluded))) {
        return null;
      }
    }

    final matchedFields = <String>{};
    if (query.folderPrefix != null) matchedFields.add('folder');
    if (query.requiredTags.isNotEmpty) matchedFields.add('tags');

    var score = 0.0;
    if (query.folderPrefix != null) score += _folderWeight;
    score += query.requiredTags.length * _tagWeight;

    // All quoted phrases must appear somewhere in the article.
    for (final phrase in query.phrases) {
      var phraseMatched = false;
      if (titleLower.contains(phrase)) {
        score += (_titleWeight + _phraseBonus) * _tfBoost(titleLower, phrase);
        matchedFields.add('title');
        phraseMatched = true;
      }
      if (summaryLower.contains(phrase)) {
        score +=
            (_summaryWeight + _phraseBonus) * _tfBoost(summaryLower, phrase);
        matchedFields.add('summary');
        phraseMatched = true;
      }
      if (bodyLower.contains(phrase)) {
        score += (_bodyWeight + _phraseBonus) * _tfBoost(bodyLower, phrase);
        matchedFields.add('body');
        phraseMatched = true;
      }
      if (!phraseMatched) return null;
    }

    // All plain terms must match at least one field (AND semantics).
    for (final term in query.terms) {
      var termMatched = false;
      if (titleLower.contains(term)) {
        score += _titleWeight * _tfBoost(titleLower, term);
        if (titleLower == term) score += _titleWeight;
        matchedFields.add('title');
        termMatched = true;
      }
      if (tagsLower.any((tag) => tag.contains(term))) {
        score += _tagWeight;
        matchedFields.add('tags');
        termMatched = true;
      }
      if (summaryLower.contains(term)) {
        score += _summaryWeight * _tfBoost(summaryLower, term);
        matchedFields.add('summary');
        termMatched = true;
      }
      if (folderLower.contains(term)) {
        score += _folderWeight;
        matchedFields.add('folder');
        termMatched = true;
      }
      if (bodyLower.contains(term)) {
        score += _bodyWeight * _tfBoost(bodyLower, term);
        matchedFields.add('body');
        termMatched = true;
      }
      if (!termMatched) return null;
    }

    final needles = [...query.phrases, ...query.terms];
    final snippet = needles.isEmpty
        ? null
        : _buildSnippet(
            article.body.isNotEmpty ? article.body : article.summary,
            needles,
            snippetRadius,
          );

    return LocalArticleSearchHit(
      article: article,
      score: score,
      matchedFields: Set.unmodifiable(matchedFields),
      snippet: snippet,
    );
  }

  static double _tfBoost(String haystack, String needle) {
    if (needle.isEmpty) return 0;
    var count = 0;
    var offset = 0;
    while (true) {
      final index = haystack.indexOf(needle, offset);
      if (index == -1) break;
      count++;
      offset = index + needle.length;
      if (count >= 8) break;
    }
    if (count == 0) return 0;
    // Diminishing returns similar to BM25 term-frequency saturation.
    return (count * 2.2) / (count + 1.2);
  }

  static SearchSnippet? _buildSnippet(
    String source,
    List<String> needles,
    int radius,
  ) {
    final compact = source.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.isEmpty) return null;

    final lower = compact.toLowerCase();
    int? firstMatch;
    for (final needle in needles) {
      final idx = lower.indexOf(needle);
      if (idx != -1 && (firstMatch == null || idx < firstMatch)) {
        firstMatch = idx;
      }
    }

    final anchor = firstMatch ?? 0;
    final start = (anchor - radius).clamp(0, compact.length);
    final end = (anchor + radius * 2).clamp(0, compact.length);
    final window = compact.substring(start, end);
    final windowLower = window.toLowerCase();

    final rawSpans = <MatchSpan>[];
    for (final needle in needles) {
      if (needle.isEmpty) continue;
      var cursor = 0;
      while (true) {
        final idx = windowLower.indexOf(needle, cursor);
        if (idx == -1) break;
        rawSpans.add(MatchSpan(start: idx, end: idx + needle.length));
        cursor = idx + needle.length;
      }
    }

    final merged = _mergeSpans(rawSpans);
    return SearchSnippet(
      text: window,
      highlights: List.unmodifiable(merged),
      truncatedStart: start > 0,
      truncatedEnd: end < compact.length,
    );
  }

  static List<MatchSpan> _mergeSpans(List<MatchSpan> spans) {
    if (spans.length <= 1) return spans;
    final sorted = [...spans]
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
    final merged = <MatchSpan>[sorted.first];
    for (var i = 1; i < sorted.length; i++) {
      final prev = merged.last;
      final curr = sorted[i];
      if (curr.start <= prev.end) {
        merged[merged.length - 1] = MatchSpan(
          start: prev.start,
          end: curr.end > prev.end ? curr.end : prev.end,
        );
      } else {
        merged.add(curr);
      }
    }
    return merged;
  }

  static List<String> _tokenize(String input) {
    final tokens = <String>[];
    final current = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
        current.write(ch);
      } else if (!inQuotes && ch.trim().isEmpty) {
        if (current.isNotEmpty) {
          tokens.add(current.toString());
          current.clear();
        }
      } else {
        current.write(ch);
      }
    }
    if (current.isNotEmpty) {
      tokens.add(current.toString());
    }
    return tokens;
  }

  static String _normalizeFolder(String raw) {
    var folder = raw.trim().toLowerCase().replaceAll('\\', '/');
    while (folder.startsWith('/')) {
      folder = folder.substring(1);
    }
    while (folder.endsWith('/')) {
      folder = folder.substring(0, folder.length - 1);
    }
    return folder;
  }
}
