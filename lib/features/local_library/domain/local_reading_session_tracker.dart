import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Classification of a reader's local annotation on a manuscript.
enum ReadingAnnotationKind { highlight, bookmark, marginNote }

/// Durable scroll/section position inside a local article.
@immutable
class ReadingAnchor {
  const ReadingAnchor({
    required this.scrollFraction,
    required this.recordedAt,
    this.headingId,
    this.paragraphIndex = 0,
  });

  /// Normalized position in `[0.0, 1.0]`.
  final double scrollFraction;
  final DateTime recordedAt;
  final String? headingId;
  final int paragraphIndex;

  ReadingAnchor clamped() => ReadingAnchor(
    scrollFraction: scrollFraction.clamp(0.0, 1.0),
    recordedAt: recordedAt.toUtc(),
    headingId: headingId,
    paragraphIndex: math.max(0, paragraphIndex),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'scrollFraction': scrollFraction.clamp(0.0, 1.0),
    'recordedAt': recordedAt.toUtc().toIso8601String(),
    'headingId': headingId,
    'paragraphIndex': paragraphIndex,
  };

  static ReadingAnchor? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final fractionRaw = raw['scrollFraction'];
    final recordedRaw = raw['recordedAt'];
    if (fractionRaw is! num || recordedRaw is! String) return null;
    final recorded = DateTime.tryParse(recordedRaw);
    if (recorded == null) return null;
    final headingRaw = raw['headingId'];
    final paragraphRaw = raw['paragraphIndex'];
    return ReadingAnchor(
      scrollFraction: fractionRaw.toDouble().clamp(0.0, 1.0),
      recordedAt: recorded.toUtc(),
      headingId: headingRaw is String && headingRaw.isNotEmpty
          ? headingRaw
          : null,
      paragraphIndex: paragraphRaw is num
          ? math.max(0, paragraphRaw.toInt())
          : 0,
    );
  }
}

/// A local highlight, bookmark, or margin note anchored to character offsets.
@immutable
class ReadingAnnotation {
  const ReadingAnnotation({
    required this.id,
    required this.articleId,
    required this.kind,
    required this.quotedText,
    required this.startOffset,
    required this.endOffset,
    required this.createdAt,
    required this.updatedAt,
    this.note = '',
  });

  final String id;
  final String articleId;
  final ReadingAnnotationKind kind;
  final String quotedText;
  final String note;
  final int startOffset;
  final int endOffset;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get hasNote => note.trim().isNotEmpty;

  bool overlaps(ReadingAnnotation other) {
    if (articleId != other.articleId) return false;
    return startOffset < other.endOffset && other.startOffset < endOffset;
  }

  ReadingAnnotation copyWith({
    ReadingAnnotationKind? kind,
    String? quotedText,
    String? note,
    int? startOffset,
    int? endOffset,
    DateTime? updatedAt,
  }) => ReadingAnnotation(
    id: id,
    articleId: articleId,
    kind: kind ?? this.kind,
    quotedText: quotedText ?? this.quotedText,
    note: note ?? this.note,
    startOffset: startOffset ?? this.startOffset,
    endOffset: endOffset ?? this.endOffset,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'articleId': articleId,
    'kind': kind.name,
    'quotedText': quotedText,
    'note': note,
    'startOffset': startOffset,
    'endOffset': endOffset,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static ReadingAnnotation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final articleId = raw['articleId'];
    final kindRaw = raw['kind'];
    final quotedText = raw['quotedText'];
    final startOffset = raw['startOffset'];
    final endOffset = raw['endOffset'];
    final createdRaw = raw['createdAt'];
    final updatedRaw = raw['updatedAt'];

    if (id is! String ||
        id.isEmpty ||
        articleId is! String ||
        articleId.isEmpty ||
        kindRaw is! String ||
        quotedText is! String ||
        startOffset is! num ||
        endOffset is! num ||
        createdRaw is! String ||
        updatedRaw is! String) {
      return null;
    }

    final kind = ReadingAnnotationKind.values
        .where((k) => k.name == kindRaw)
        .firstOrNull;
    final created = DateTime.tryParse(createdRaw);
    final updated = DateTime.tryParse(updatedRaw);
    if (kind == null || created == null || updated == null) return null;

    final start = math.max(0, startOffset.toInt());
    final end = math.max(start, endOffset.toInt());
    final noteRaw = raw['note'];

    return ReadingAnnotation(
      id: id,
      articleId: articleId,
      kind: kind,
      quotedText: quotedText,
      note: noteRaw is String ? noteRaw : '',
      startOffset: start,
      endOffset: end,
      createdAt: created.toUtc(),
      updatedAt: updated.toUtc(),
    );
  }
}

