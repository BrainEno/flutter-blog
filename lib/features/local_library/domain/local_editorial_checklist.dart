import 'dart:math' as math;

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:belog/features/local_library/domain/local_markdown_linter.dart';
import 'package:flutter/foundation.dart';

/// Thematic area of an editorial pre-publication check.
enum EditorialCheckCategory { structure, typography, links, metadata, safety }

/// Outcome of an individual editorial check.
enum EditorialCheckStatus { pass, advisory, blocking }

/// A single evaluated pre-publication check item.
@immutable
class EditorialCheckItem {
  const EditorialCheckItem({
    required this.id,
    required this.category,
    required this.status,
    required this.title,
    required this.detail,
    required this.weight,
    this.isAutoFixable = false,
  });

  final String id;
  final EditorialCheckCategory category;
  final EditorialCheckStatus status;
  final String title;
  final String detail;

  /// Relative scoring weight used to compute the overall readiness score.
  final int weight;
  final bool isAutoFixable;
}

/// Unified pre-publication editorial readiness evaluation combining structural
/// analysis ([LocalDocumentAnalyzer]), Markdown linting ([LocalMarkdownLinter]),
/// and metadata completeness checks.
@immutable
class EditorialReadinessReport {
  const EditorialReadinessReport({
    required this.score,
    required this.items,
    required this.documentAnalysis,
    required this.lintReport,
  });

  /// Weighted readiness score in `[0, 100]`.
  final int score;
  final List<EditorialCheckItem> items;
  final LocalDocumentAnalysis documentAnalysis;
  final MarkdownLintReport lintReport;

  bool get isReadyToPublish => blockingCount == 0;

  int get blockingCount =>
      items.where((i) => i.status == EditorialCheckStatus.blocking).length;

  int get advisoryCount =>
      items.where((i) => i.status == EditorialCheckStatus.advisory).length;

  int get passedCount =>
      items.where((i) => i.status == EditorialCheckStatus.pass).length;

  bool get hasAutoFixableTypography => lintReport.appliedFixCount > 0;

  List<EditorialCheckItem> itemsForCategory(EditorialCheckCategory category) =>
      items.where((i) => i.category == category).toList(growable: false);
}

