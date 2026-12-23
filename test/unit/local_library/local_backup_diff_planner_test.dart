import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_backup_diff_planner.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _row({
  required String id,
  required String title,
  required String body,
  List<String> tags = const [],
  String? folder,
  DateTime? updatedAt,
  DateTime? authoredAt,
  int revision = 1,
}) {
  final base = DateTime.utc(2026, 12, 1);
  return LocalArticle(
    id: id,
    title: title,
    body: body,
    tags: tags,
    folder: folder,
    createdAt: base,
    updatedAt: updatedAt ?? base,
    authoredAt: authoredAt,
    revision: revision,
  );
}

void main() {
  group('LocalBackupDiffPlanner', () {
    test('audits verified v3 backup metadata accurately', () {
      final exported = [
        _row(
          id: 'local:00000000000000000000000000000001',
          title: 'First',
          body: 'Body 1',
          tags: const ['essay', 'art'],
          folder: 'essays',
          authoredAt: DateTime.utc(2026, 11, 1),
        ),
        _row(
          id: 'local:00000000000000000000000000000002',
          title: 'Second',
          body: 'Body 2',
          tags: const ['art'],
          folder: 'notes',
        ),
      ];
      final raw = LocalArticleCodec.encodeBackup(
        exported,
        DateTime.utc(2026, 12, 20),
      );
      final decoded = LocalArticleCodec.decodeBackup(raw);
      final audit = LocalBackupDiffPlanner.auditBackup(decoded);

      expect(audit.isChecksumVerified, isTrue);
      expect(audit.formatVersion, LocalArticleCodec.backupVersion);
      expect(audit.articleCount, 2);
      expect(audit.articlesWithAuthoredDate, 1);
      expect(audit.uniqueFolders, 2);
      expect(audit.uniqueTags, 2);
    });

    test(
      'classifies insertNew, unchanged, and skipCollision under skipExisting policy',
      () {
        final existing = [
          _row(id: 'same', title: 'Same', body: 'Identical'),
          _row(id: 'diff', title: 'Local', body: 'Local body', revision: 4),
        ];
        final backup = LocalArticleBackup(
          version: 3,
          checksumState: LocalArticleBackupChecksum.verified,
          articles: [
            _row(id: 'same', title: 'Same', body: 'Identical'),
            _row(id: 'diff', title: 'Backup', body: 'Backup body'),
            _row(id: 'new-1', title: 'Brand New', body: 'Fresh text'),
          ],
        );

        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: existing,
          policy: BackupCollisionPolicy.skipExisting,
        );

        expect(plan.insertCount, 1);
        expect(plan.unchangedCount, 1);
        expect(plan.skipCount, 1);
        expect(plan.hasPendingReviews, isFalse);

        final writes = plan.materializeReadyWrites(
          now: DateTime.utc(2026, 12, 23),
        );
        expect(writes.map((w) => w.id), ['new-1']);
      },
    );

    test(
      'overwriteNewerOnly overwrites strictly newer backup rows and skips older ones',
      () {
        final existing = [
          _row(
            id: 'older-local',
            title: 'Old Local',
            body: 'Old',
            updatedAt: DateTime.utc(2026, 12, 5),
            revision: 2,
          ),
          _row(
            id: 'newer-local',
            title: 'New Local',
            body: 'New',
            updatedAt: DateTime.utc(2026, 12, 20),
            revision: 5,
          ),
        ];
        final backup = LocalArticleBackup(
          version: 3,
          checksumState: LocalArticleBackupChecksum.verified,
          articles: [
            _row(
              id: 'older-local',
              title: 'Updated Backup',
              body: 'Newer from backup',
              updatedAt: DateTime.utc(2026, 12, 10),
            ),
            _row(
              id: 'newer-local',
              title: 'Stale Backup',
              body: 'Older from backup',
              updatedAt: DateTime.utc(2026, 12, 10),
            ),
          ],
        );

        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: existing,
          policy: BackupCollisionPolicy.overwriteNewerOnly,
        );

        expect(plan.overwriteCount, 1);
        expect(plan.skipCount, 1);

        final writes = plan.materializeReadyWrites(
          now: DateTime.utc(2026, 12, 23),
        );
        expect(writes, hasLength(1));
        expect(writes.first.id, 'older-local');
        expect(writes.first.title, 'Updated Backup');
        expect(writes.first.revision, 3);
      },
    );

    test(
      'keepBothAsCopy preserves existing rows and generates copy writes',
      () {
        final existing = [
          _row(id: 'art-1', title: 'Local', body: 'Local body'),
        ];
        final backup = LocalArticleBackup(
          version: 3,
          checksumState: LocalArticleBackupChecksum.verified,
          articles: [_row(id: 'art-1', title: 'Backup', body: 'Backup body')],
        );

        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: existing,
          policy: BackupCollisionPolicy.keepBothAsCopy,
        );

        expect(plan.copyCount, 1);
        final writes = plan.materializeReadyWrites(
          now: DateTime.utc(2026, 12, 23),
          copyTitleSuffix: ' (Restored)',
        );
        expect(writes, hasLength(1));
        expect(writes.first.id, 'art-1-backup-1');
        expect(writes.first.title, 'Backup (Restored)');
        expect(writes.first.body, 'Backup body');
      },
    );

    test(
      'requireManualReview attaches structured LocalArticleConflict and blocks auto-write',
      () {
        final existing = [_row(id: 'art-1', title: 'Local', body: 'A\nB')];
        final backup = LocalArticleBackup(
          version: 2,
          checksumState: LocalArticleBackupChecksum.absent,
          articles: [_row(id: 'art-1', title: 'Backup', body: 'A\nC')],
        );

        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: existing,
          policy: BackupCollisionPolicy.requireManualReview,
        );

        expect(plan.audit.isChecksumVerified, isFalse);
        expect(plan.hasPendingReviews, isTrue);
        expect(plan.reviewCount, 1);
        expect(plan.items.first.conflict, isNotNull);
        expect(plan.items.first.conflict!.bodyDiff.addedLines, 1);
        expect(
          plan.materializeReadyWrites(now: DateTime.utc(2026, 12, 23)),
          isEmpty,
        );
      },
    );
  });
}