/// One bounded reading session recorded on the device.
@immutable
class ReadingSessionRecord {
  const ReadingSessionRecord({
    required this.id,
    required this.articleId,
    required this.startedAt,
    required this.endedAt,
    required this.activeSeconds,
    required this.startFraction,
    required this.endFraction,
    this.wordsRead = 0,
  });

  final String id;
  final String articleId;
  final DateTime startedAt;
  final DateTime endedAt;
  final int activeSeconds;
  final double startFraction;
  final double endFraction;
  final int wordsRead;

  double get deltaFraction =>
      (endFraction.clamp(0.0, 1.0) - startFraction.clamp(0.0, 1.0)).clamp(
        0.0,
        1.0,
      );

  /// Estimated words per minute for this session, or `0` when duration is zero.
  double get wordsPerMinute {
    if (activeSeconds <= 0 || wordsRead <= 0) return 0;
    return wordsRead / (activeSeconds / 60.0);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'articleId': articleId,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'endedAt': endedAt.toUtc().toIso8601String(),
    'activeSeconds': math.max(0, activeSeconds),
    'startFraction': startFraction.clamp(0.0, 1.0),
    'endFraction': endFraction.clamp(0.0, 1.0),
    'wordsRead': math.max(0, wordsRead),
  };

  static ReadingSessionRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final articleId = raw['articleId'];
    final startedRaw = raw['startedAt'];
    final endedRaw = raw['endedAt'];
    final activeRaw = raw['activeSeconds'];
    final startFracRaw = raw['startFraction'];
    final endFracRaw = raw['endFraction'];
    if (id is! String ||
        id.isEmpty ||
        articleId is! String ||
        articleId.isEmpty ||
        startedRaw is! String ||
        endedRaw is! String ||
        activeRaw is! num ||
        startFracRaw is! num ||
        endFracRaw is! num) {
      return null;
    }

    final started = DateTime.tryParse(startedRaw);
    final ended = DateTime.tryParse(endedRaw);
    if (started == null || ended == null) return null;
    final wordsRaw = raw['wordsRead'];

    return ReadingSessionRecord(
      id: id,
      articleId: articleId,
      startedAt: started.toUtc(),
      endedAt: ended.toUtc(),
      activeSeconds: math.max(0, activeRaw.toInt()),
      startFraction: startFracRaw.toDouble().clamp(0.0, 1.0),
      endFraction: endFracRaw.toDouble().clamp(0.0, 1.0),
      wordsRead: wordsRaw is num ? math.max(0, wordsRaw.toInt()) : 0,
    );
  }
}

/// Aggregated reading progress for a single local article.
@immutable
class ArticleReadingProgress {
  const ArticleReadingProgress({
    required this.articleId,
    required this.furthestFraction,
    required this.totalActiveSeconds,
    required this.sessionCount,
    this.lastAnchor,
    this.completedAt,
    this.annotations = const <ReadingAnnotation>[],
  });

  final String articleId;
  final double furthestFraction;
  final int totalActiveSeconds;
  final int sessionCount;
  final ReadingAnchor? lastAnchor;
  final DateTime? completedAt;
  final List<ReadingAnnotation> annotations;

  bool get isCompleted => completedAt != null;
}

/// Multi-day reading consistency and volume metrics.
@immutable
class ReadingStreakSummary {
  const ReadingStreakSummary({
    required this.currentStreakDays,
    required this.longestStreakDays,
    required this.activeDaysCount,
    required this.totalActiveSeconds,
    required this.totalWordsRead,
    required this.averageWordsPerMinute,
    required this.completedArticlesCount,
    required this.dailySecondsByIsoDate,
  });

  final int currentStreakDays;
  final int longestStreakDays;
  final int activeDaysCount;
  final int totalActiveSeconds;
  final int totalWordsRead;
  final double averageWordsPerMinute;
  final int completedArticlesCount;
  final Map<String, int> dailySecondsByIsoDate;
}

/// Serializable snapshot of local reading sessions and annotations.
@immutable
class ReadingTrackerSnapshot {
  const ReadingTrackerSnapshot({
    required this.version,
    required this.sessions,
    required this.annotations,
    required this.anchorsByArticle,
  });

  static const int currentVersion = 1;

  final int version;
  final List<ReadingSessionRecord> sessions;
  final List<ReadingAnnotation> annotations;
  final Map<String, ReadingAnchor> anchorsByArticle;
}

