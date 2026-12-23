import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_collection_organizer.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';

/// Configuration for compiling multiple [LocalArticle] items into a single
/// structured Markdown anthology.
class AnthologyCompileOptions {
  const AnthologyCompileOptions({
    required this.title,
    this.subtitle = '',
    this.orderMode = SeriesOrderMode.chronological,
    this.includeTableOfContents = true,
    this.includeMetadataHeaders = true,
    this.includeReadingStats = true,
    this.groupByFolder = false,
  });

  final String title;
  final String subtitle;
  final SeriesOrderMode orderMode;
  final bool includeTableOfContents;
  final bool includeMetadataHeaders;
  final bool includeReadingStats;
  final bool groupByFolder;
}

/// Entry recorded in the compiled anthology table of contents.
class AnthologyTocEntry {
  const AnthologyTocEntry({
    required this.articleId,
    required this.title,
    required this.anchorSlug,
    required this.wordUnits,
    required this.readingMinutes,
    this.folder,
  });

  final String articleId;
  final String title;
  final String anchorSlug;
  final int wordUnits;
  final int readingMinutes;
  final String? folder;
}

/// Output of [LocalAnthologyCompiler.compile].
class CompiledAnthology {
  const CompiledAnthology({
    required this.markdown,
    required this.tocEntries,
    required this.totalWordUnits,
    required this.totalReadingMinutes,
    required this.articleCount,
  });

  final String markdown;
  final List<AnthologyTocEntry> tocEntries;
  final int totalWordUnits;
  final int totalReadingMinutes;
  final int articleCount;
}

/// Pure-Dart compiler that turns a selection of [LocalArticle]s into a clean,
/// publication-grade Markdown anthology with deterministic anchors and stats.
abstract final class LocalAnthologyCompiler {
  static CompiledAnthology compile(
    List<LocalArticle> articles, {
    required AnthologyCompileOptions options,
  }) {
    if (articles.isEmpty) {
      final header = StringBuffer()..writeln('# ${options.title.trim()}');
      if (options.subtitle.trim().isNotEmpty) {
        header
          ..writeln()
          ..writeln('> ${options.subtitle.trim()}');
      }
      return CompiledAnthology(
        markdown: header.toString().trimRight(),
        tocEntries: const [],
        totalWordUnits: 0,
        totalReadingMinutes: 0,
        articleCount: 0,
      );
    }

    final ordered = _orderArticles(articles, options);
    final slugCounts = <String, int>{};
    final tocEntries = <AnthologyTocEntry>[];
    final bodySections = <String>[];

    var totalWords = 0;
    var totalMinutes = 0;

    for (final article in ordered) {
      final stats = LocalDocumentAnalyzer.computeStats(article.body);
      totalWords += stats.totalWordUnits;
      totalMinutes += stats.estimatedReadingMinutes;

      final safeTitle = article.title.trim().isEmpty
          ? 'Untitled'
          : article.title.trim();
      final baseSlug = _slugFor(safeTitle);
      final count = (slugCounts[baseSlug] ?? 0) + 1;
      slugCounts[baseSlug] = count;
      final anchor = count == 1 ? baseSlug : '$baseSlug-$count';

      tocEntries.add(
        AnthologyTocEntry(
          articleId: article.id,
          title: safeTitle,
          anchorSlug: anchor,
          wordUnits: stats.totalWordUnits,
          readingMinutes: stats.estimatedReadingMinutes,
          folder: article.folder,
        ),
      );

      final section = StringBuffer()..writeln('## $safeTitle');
      if (options.includeMetadataHeaders) {
        final metaParts = <String>[];
        if (article.authoredAt != null) {
          final d = article.authoredAt!.toUtc();
          final y = d.year.toString().padLeft(4, '0');
          final m = d.month.toString().padLeft(2, '0');
          final day = d.day.toString().padLeft(2, '0');
          metaParts.add('$y-$m-$day');
        }
        if ((article.folder ?? '').trim().isNotEmpty) {
          metaParts.add(article.folder!.trim());
        }
        if (article.tags.isNotEmpty) {
          metaParts.add(article.tags.map((t) => '#$t').join(' '));
        }
        if (options.includeReadingStats && stats.totalWordUnits > 0) {
          metaParts.add(
            '${stats.totalWordUnits} units · ${stats.estimatedReadingMinutes} min',
          );
        }
        if (metaParts.isNotEmpty) {
          section
            ..writeln()
            ..writeln('_${metaParts.join(' | ')}_');
        }
      }

      if (article.summary.trim().isNotEmpty) {
        section
          ..writeln()
          ..writeln('> ${article.summary.trim()}');
      }

      final shiftedBody = _shiftHeadingsDown(article.body.trim());
      if (shiftedBody.isNotEmpty) {
        section
          ..writeln()
          ..writeln(shiftedBody);
      }

      bodySections.add(section.toString().trimRight());
    }

    final output = StringBuffer()..writeln('# ${options.title.trim()}');
    if (options.subtitle.trim().isNotEmpty) {
      output
        ..writeln()
        ..writeln('> ${options.subtitle.trim()}');
    }

    if (options.includeReadingStats) {
      output
        ..writeln()
        ..writeln(
          '_Articles: ${ordered.length} · Total units: $totalWords · '
          'Estimated reading time: $totalMinutes min_',
        );
    }

    if (options.includeTableOfContents) {
      output
        ..writeln()
        ..writeln('## Contents')
        ..writeln();
      for (var i = 0; i < tocEntries.length; i++) {
        final entry = tocEntries[i];
        output.writeln('${i + 1}. [${entry.title}](#${entry.anchorSlug})');
      }
    }

    for (final section in bodySections) {
      output
        ..writeln()
        ..writeln('---')
        ..writeln()
        ..writeln(section);
    }

    return CompiledAnthology(
      markdown: output.toString().trimRight(),
      tocEntries: List.unmodifiable(tocEntries),
      totalWordUnits: totalWords,
      totalReadingMinutes: totalMinutes,
      articleCount: ordered.length,
    );
  }

