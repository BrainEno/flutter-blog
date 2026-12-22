import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_block_markdown.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:belog/l10n/app_localizations.dart';

/// What the device library would be given, from the article on screen.
///
/// The mapping answers one question per field: does this source have something
/// a device row cannot hold? Everything here comes from the article as it was
/// *read*, never from a fresh fetch - the caller resolved the article through its
/// own source, and re-reading it here would be a second answer to "what does this
/// article say".
///
/// [placeholderCount] is a scan of the rendered text against the marker list the
/// converter that wrote those markers exports
/// (`lib/features/blog/domain/notion/notion_block_markdown.dart`), so the two
/// cannot drift apart. The scan is text-level on purpose: a body the app rendered
/// is the only body this screen has ever seen, and a source whose reader writes no
/// placeholders produces a count of zero rather than a guess.
ArticleCopyDraft articleCopyDraft({
  required Blog blog,
  required ContentSource source,
}) => ArticleCopyDraft(
  origin: blog.ref,
  originNamespace: source.namespace,
  title: blog.title,
  body: blog.content,
  summary: blog.summary,
  tags: blog.tags,
  originUpdatedAt: blog.updatedAt,
  authoredAt: blog.authoredAt,
  placeholderCount: notionPlaceholderCount(blog.content),
  hasCover: blog.imageUrl.trim().isNotEmpty,
  hasAuthor:
      (blog.posterName ?? '').trim().isNotEmpty ||
      blog.posterId.trim().isNotEmpty,
  categoryCount: blog.categories.length,
  hadStructuredBody: blog.document != null,
);

/// The lines that say what a copy cannot carry, in the reader's language.
///
/// Built from the plan's codes rather than from the article, so a sentence can
/// only be shown for a loss the plan actually found - and a new loss code has to
/// get a sentence here before the app compiles, because this switch is exhaustive.
List<String> localCopyLossLines(
  AppLocalizations l10n,
  LocalArticleCopyPlan plan,
) => [
  for (final code in plan.losses)
    switch (code) {
      LocalArticleCopyLossCodes.author => l10n.localCopyLossAuthor,
      LocalArticleCopyLossCodes.cover => l10n.localCopyLossCover,
      LocalArticleCopyLossCodes.placeholders => l10n.localCopyLossPlaceholders(
        plan.placeholderCount,
      ),
      LocalArticleCopyLossCodes.categories => l10n.localCopyLossCategories(
        plan.categoryCount,
      ),
      LocalArticleCopyLossCodes.structuredBody => l10n.localCopyLossStructured,
      _ => l10n.localCopyUnknowable,
    },
];

/// What a finished copy means, said once.
///
/// A refusal outranks the plan's kind: the plan said what it would do, the store
/// said it could not. Both answers are true and the reader needs the second one.
String localCopyOutcome(AppLocalizations l10n, LocalArticleCopyReport report) {
  if (report.failureCode != null) return l10n.localCopyFailure;
  return switch (report.kind) {
    LocalArticleCopyKind.create ||
    LocalArticleCopyKind.recreate => l10n.localCopyDoneCreated,
    LocalArticleCopyKind.refresh => l10n.localCopyDoneRefreshed,
    LocalArticleCopyKind.unchanged => l10n.localCopyDoneUnchanged,
    LocalArticleCopyKind.conflict => l10n.localCopyConflict,
  };
}
