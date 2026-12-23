import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';

/// How a backup import should handle an article whose `id` already exists in
/// the device library with different content.
enum BackupCollisionPolicy {
  /// Leave existing local rows untouched and skip colliding backup rows.
  skipExisting,

  /// Overwrite an existing row only when the backup row has a strictly newer
  /// `updatedAt` timestamp; otherwise skip it.
  overwriteNewerOnly,

  /// Keep the existing local row untouched and import the backup row as a new
  /// article copy so no writing is lost.
  keepBothAsCopy,

  /// Flag every divergent collision for explicit author review using
  /// [LocalArticleConflict] rather than applying an automatic decision.
  requireManualReview,
}

/// Planned action for a single article inside a [BackupImportPlan].
enum BackupArticleAction {
  /// Article does not exist locally yet and will be inserted.
  insertNew,

  /// Article already exists locally with identical content; no write needed.
  unchanged,

  /// Existing article will be replaced by the incoming backup row.
  overwriteExisting,

  /// Existing article will be kept and the incoming row skipped.
  skipCollision,

  /// Existing article will be kept and the incoming row inserted under a copy id.
  importAsCopy,

  /// Content diverged and requires manual conflict resolution.
  needsReview,
}

/// Dry-run decision for one incoming article from a JSON backup.
class BackupImportItem {
  const BackupImportItem({
    required this.incoming,
    required this.action,
    this.existing,
    this.conflict,
    this.plannedCopyId,
  });

  final LocalArticle incoming;
  final BackupArticleAction action;
  final LocalArticle? existing;
  final LocalArticleConflict? conflict;
  final String? plannedCopyId;
}

/// High-level integrity and provenance summary of a decoded backup file.
class BackupIntegrityAudit {
  const BackupIntegrityAudit({
    required this.formatVersion,
    required this.checksumState,
    required this.articleCount,
    required this.articlesWithAuthoredDate,
    required this.uniqueFolders,
    required this.uniqueTags,
  });

  final int formatVersion;
  final LocalArticleBackupChecksum checksumState;
  final int articleCount;
  final int articlesWithAuthoredDate;
  final int uniqueFolders;
  final int uniqueTags;

  bool get isChecksumVerified =>
      checksumState == LocalArticleBackupChecksum.verified;
}

/// Complete, non-destructive dry-run plan for restoring a [LocalArticleBackup]
/// into the current device library.
class BackupImportPlan {
  const BackupImportPlan({
    required this.audit,
    required this.policy,
    required this.items,
  });

  final BackupIntegrityAudit audit;
  final BackupCollisionPolicy policy;
  final List<BackupImportItem> items;

  int countFor(BackupArticleAction action) =>
      items.where((item) => item.action == action).length;

  int get insertCount => countFor(BackupArticleAction.insertNew);
  int get unchangedCount => countFor(BackupArticleAction.unchanged);
  int get overwriteCount => countFor(BackupArticleAction.overwriteExisting);
  int get skipCount => countFor(BackupArticleAction.skipCollision);
  int get copyCount => countFor(BackupArticleAction.importAsCopy);
  int get reviewCount => countFor(BackupArticleAction.needsReview);

  bool get hasPendingReviews => reviewCount > 0;

  /// All articles that can be safely written immediately according to [policy]
  /// (excluding unchanged, skipped, and manual-review items).
  List<LocalArticle> materializeReadyWrites({
    required DateTime now,
    String copyTitleSuffix = ' (Backup Copy)',
  }) {
    final writes = <LocalArticle>[];
    for (final item in items) {
      switch (item.action) {
        case BackupArticleAction.insertNew:
          writes.add(item.incoming);
        case BackupArticleAction.overwriteExisting:
          final existing = item.existing!;
          writes.add(
            existing.copyWith(
              title: item.incoming.title,
              body: item.incoming.body,
              summary: item.incoming.summary,
              tags: List<String>.unmodifiable(item.incoming.tags),
              folder: item.incoming.folder,
              clearFolder: item.incoming.folder == null,
              authoredAt: item.incoming.authoredAt,
              clearAuthoredAt: item.incoming.authoredAt == null,
              updatedAt: now,
              revision: existing.revision + 1,
            ),
          );
        case BackupArticleAction.importAsCopy:
          final copyId =
              item.plannedCopyId ??
              '${item.incoming.id}-backup-${now.toUtc().millisecondsSinceEpoch}';
          writes.add(
            LocalArticle(
              id: copyId,
              title: '${item.incoming.title}$copyTitleSuffix',
              body: item.incoming.body,
              summary: item.incoming.summary,
              tags: List<String>.unmodifiable(item.incoming.tags),
              folder: item.incoming.folder,
              createdAt: now,
              updatedAt: now,
              authoredAt: item.incoming.authoredAt,
              revision: 0,
            ),
          );
        case BackupArticleAction.unchanged:
        case BackupArticleAction.skipCollision:
        case BackupArticleAction.needsReview:
          break;
      }
    }
    return List.unmodifiable(writes);
  }
}