/// Pure-Dart analytics, annotation, and snapshot engine for local reading
/// progress. Completely decoupled from storage or UI so it can be unit-tested
/// deterministically and plugged into any persistence backend.
abstract final class LocalReadingSessionTracker {
  /// Aggregates sessions, annotations, and saved anchors into per-article
  /// progress records.
  ///
  /// An article is considered completed once its [furthestFraction] reaches
  /// [completionThreshold] (default `0.92`).
  static Map<String, ArticleReadingProgress> summarizeByArticle({
    required Iterable<ReadingSessionRecord> sessions,
    Iterable<ReadingAnnotation> annotations = const <ReadingAnnotation>[],
    Map<String, ReadingAnchor> anchorsByArticle =
        const <String, ReadingAnchor>{},
    double completionThreshold = 0.92,
  }) {
    final sessionsByArticle = <String, List<ReadingSessionRecord>>{};
    for (final session in sessions) {
      sessionsByArticle
          .putIfAbsent(session.articleId, () => <ReadingSessionRecord>[])
          .add(session);
    }

    final annotationsByArticle = <String, List<ReadingAnnotation>>{};
    for (final annotation in annotations) {
      annotationsByArticle
          .putIfAbsent(annotation.articleId, () => <ReadingAnnotation>[])
          .add(annotation);
    }

    final allIds = <String>{
      ...sessionsByArticle.keys,
      ...annotationsByArticle.keys,
      ...anchorsByArticle.keys,
    };

    final result = <String, ArticleReadingProgress>{};
    for (final articleId in allIds) {
      final articleSessions = List<ReadingSessionRecord>.of(
        sessionsByArticle[articleId] ?? const <ReadingSessionRecord>[],
      )..sort((a, b) => a.startedAt.compareTo(b.startedAt));

      var furthest = 0.0;
      var totalSeconds = 0;
      DateTime? completedAt;
      ReadingAnchor? latestAnchor = anchorsByArticle[articleId]?.clamped();

      for (final s in articleSessions) {
        totalSeconds += math.max(0, s.activeSeconds);
        final peak = math.max(s.startFraction, s.endFraction).clamp(0.0, 1.0);
        if (peak > furthest) {
          furthest = peak;
        }
        if (completedAt == null && peak >= completionThreshold) {
          completedAt = s.endedAt.toUtc();
        }
        if (latestAnchor == null ||
            s.endedAt.isAfter(latestAnchor.recordedAt)) {
          latestAnchor = ReadingAnchor(
            scrollFraction: s.endFraction.clamp(0.0, 1.0),
            recordedAt: s.endedAt.toUtc(),
          );
        }
      }

      if (latestAnchor != null && latestAnchor.scrollFraction > furthest) {
        furthest = latestAnchor.scrollFraction;
        if (completedAt == null && furthest >= completionThreshold) {
          completedAt = latestAnchor.recordedAt;
        }
      }

      final sortedAnnotations = List<ReadingAnnotation>.of(
        annotationsByArticle[articleId] ?? const <ReadingAnnotation>[],
      )..sort((a, b) => a.startOffset.compareTo(b.startOffset));

      result[articleId] = ArticleReadingProgress(
        articleId: articleId,
        furthestFraction: furthest,
        totalActiveSeconds: totalSeconds,
        sessionCount: articleSessions.length,
        lastAnchor: latestAnchor,
        completedAt: completedAt,
        annotations: List<ReadingAnnotation>.unmodifiable(sortedAnnotations),
      );
    }

    return Map<String, ArticleReadingProgress>.unmodifiable(result);
  }

