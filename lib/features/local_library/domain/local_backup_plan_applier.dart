import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/domain/local_backup_diff_planner.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';

/// A single refusal recorded while applying a [BackupImportPlan].
class BackupPlanRefusal {
  const BackupPlanRefusal({required this.article, required this.code});

  final LocalArticle article;
  final String code;
}

/// Summary returned by [applyBackupImportPlan].
class BackupPlanApplyReport {
  const BackupPlanApplyReport({
    required this.added,
    required this.updated,
    required this.pendingReview,
    this.failures = const [],
  });

  final int added;
  final int updated;
  final int pendingReview;
  final List<BackupPlanRefusal> failures;

  bool get clean => failures.isEmpty;
}

/// Persists every ready item in a [BackupImportPlan] against [repository].
///
/// Honors optimistic concurrency (`expectedRevision`) for overwrites and
/// generates valid device IDs (`LocalArticleIds.generate`) for copies so no
/// existing draft is silently overwritten or rejected by storage validation.
Future<BackupPlanApplyReport> applyBackupImportPlan({
  required BackupImportPlan plan,
  required LocalArticleRepository repository,
  DateTime Function()? clock,
  String Function(LocalArticle incoming, DateTime now)? generateCopyId,
}) async {
  final now = (clock ?? DateTime.now)();
  String nextCopyId(LocalArticle incoming) =>
      generateCopyId?.call(incoming, now) ??
      LocalArticleIds.fromDigest(
        '${incoming.id}|backup-copy|${now.toUtc().microsecondsSinceEpoch}|${incoming.title}|${incoming.body}',
      );

  var added = 0;
  var updated = 0;
  var pendingReview = 0;
  final failures = <BackupPlanRefusal>[];

  for (final item in plan.items) {
    switch (item.action) {
      case BackupArticleAction.insertNew:
        final result = await repository.create(item.incoming);
        result.fold(
          (Failure failure) => failures.add(
            BackupPlanRefusal(
              article: item.incoming,
              code: failure.code ?? LocalArticleFailureCodes.storage,
            ),
          ),
          (_) => added++,
        );

      case BackupArticleAction.overwriteExisting:
        final existing = item.existing!;
        final replacement = existing.copyWith(
          title: item.incoming.title,
          body: item.incoming.body,
          summary: item.incoming.summary,
          tags: List<String>.unmodifiable(item.incoming.tags),
          folder: item.incoming.folder,
          clearFolder: item.incoming.folder == null,
          authoredAt: item.incoming.authoredAt,
          clearAuthoredAt: item.incoming.authoredAt == null,
          updatedAt: now,
        );
        final result = await repository.commit(
          replacement,
          expectedRevision: existing.revision,
        );
        result.fold(
          (Failure failure) => failures.add(
            BackupPlanRefusal(
              article: item.incoming,
              code: failure.code ?? LocalArticleFailureCodes.storage,
            ),
          ),
          (_) => updated++,
        );

      case BackupArticleAction.importAsCopy:
        final copy = LocalArticle(
          id: nextCopyId(item.incoming),
          title: '${item.incoming.title} (Backup Copy)',
          body: item.incoming.body,
          summary: item.incoming.summary,
          tags: List<String>.unmodifiable(item.incoming.tags),
          folder: item.incoming.folder,
          createdAt: now,
          updatedAt: now,
          authoredAt: item.incoming.authoredAt,
          revision: 0,
        );
        final result = await repository.create(copy);
        result.fold(
          (Failure failure) => failures.add(
            BackupPlanRefusal(
              article: copy,
              code: failure.code ?? LocalArticleFailureCodes.storage,
            ),
          ),
          (_) => added++,
        );

      case BackupArticleAction.needsReview:
        pendingReview++;

      case BackupArticleAction.unchanged:
      case BackupArticleAction.skipCollision:
        break;
    }
  }

  return BackupPlanApplyReport(
    added: added,
    updated: updated,
    pendingReview: pendingReview,
    failures: List<BackupPlanRefusal>.unmodifiable(failures),
  );
}

/// Persists a resolved [ConflictResolutionPlan] against [repository].
///
/// Returns `null` on success, or the [Failure] if the repository refused the
/// write (for example, a concurrent revision bump).
Future<Failure?> applyConflictResolutionPlan({
  required LocalArticleConflict conflict,
  required ConflictResolutionPlan plan,
  required LocalArticleRepository repository,
}) async {
  switch (plan.choice) {
    case ConflictResolutionChoice.keepPersisted:
      return null;

    case ConflictResolutionChoice.keepBothAsCopy:
      final copy = plan.secondaryCopy;
      if (copy == null) return null;
      final result = await repository.create(copy);
      return result.fold((failure) => failure, (_) => null);

    case ConflictResolutionChoice.keepIncoming:
    case ConflictResolutionChoice.mergeByHunk:
      final result = await repository.commit(
        plan.primaryArticle,
        expectedRevision: conflict.persisted.revision,
      );
      return result.fold((failure) => failure, (_) => null);
  }
}