  static List<LocalArticle> _orderArticles(
    List<LocalArticle> articles,
    AnthologyCompileOptions options,
  ) {
    if (options.groupByFolder) {
      final groups = LocalCollectionOrganizer.groupByFolder(
        articles,
        orderMode: options.orderMode,
      );
      return [for (final group in groups) ...group.articles];
    }

    final copy = [...articles];
    copy.sort((a, b) {
      switch (options.orderMode) {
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
    });
    return copy;
  }

  /// Shifts Markdown headings down by 1 level (clamped at H6) outside fenced
  /// code blocks so article subheadings nest cleanly under the H2 article title.
  static String _shiftHeadingsDown(String markdown) {
    if (markdown.isEmpty) return '';
    final lines = markdown
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n');
    final fencePattern = RegExp(r'^(`{3,}|~{3,})');
    final headingPattern = RegExp(r'^(#{1,6})(\s+.*)$');

    var inFence = false;
    String? fenceChar;
    final result = <String>[];

    for (final line in lines) {
      final trimmed = line.trim();
      final fenceMatch = fencePattern.firstMatch(trimmed);
      if (fenceMatch != null) {
        final marker = fenceMatch.group(1)!;
        if (!inFence) {
          inFence = true;
          fenceChar = marker[0];
        } else if (fenceChar == marker[0] && trimmed == marker) {
          inFence = false;
          fenceChar = null;
        }
        result.add(line);
        continue;
      }

      if (!inFence) {
        final headingMatch = headingPattern.firstMatch(line);
        if (headingMatch != null) {
          final hashes = headingMatch.group(1)!;
          final rest = headingMatch.group(2)!;
          final nextLevel = (hashes.length + 1).clamp(2, 6);
          result.add('${'#' * nextLevel}$rest');
          continue;
        }
      }

      result.add(line);
    }
    return result.join('\n');
  }

  static String _slugFor(String title) {
    final outline = LocalDocumentAnalyzer.extractOutline('# $title');
    if (outline.flat.isNotEmpty) return outline.flat.first.slug;
    return 'article';
  }
}
