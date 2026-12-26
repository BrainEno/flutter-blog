import 'package:belog/features/local_library/presentation/anthology_export_sheet.dart';
import 'package:belog/features/local_library/presentation/backup_import_preview_sheet.dart';
import 'package:belog/features/local_library/presentation/conflict_resolution_sheet.dart';
import 'package:belog/features/local_library/presentation/document_outline_sheet.dart';
import 'package:belog/features/local_library/presentation/document_stats_sheet.dart';
import 'package:belog/features/local_library/presentation/duplicate_review_sheet.dart';
import 'package:belog/features/local_library/presentation/editorial_readiness_sheet.dart';
import 'package:belog/l10n/app_localizations.dart';

/// Builds localized labels for [LocalDocumentOutlineSheet].
DocumentOutlineLabels documentOutlineLabels(AppLocalizations l10n) =>
    DocumentOutlineLabels(
      title: l10n.localIntelOutlineTitle,
      emptyMessage: l10n.localIntelOutlineEmpty,
      linePrefix: l10n.localIntelOutlineLinePrefix,
    );

/// Builds localized labels for [LocalDocumentStatsSheet].
DocumentStatsLabels documentStatsLabels(AppLocalizations l10n) =>
    DocumentStatsLabels(
      title: l10n.localIntelStatsTitle,
      metricsSectionTitle: l10n.localIntelStatsMetricsSection,
      readinessSectionTitle: l10n.localIntelStatsReadinessSection,
      readyBadgeLabel: l10n.localIntelStatsReadyBadge,
      needsAttentionBadgeLabel: l10n.localIntelStatsNeedsAttentionBadge,
      noIssuesMessage: l10n.localIntelStatsNoIssues,
      wordUnitsLabel: l10n.localIntelStatsWordUnits,
      cjkCharsLabel: l10n.localIntelStatsCjkChars,
      latinWordsLabel: l10n.localIntelStatsLatinWords,
      readingTimeLabel: l10n.localIntelStatsReadingTime,
      paragraphsLabel: l10n.localIntelStatsParagraphs,
      headingsLabel: l10n.localIntelStatsHeadings,
      codeBlocksLabel: l10n.localIntelStatsCodeBlocks,
      quotesLabel: l10n.localIntelStatsQuotes,
      imagesLabel: l10n.localIntelStatsImages,
      linksLabel: l10n.localIntelStatsLinks,
      minutesUnit: l10n.localIntelMinutesUnit,
    );

/// Builds localized labels for [EditorialReadinessSheet].
EditorialReadinessLabels editorialReadinessLabels(AppLocalizations l10n) =>
    EditorialReadinessLabels(
      title: l10n.localIntelReadinessTitle,
      subtitle: l10n.localIntelReadinessSubtitle,
      readyBadge: l10n.localIntelReadinessReadyBadge,
      blockedBadge: l10n.localIntelReadinessBlockedBadge,
      allCategoriesLabel: l10n.localIntelReadinessCategoryAll,
      structureLabel: l10n.localIntelReadinessCategoryStructure,
      typographyLabel: l10n.localIntelReadinessCategoryTypography,
      linksLabel: l10n.localIntelReadinessCategoryLinks,
      metadataLabel: l10n.localIntelReadinessCategoryMetadata,
      safetyLabel: l10n.localIntelReadinessCategorySafety,
      passBadge: l10n.localIntelReadinessStatusPass,
      advisoryBadge: l10n.localIntelReadinessStatusAdvisory,
      blockingBadge: l10n.localIntelReadinessStatusBlocking,
      applyAutoFixesAction: l10n.localIntelReadinessApplyFixes,
      closeAction: l10n.actionClose,
      noItemsInCategoryMessage: l10n.localIntelReadinessEmptyCategory,
    );