  /// Computes reading streaks and volume statistics anchored to [referenceDate]
  /// (UTC calendar day).
  ///
  /// Only days whose cumulative reading time is at least
  /// [minDailyActiveSeconds] count toward streaks.
  static ReadingStreakSummary computeStreak({
    required Iterable<ReadingSessionRecord> sessions,
    required DateTime referenceDate,
    int minDailyActiveSeconds = 60,
    double completionThreshold = 0.92,
  }) {
    final dailySeconds = <String, int>{};
    var totalSeconds = 0;
    var totalWords = 0;

    for (final session in sessions) {
      final sec = math.max(0, session.activeSeconds);
      totalSeconds += sec;
      totalWords += math.max(0, session.wordsRead);
      final dayKey = _isoDayUtc(session.startedAt);
      dailySeconds[dayKey] = (dailySeconds[dayKey] ?? 0) + sec;
    }

    final qualifyingDays =
        dailySeconds.entries
            .where((e) => e.value >= minDailyActiveSeconds)
            .map((e) => DateTime.parse('${e.key}T00:00:00Z'))
            .toList(growable: false)
          ..sort();

    // Longest streak across all qualifying days.
    var longest = 0;
    var run = 0;
    DateTime? prevDay;
    for (final day in qualifyingDays) {
      if (prevDay != null && day.difference(prevDay).inDays == 1) {
        run++;
      } else {
        run = 1;
      }
      if (run > longest) {
        longest = run;
      }
      prevDay = day;
    }

    // Current streak anchored at referenceDate (allowing today or yesterday to
    // keep the streak alive).
    final qualifyingSet = qualifyingDays.map(_isoDayUtc).toSet();
    final refDay = DateTime.utc(
      referenceDate.toUtc().year,
      referenceDate.toUtc().month,
      referenceDate.toUtc().day,
    );

    var current = 0;
    DateTime? cursor;
    if (qualifyingSet.contains(_isoDayUtc(refDay))) {
      cursor = refDay;
    } else {
      final yesterday = refDay.subtract(const Duration(days: 1));
      if (qualifyingSet.contains(_isoDayUtc(yesterday))) {
        cursor = yesterday;
      }
    }

    while (cursor != null && qualifyingSet.contains(_isoDayUtc(cursor))) {
      current++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    final byArticle = summarizeByArticle(
      sessions: sessions,
      completionThreshold: completionThreshold,
    );
    final completedCount = byArticle.values.where((p) => p.isCompleted).length;
    final avgWpm = totalSeconds > 0 && totalWords > 0
        ? totalWords / (totalSeconds / 60.0)
        : 0.0;

    return ReadingStreakSummary(
      currentStreakDays: current,
      longestStreakDays: longest,
      activeDaysCount: qualifyingDays.length,
      totalActiveSeconds: totalSeconds,
      totalWordsRead: totalWords,
      averageWordsPerMinute: avgWpm,
      completedArticlesCount: completedCount,
      dailySecondsByIsoDate: Map<String, int>.unmodifiable(dailySeconds),
    );
  }

  /// Extracts a human-readable context excerpt around `[startOffset, endOffset)`
  /// from [body], adding ellipses when clipped.
  static String extractContextExcerpt(
    String body, {
    required int startOffset,
    required int endOffset,
    int contextRadius = 24,
  }) {
    if (body.isEmpty) return '';
    final clampedStart = startOffset.clamp(0, body.length);
    final clampedEnd = endOffset.clamp(clampedStart, body.length);
    final windowStart = math.max(0, clampedStart - contextRadius);
    final windowEnd = math.min(body.length, clampedEnd + contextRadius);

    final prefix = windowStart > 0 ? '...' : '';
    final suffix = windowEnd < body.length ? '...' : '';
    final slice = body
        .substring(windowStart, windowEnd)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '$prefix$slice$suffix';
  }

  /// Encodes a [ReadingTrackerSnapshot] to deterministic JSON.
  static String encodeSnapshot(ReadingTrackerSnapshot snapshot) {
    final payload = <String, Object?>{
      'version': snapshot.version,
      'sessions': snapshot.sessions.map((s) => s.toJson()).toList(),
      'annotations': snapshot.annotations.map((a) => a.toJson()).toList(),
      'anchors': snapshot.anchorsByArticle.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Decodes a JSON snapshot, skipping corrupt individual entries rather than
  /// discarding the reader's entire history.
  static ReadingTrackerSnapshot decodeSnapshot(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return const ReadingTrackerSnapshot(
          version: ReadingTrackerSnapshot.currentVersion,
          sessions: <ReadingSessionRecord>[],
          annotations: <ReadingAnnotation>[],
          anchorsByArticle: <String, ReadingAnchor>{},
        );
      }

      final versionRaw = decoded['version'];
      final version = versionRaw is num
          ? versionRaw.toInt()
          : ReadingTrackerSnapshot.currentVersion;

      final sessions = <ReadingSessionRecord>[];
      final rawSessions = decoded['sessions'];
      if (rawSessions is List) {
        for (final item in rawSessions) {
          final parsed = ReadingSessionRecord.fromJson(item);
          if (parsed != null) sessions.add(parsed);
        }
      }

      final annotations = <ReadingAnnotation>[];
      final rawAnnotations = decoded['annotations'];
      if (rawAnnotations is List) {
        for (final item in rawAnnotations) {
          final parsed = ReadingAnnotation.fromJson(item);
          if (parsed != null) annotations.add(parsed);
        }
      }

      final anchors = <String, ReadingAnchor>{};
      final rawAnchors = decoded['anchors'];
      if (rawAnchors is Map) {
        for (final entry in rawAnchors.entries) {
          if (entry.key is! String) continue;
          final parsed = ReadingAnchor.fromJson(entry.value);
          if (parsed != null) anchors[entry.key as String] = parsed;
        }
      }

      return ReadingTrackerSnapshot(
        version: version,
        sessions: List<ReadingSessionRecord>.unmodifiable(sessions),
        annotations: List<ReadingAnnotation>.unmodifiable(annotations),
        anchorsByArticle: Map<String, ReadingAnchor>.unmodifiable(anchors),
      );
    } on FormatException {
      return const ReadingTrackerSnapshot(
        version: ReadingTrackerSnapshot.currentVersion,
        sessions: <ReadingSessionRecord>[],
        annotations: <ReadingAnnotation>[],
        anchorsByArticle: <String, ReadingAnchor>{},
      );
    }
  }

  static String _isoDayUtc(DateTime dt) {
    final utc = dt.toUtc();
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