/// Evaluates whether a [LocalArticle] manuscript is structurally sound,
/// typographically clean, link-safe, and ready for publishing.
abstract final class LocalEditorialChecklist {
  /// Runs the full editorial checklist on [article] and returns a scored
  /// [EditorialReadinessReport].
  static EditorialReadinessReport evaluate(
    LocalArticle article, {
    MarkdownLintOptions lintOptions = const MarkdownLintOptions(),
  }) {
    final analysis = LocalDocumentAnalyzer.analyzeArticle(article);
    final lint = LocalMarkdownLinter.lint(article.body, options: lintOptions);
    final items = <EditorialCheckItem>[];

    // 1. Metadata: title presence & length.
    final trimmedTitle = article.title.trim();
    if (trimmedTitle.isEmpty) {
      items.add(
        const EditorialCheckItem(
          id: 'metadata.title',
          category: EditorialCheckCategory.metadata,
          status: EditorialCheckStatus.blocking,
          title: 'Article title',
          detail: 'Add a non-empty title before publishing.',
          weight: 15,
        ),
      );
    } else if (trimmedTitle.length > AppLimits.articleSummaryMaxLength) {
      items.add(
        EditorialCheckItem(
          id: 'metadata.title',
          category: EditorialCheckCategory.metadata,
          status: EditorialCheckStatus.blocking,
          title: 'Article title',
          detail:
              'Title exceeds ${AppLimits.articleSummaryMaxLength} characters (${trimmedTitle.length}).',
          weight: 15,
        ),
      );
    } else {
      items.add(
        const EditorialCheckItem(
          id: 'metadata.title',
          category: EditorialCheckCategory.metadata,
          status: EditorialCheckStatus.pass,
          title: 'Article title',
          detail: 'Title is present and within the length limit.',
          weight: 15,
        ),
      );
    }

    // 2. Metadata: tags.
    final cleanTags = article.tags
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (cleanTags.isEmpty) {
      items.add(
        const EditorialCheckItem(
          id: 'metadata.tags',
          category: EditorialCheckCategory.metadata,
          status: EditorialCheckStatus.advisory,
          title: 'Discovery tags',
          detail: 'Adding 1–3 tags helps readers discover this piece.',
          weight: 5,
        ),
      );
    } else if (cleanTags.length > AppLimits.articleMaxCategories) {
      items.add(
        EditorialCheckItem(
          id: 'metadata.tags',
          category: EditorialCheckCategory.metadata,
          status: EditorialCheckStatus.blocking,
          title: 'Discovery tags',
          detail:
              'Too many tags (${cleanTags.length} > ${AppLimits.articleMaxCategories}).',
          weight: 10,
        ),
      );
    } else {
      items.add(
        EditorialCheckItem(
          id: 'metadata.tags',
          category: EditorialCheckCategory.metadata,
          status: EditorialCheckStatus.pass,
          title: 'Discovery tags',
          detail: '${cleanTags.length} tag(s) attached.',
          weight: 5,
        ),
      );
    }

    // 3. Structure: non-empty body & block length bounds.
    final trimmedBody = article.body.trim();
    if (trimmedBody.isEmpty) {
      items.add(
        const EditorialCheckItem(
          id: 'structure.body',
          category: EditorialCheckCategory.structure,
          status: EditorialCheckStatus.blocking,
          title: 'Manuscript body',
          detail: 'Body is empty; add content before publishing.',
          weight: 20,
        ),
      );
    } else if (analysis.readiness.issues.any(
      (i) => i.code == ReadinessIssueCode.oversizedBlock,
    )) {
      items.add(
        const EditorialCheckItem(
          id: 'structure.body',
          category: EditorialCheckCategory.structure,
          status: EditorialCheckStatus.blocking,
          title: 'Manuscript body',
          detail: 'One or more paragraphs exceed the maximum block text limit.',
          weight: 20,
        ),
      );
    } else {
      items.add(
        EditorialCheckItem(
          id: 'structure.body',
          category: EditorialCheckCategory.structure,
          status: EditorialCheckStatus.pass,
          title: 'Manuscript body',
          detail:
              '${analysis.stats.paragraphCount} paragraph(s), ~${analysis.stats.estimatedReadingMinutes} min read.',
          weight: 20,
        ),
      );
    }

    // 4. Structure: balanced code fences.
    final unbalancedFences = lint.issuesForRule(
      MarkdownLintRule.unbalancedFence,
    );
    items.add(
      EditorialCheckItem(
        id: 'structure.fences',
        category: EditorialCheckCategory.structure,
        status: unbalancedFences.isEmpty
            ? EditorialCheckStatus.pass
            : EditorialCheckStatus.blocking,
        title: 'Balanced code blocks',
        detail: unbalancedFences.isEmpty
            ? 'All fenced code blocks are properly closed.'
            : unbalancedFences.first.message,
        weight: 10,
      ),
    );

    // 5. Structure: heading hierarchy.
    final headingJump = analysis.readiness.issues.any(
      (i) => i.code == ReadinessIssueCode.skippedHeadingLevel,
    );
    items.add(
      EditorialCheckItem(
        id: 'structure.headings',
        category: EditorialCheckCategory.structure,
        status: headingJump
            ? EditorialCheckStatus.advisory
            : EditorialCheckStatus.pass,
        title: 'Heading hierarchy',
        detail: headingJump
            ? 'Heading levels skip a tier (e.g., H1 directly to H3).'
            : 'Heading outline hierarchy is consistent.',
        weight: 10,
      ),
    );

    // 6. Typography: CJK-Latin spacing, heading space, list markers, whitespace.
    final autoFixableCount = lint.autoFixableCount;
    items.add(
      EditorialCheckItem(
        id: 'typography.lint',
        category: EditorialCheckCategory.typography,
        status: autoFixableCount == 0
            ? EditorialCheckStatus.pass
            : EditorialCheckStatus.advisory,
        title: 'Markdown typography',
        detail: autoFixableCount == 0
            ? 'Typography, spacing, and list markers are clean.'
            : '$autoFixableCount auto-fixable typography issue(s) found.',
        weight: 10,
        isAutoFixable: autoFixableCount > 0,
      ),
    );

    // 7. Links: broken references, unresolved/duplicate footnotes, empty targets.
    final brokenRefs = lint.issuesForRule(MarkdownLintRule.brokenReferenceLink);
    final unresolvedFn = lint.issuesForRule(
      MarkdownLintRule.unresolvedFootnote,
    );
    final duplicateFn = lint.issuesForRule(MarkdownLintRule.duplicateFootnote);
    final emptyLinks = lint.issuesForRule(MarkdownLintRule.emptyLinkTarget);
    final unusedRefs = lint.issuesForRule(
      MarkdownLintRule.unusedReferenceDefinition,
    );
    final linkBlockingTotal =
        brokenRefs.length + unresolvedFn.length + duplicateFn.length;
    final linkAdvisoryTotal = emptyLinks.length + unusedRefs.length;

    if (linkBlockingTotal > 0) {
      items.add(
        EditorialCheckItem(
          id: 'links.integrity',
          category: EditorialCheckCategory.links,
          status: EditorialCheckStatus.blocking,
          title: 'Links & footnotes',
          detail:
              '$linkBlockingTotal broken reference link(s) or footnote error(s).',
          weight: 15,
        ),
      );
    } else if (linkAdvisoryTotal > 0) {
      items.add(
        EditorialCheckItem(
          id: 'links.integrity',
          category: EditorialCheckCategory.links,
          status: EditorialCheckStatus.advisory,
          title: 'Links & footnotes',
          detail:
              '$linkAdvisoryTotal empty link target(s) or unused reference definition(s).',
          weight: 15,
        ),
      );
    } else {
      items.add(
        const EditorialCheckItem(
          id: 'links.integrity',
          category: EditorialCheckCategory.links,
          status: EditorialCheckStatus.pass,
          title: 'Links & footnotes',
          detail: 'All links, references, and footnotes resolve cleanly.',
          weight: 15,
        ),
      );
    }

    // 8. Safety: disallowed link schemes.
    final unsafeSchemes = lint.issuesForRule(MarkdownLintRule.unsafeLinkScheme);
    items.add(
      EditorialCheckItem(
        id: 'safety.schemes',
        category: EditorialCheckCategory.safety,
        status: unsafeSchemes.isEmpty
            ? EditorialCheckStatus.pass
            : EditorialCheckStatus.blocking,
        title: 'Link URL safety',
        detail: unsafeSchemes.isEmpty
            ? 'No disallowed URL schemes detected.'
            : '${unsafeSchemes.length} link(s) use a disallowed URL scheme.',
        weight: 15,
      ),
    );

    final score = _computeScore(items);

    return EditorialReadinessReport(
      score: score,
      items: List<EditorialCheckItem>.unmodifiable(items),
      documentAnalysis: analysis,
      lintReport: lint,
    );
  }

  static int _computeScore(List<EditorialCheckItem> items) {
    final totalWeight = items.fold<int>(0, (sum, i) => sum + i.weight);
    if (totalWeight == 0) return 100;
    var earned = 0.0;
    for (final item in items) {
      switch (item.status) {
        case EditorialCheckStatus.pass:
          earned += item.weight;
        case EditorialCheckStatus.advisory:
          earned += item.weight * 0.5;
        case EditorialCheckStatus.blocking:
          break;
      }
    }
    return math.max(0, math.min(100, ((earned / totalWeight) * 100).round()));
  }
}