/// Builds localized labels for [AnthologyExportSheet].
AnthologyExportLabels anthologyExportLabels(AppLocalizations l10n) =>
    AnthologyExportLabels(
      title: l10n.localIntelAnthologyTitle,
      subtitle: l10n.localIntelAnthologySubtitle,
      orderSectionTitle: l10n.localIntelAnthologyOrderSection,
      optionsSectionTitle: l10n.localIntelAnthologyOptionsSection,
      previewSectionTitle: l10n.localIntelAnthologyPreviewSection,
      orderUpdatedDesc: l10n.localIntelAnthologyOrderUpdated,
      orderAuthoredAsc: l10n.localIntelAnthologyOrderChronological,
      orderTitleAsc: l10n.localIntelAnthologyOrderAlphabetical,
      includeTocLabel: l10n.localIntelAnthologyIncludeToc,
      includeMetadataLabel: l10n.localIntelAnthologyIncludeMetadata,
      includeStatsLabel: l10n.localIntelAnthologyIncludeStats,
      groupByFolderLabel: l10n.localIntelAnthologyGroupByFolder,
      articlesCountLabel: l10n.localIntelAnthologyArticlesCount,
      wordsCountLabel: l10n.localIntelStatsWordUnits,
      readingTimeLabel: l10n.localIntelStatsReadingTime,
      minutesUnit: l10n.localIntelMinutesUnit,
      exportAction: l10n.localIntelAnthologyExportAction,
      cancelAction: l10n.actionCancel,
      emptyArticlesMessage: l10n.localIntelAnthologyEmpty,
    );

/// Builds localized labels for [BackupImportPreviewSheet].
BackupImportPreviewLabels backupImportPreviewLabels(AppLocalizations l10n) =>
    BackupImportPreviewLabels(
      title: l10n.localIntelBackupPreviewTitle,
      subtitle: l10n.localIntelBackupPreviewSubtitle,
      checksumVerifiedLabel: l10n.localIntelBackupChecksumVerified,
      checksumUnverifiedLabel: l10n.localIntelBackupChecksumUnverified,
      policySectionTitle: l10n.localIntelBackupPolicySection,
      summarySectionTitle: l10n.localIntelBackupSummarySection,
      itemsSectionTitle: l10n.localIntelBackupItemsSection,
      skipExistingLabel: l10n.localIntelBackupPolicySkip,
      overwriteNewerLabel: l10n.localIntelBackupPolicyOverwriteNewer,
      keepBothLabel: l10n.localIntelBackupPolicyKeepBoth,
      manualReviewLabel: l10n.localIntelBackupPolicyManual,
      insertNewLabel: l10n.localIntelBackupActionNew,
      overwriteLabel: l10n.localIntelBackupActionOverwrite,
      copyLabel: l10n.localIntelBackupActionCopy,
      skipLabel: l10n.localIntelBackupActionSkip,
      unchangedLabel: l10n.localIntelBackupActionUnchanged,
      reviewLabel: l10n.localIntelBackupActionReview,
      confirmAction: l10n.localIntelBackupConfirmAction,
      cancelAction: l10n.actionCancel,
      emptyBackupMessage: l10n.localIntelBackupEmpty,
    );

/// Builds localized labels for [LocalConflictResolutionSheet].
ConflictResolutionLabels conflictResolutionLabels(AppLocalizations l10n) =>
    ConflictResolutionLabels(
      title: l10n.localIntelConflictTitle,
      subtitle: l10n.localIntelConflictSubtitle,
      metadataSectionTitle: l10n.localIntelConflictMetadataSection,
      bodySectionTitle: l10n.localIntelConflictBodySection,
      noDifferencesMessage: l10n.localIntelConflictNoDiff,
      persistedLabel: l10n.localIntelConflictPersisted,
      incomingLabel: l10n.localIntelConflictIncoming,
      bothLabel: l10n.localIntelConflictBoth,
      keepPersistedAction: l10n.localIntelConflictKeepPersisted,
      keepIncomingAction: l10n.localIntelConflictKeepIncoming,
      keepBothCopyAction: l10n.localIntelConflictKeepBothCopy,
      applyMergeAction: l10n.localIntelConflictApplyMerge,
    );

/// Builds localized labels for [DuplicateReviewSheet].
DuplicateReviewLabels duplicateReviewLabels(AppLocalizations l10n) =>
    DuplicateReviewLabels(
      title: l10n.localIntelDuplicateTitle,
      subtitle: l10n.localIntelDuplicateSubtitle,
      noDuplicatesMessage: l10n.localIntelDuplicateEmpty,
      exactMatchBadge: l10n.localIntelDuplicateExactBadge,
      nearMatchBadge: l10n.localIntelDuplicateNearBadge,
      inspectPairAction: l10n.localIntelDuplicateInspectPair,
      closeAction: l10n.actionClose,
      untitledLabel: l10n.localEditorUntitled,
    );

/// Computes the 0-based UTF-16 character offset at the start of 1-based
/// [lineNumber] inside [text], clamped to `[0, text.length]`.
int offsetForLineNumber(String text, int lineNumber) {
  if (lineNumber <= 1 || text.isEmpty) return 0;
  var currentLine = 1;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      currentLine++;
      if (currentLine == lineNumber) {
        return i + 1;
      }
    }
  }
  return text.length;
}