/// Pure-Dart planner that audits a decoded [LocalArticleBackup] and computes
/// exact, non-destructive import actions against existing device rows.
abstract final class LocalBackupDiffPlanner {
  static BackupIntegrityAudit auditBackup(LocalArticleBackup backup) {
    final folders = <String>{};
    final tags = <String>{};
    var authoredCount = 0;

    for (final article in backup.articles) {
      if (article.authoredAt != null) authoredCount++;
      final folder = article.folder?.trim() ?? '';
      if (folder.isNotEmpty) folders.add(folder);
      for (final tag in article.tags) {
        final clean = tag.trim();
        if (clean.isNotEmpty) tags.add(clean);
      }
    }

    return BackupIntegrityAudit(
      formatVersion: backup.version,
      checksumState: backup.checksumState,
      articleCount: backup.articles.length,
      articlesWithAuthoredDate: authoredCount,
      uniqueFolders: folders.length,
      uniqueTags: tags.length,
    );
  }

  static BackupImportPlan plan({
    required LocalArticleBackup backup,
    required List<LocalArticle> existingArticles,
    required BackupCollisionPolicy policy,
  }) {
    final audit = auditBackup(backup);
    final byId = <String, LocalArticle>{
      for (final article in existingArticles) article.id: article,
    };

    final items = <BackupImportItem>[];
    var copyCounter = 0;

    for (final incoming in backup.articles) {
      final existing = byId[incoming.id];
      if (existing == null) {
        items.add(
          BackupImportItem(
            incoming: incoming,
            action: BackupArticleAction.insertNew,
          ),
        );
        continue;
      }

      final conflict = LocalConflictResolver.analyze(
        persisted: existing,
        incoming: incoming,
      );

      if (!conflict.hasAnyDifference) {
        items.add(
          BackupImportItem(
            incoming: incoming,
            existing: existing,
            action: BackupArticleAction.unchanged,
          ),
        );
        continue;
      }

      switch (policy) {
        case BackupCollisionPolicy.skipExisting:
          items.add(
            BackupImportItem(
              incoming: incoming,
              existing: existing,
              conflict: conflict,
              action: BackupArticleAction.skipCollision,
            ),
          );
        case BackupCollisionPolicy.overwriteNewerOnly:
          final incomingIsNewer = incoming.updatedAt.isAfter(
            existing.updatedAt,
          );
          items.add(
            BackupImportItem(
              incoming: incoming,
              existing: existing,
              conflict: conflict,
              action: incomingIsNewer
                  ? BackupArticleAction.overwriteExisting
                  : BackupArticleAction.skipCollision,
            ),
          );
        case BackupCollisionPolicy.keepBothAsCopy:
          copyCounter++;
          items.add(
            BackupImportItem(
              incoming: incoming,
              existing: existing,
              conflict: conflict,
              action: BackupArticleAction.importAsCopy,
              plannedCopyId: '${incoming.id}-backup-$copyCounter',
            ),
          );
        case BackupCollisionPolicy.requireManualReview:
          items.add(
            BackupImportItem(
              incoming: incoming,
              existing: existing,
              conflict: conflict,
              action: BackupArticleAction.needsReview,
            ),
          );
      }
    }

    return BackupImportPlan(
      audit: audit,
      policy: policy,
      items: List.unmodifiable(items),
    );
  }
}
