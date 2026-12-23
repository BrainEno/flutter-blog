import 'package:belog/features/local_library/domain/local_article.dart';

/// Similarity pair between two local articles with distinct ids.
class DuplicateMatch {
  const DuplicateMatch({
    required this.firstId,
    required this.secondId,
    required this.similarity,
    required this.isExactContentMatch,
  });

  final String firstId;
  final String secondId;

  /// Jaccard similarity in `[0.0, 1.0]`.
  final double similarity;

  /// True when normalized title + body are byte-for-byte identical.
  final bool isExactContentMatch;
}

/// Connected cluster of two or more duplicate / near-duplicate articles.
class DuplicateCluster {
  const DuplicateCluster({
    required this.articleIds,
    required this.maxSimilarity,
    required this.hasExactMatch,
  });

  final List<String> articleIds;
  final double maxSimilarity;
  final bool hasExactMatch;
}

/// Result of running duplicate detection across a local library snapshot.
class DuplicateDetectionReport {
  const DuplicateDetectionReport({
    required this.matches,
    required this.clusters,
  });

  final List<DuplicateMatch> matches;
  final List<DuplicateCluster> clusters;

  bool get hasDuplicates => matches.isNotEmpty;
}

/// A single tag rename or merge rule (e.g. `Essay` -> `essay`).
class TagRenameRule {
  const TagRenameRule({required this.from, required this.to});

  final String from;
  final String to;
}

/// Planned tag update for one [LocalArticle].
class TagNormalizationChange {
  const TagNormalizationChange({
    required this.articleId,
    required this.beforeTags,
    required this.afterTags,
  });

  final String articleId;
  final List<String> beforeTags;
  final List<String> afterTags;
}

/// Previewable batch plan for normalizing, deduplicating, or renaming tags.
class TagNormalizationPlan {
  const TagNormalizationPlan({
    required this.changes,
    required this.updatedArticles,
  });

  final List<TagNormalizationChange> changes;
  final List<LocalArticle> updatedArticles;

  bool get hasChanges => changes.isNotEmpty;
  int get affectedArticleCount => changes.length;
}

/// Ordering strategy for articles grouped inside a virtual series or folder.
enum SeriesOrderMode {
  /// Ordered by `authoredAt` ascending (falling back to `createdAt`).
  chronological,

  /// Ordered by `updatedAt` descending.
  recentlyUpdated,

  /// Ordered lexicographically by title.
  alphabetical,
}

/// A virtual series / folder group computed from a list of [LocalArticle]s.
class ArticleSeriesGroup {
  const ArticleSeriesGroup({
    required this.key,
    required this.displayName,
    required this.articles,
  });

  /// Stable folder path, or empty string for the library root.
  final String key;
  final String displayName;
  final List<LocalArticle> articles;
}

/// Pure-Dart organizer for duplicate detection, batch tag normalization, and
/// series/folder grouping in the Local library.
abstract final class LocalCollectionOrganizer {
  static const double _defaultSimilarityThreshold = 0.80;
  static const int _shingleSize = 3;

  /// Detects exact and near-duplicate articles using normalized content
  /// comparison and 3-gram shingle Jaccard similarity.
  static DuplicateDetectionReport detectDuplicates(
    List<LocalArticle> articles, {
    double similarityThreshold = _defaultSimilarityThreshold,
  }) {
    if (articles.length < 2) {
      return const DuplicateDetectionReport(matches: [], clusters: []);
    }

    final normalizedBodies = <String, String>{};
    final shingles = <String, Set<String>>{};

    for (final article in articles) {
      final norm = _normalizeForFingerprint(
        '${article.title}\n${article.body}',
      );
      normalizedBodies[article.id] = norm;
      shingles[article.id] = _buildShingles(norm, _shingleSize);
    }

    final matches = <DuplicateMatch>[];
    for (var i = 0; i < articles.length; i++) {
      final a = articles[i];
      final normA = normalizedBodies[a.id]!;
      final setA = shingles[a.id]!;
      if (normA.isEmpty) continue;

      for (var j = i + 1; j < articles.length; j++) {
        final b = articles[j];
        final normB = normalizedBodies[b.id]!;
        if (normB.isEmpty) continue;

        final exact = normA == normB;
        final similarity = exact ? 1.0 : _jaccard(setA, shingles[b.id]!);
        if (exact || similarity >= similarityThreshold) {
          matches.add(
            DuplicateMatch(
              firstId: a.id,
              secondId: b.id,
              similarity: similarity,
              isExactContentMatch: exact,
            ),
          );
        }
      }
    }

    matches.sort((a, b) {
      final bySim = b.similarity.compareTo(a.similarity);
      if (bySim != 0) return bySim;
      final byFirst = a.firstId.compareTo(b.firstId);
      if (byFirst != 0) return byFirst;
      return a.secondId.compareTo(b.secondId);
    });

    final clusters = _buildClusters(matches);
    return DuplicateDetectionReport(
      matches: List.unmodifiable(matches),
      clusters: List.unmodifiable(clusters),
    );
  }

  /// Plans safe, deterministic tag normalization across [articles] without
  /// mutating any input row.
  ///
  /// Trims whitespace, applies [rules] (case-insensitive match on `from`),
  /// optionally lowercases tags, and removes case-insensitive duplicates while
  /// preserving first-seen order.
  static TagNormalizationPlan planTagNormalization(
    List<LocalArticle> articles, {
    List<TagRenameRule> rules = const [],
    bool lowercaseAll = false,
    DateTime? updatedAt,
  }) {
    final ruleMap = <String, String>{};
    for (final rule in rules) {
      final fromKey = rule.from.trim().toLowerCase();
      final toVal = rule.to.trim();
      if (fromKey.isNotEmpty) {
        ruleMap[fromKey] = toVal;
      }
    }

    final changes = <TagNormalizationChange>[];
    final updatedArticles = <LocalArticle>[];

    for (final article in articles) {
      final seenLower = <String>{};
      final nextTags = <String>[];

      for (final rawTag in article.tags) {
        var tag = rawTag.trim();
        if (tag.isEmpty) continue;

        final mapped = ruleMap[tag.toLowerCase()];
        if (mapped != null) {
          tag = mapped;
        }
        if (tag.isEmpty) continue;

        if (lowercaseAll) {
          tag = tag.toLowerCase();
        }

        if (seenLower.add(tag.toLowerCase())) {
          nextTags.add(tag);
        }
      }

      if (!_stringListEquals(article.tags, nextTags)) {
        changes.add(
          TagNormalizationChange(
            articleId: article.id,
            beforeTags: List.unmodifiable(article.tags),
            afterTags: List.unmodifiable(nextTags),
          ),
        );
        updatedArticles.add(
          article.copyWith(
            tags: List.unmodifiable(nextTags),
            updatedAt: updatedAt ?? article.updatedAt,
            revision: article.revision + 1,
          ),
        );
      } else {
        updatedArticles.add(article);
      }
    }

    return TagNormalizationPlan(
      changes: List.unmodifiable(changes),
      updatedArticles: List.unmodifiable(updatedArticles),
    );
  }

  /// Groups [articles] into folder-based series sorted by [orderMode].
  static List<ArticleSeriesGroup> groupByFolder(
    List<LocalArticle> articles, {
    SeriesOrderMode orderMode = SeriesOrderMode.chronological,
    String rootDisplayName = 'Root',
  }) {
    final buckets = <String, List<LocalArticle>>{};
    for (final article in articles) {
      final key = (article.folder ?? '').trim();
      buckets.putIfAbsent(key, () => []).add(article);
    }

    final keys = buckets.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty && b.isEmpty) return 0;
        if (a.isEmpty) return -1;
        if (b.isEmpty) return 1;
        return a.compareTo(b);
      });

    final groups = <ArticleSeriesGroup>[];
    for (final key in keys) {
      final items = [...buckets[key]!];
      items.sort((a, b) => _compareArticles(a, b, orderMode));
      groups.add(
        ArticleSeriesGroup(
          key: key,
          displayName: key.isEmpty ? rootDisplayName : key,
          articles: List.unmodifiable(items),
        ),
      );
    }
    return List.unmodifiable(groups);
  }

  static int _compareArticles(
    LocalArticle a,
    LocalArticle b,
    SeriesOrderMode mode,
  ) {
    switch (mode) {
      case SeriesOrderMode.chronological:
        final dateA = a.authoredAt ?? a.createdAt;
        final dateB = b.authoredAt ?? b.createdAt;
        final cmp = dateA.compareTo(dateB);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      case SeriesOrderMode.recentlyUpdated:
        final cmp = b.updatedAt.compareTo(a.updatedAt);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      case SeriesOrderMode.alphabetical:
        final cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
    }
  }

  static String _normalizeForFingerprint(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\p{P}\p{S}]+', unicode: true), ' ')
        .trim();
  }

  static Set<String> _buildShingles(String normalized, int k) {
    if (normalized.isEmpty) return const {};
    final compact = normalized.replaceAll(' ', '');
    if (compact.length <= k) return {compact};
    final result = <String>{};
    for (var i = 0; i <= compact.length - k; i++) {
      result.add(compact.substring(i, i + k));
    }
    return result;
  }

  static double _jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty && b.isEmpty) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    var intersection = 0;
    final smaller = a.length <= b.length ? a : b;
    final larger = identical(smaller, a) ? b : a;
    for (final item in smaller) {
      if (larger.contains(item)) intersection++;
    }
    final union = a.length + b.length - intersection;
    return union == 0 ? 0.0 : intersection / union;
  }

  static List<DuplicateCluster> _buildClusters(List<DuplicateMatch> matches) {
    if (matches.isEmpty) return const [];
    final adjacency = <String, Set<String>>{};
    for (final match in matches) {
      adjacency.putIfAbsent(match.firstId, () => {}).add(match.secondId);
      adjacency.putIfAbsent(match.secondId, () => {}).add(match.firstId);
    }

    final visited = <String>{};
    final clusters = <DuplicateCluster>[];
    final sortedNodes = adjacency.keys.toList()..sort();

    for (final start in sortedNodes) {
      if (!visited.add(start)) continue;
      final component = <String>[];
      final queue = <String>[start];
      while (queue.isNotEmpty) {
        final node = queue.removeAt(0);
        component.add(node);
        for (final neighbor in adjacency[node]!) {
          if (visited.add(neighbor)) {
            queue.add(neighbor);
          }
        }
      }
      component.sort();
      final memberSet = component.toSet();
      var maxSim = 0.0;
      var hasExact = false;
      for (final m in matches) {
        if (memberSet.contains(m.firstId) && memberSet.contains(m.secondId)) {
          if (m.similarity > maxSim) maxSim = m.similarity;
          if (m.isExactContentMatch) hasExact = true;
        }
      }
      clusters.add(
        DuplicateCluster(
          articleIds: List.unmodifiable(component),
          maxSimilarity: maxSim,
          hasExactMatch: hasExact,
        ),
      );
    }

    clusters.sort((a, b) {
      final bySim = b.maxSimilarity.compareTo(a.maxSimilarity);
      if (bySim != 0) return bySim;
      return a.articleIds.first.compareTo(b.articleIds.first);
    });
    return clusters;
  }

  static bool _stringListEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
