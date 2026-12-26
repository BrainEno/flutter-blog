import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/domain/local_backup_diff_planner.dart';
import 'package:belog/features/local_library/domain/local_backup_plan_applier.dart';
import 'package:belog/features/local_library/domain/local_conflict_resolver.dart';
import 'package:belog/features/local_library/presentation/local_intelligence_l10n.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1, 8);
final _t1 = DateTime.utc(2026, 12, 2, 8);
final _t2 = DateTime.utc(2026, 12, 3, 8);

LocalArticle _article({
  required String id,
  required String title,
  required String body,
  DateTime? updatedAt,
  int revision = 0,
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: updatedAt ?? _t0,
  revision: revision,
);

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
  });

  tearDown(() async {
    await database.close();
  });

  group('applyBackupImportPlan', () {
    test(
      'inserts new articles and skips colliding rows under skipExisting',
      () async {
        final existing = _article(
          id: 'local:aaaaaaaaaaaaaaaa',
          title: 'Local Original',
          body: 'Original body',
          updatedAt: _t0,
        );
        await repository.create(existing);

        final incomingExisting = _article(
          id: existing.id,
          title: 'Backup Revised',
          body: 'Revised body',
          updatedAt: _t1,
        );
        final incomingNew = _article(
          id: 'local:bbbbbbbbbbbbbbbb',
          title: 'Brand New',
          body: 'Fresh draft',
          updatedAt: _t1,
        );

        final backup = LocalArticleBackup(
          version: LocalArticleCodec.backupVersion,
          articles: [incomingExisting, incomingNew],
          checksumState: LocalArticleBackupChecksum.verified,
        );

        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: [existing],
          policy: BackupCollisionPolicy.skipExisting,
        );

        final report = await applyBackupImportPlan(
          plan: plan,
          repository: repository,
          clock: () => _t2,
        );

        expect(report.clean, isTrue);
        expect(report.added, 1);
        expect(report.updated, 0);
        expect(report.pendingReview, 0);

        final kept = (await repository.get(
          existing.id,
        )).fold((f) => fail(f.message), (a) => a!);
        expect(kept.title, 'Local Original');

        final added = (await repository.get(
          incomingNew.id,
        )).fold((f) => fail(f.message), (a) => a!);
        expect(added.title, 'Brand New');
      },
    );

    test('overwrites older rows under overwriteNewerOnly', () async {
      final existing = _article(
        id: 'local:aaaaaaaaaaaaaaaa',
        title: 'Old Title',
        body: 'Old body',
        updatedAt: _t0,
      );
      await repository.create(existing);

      final newer = _article(
        id: existing.id,
        title: 'Newer Title',
        body: 'Newer body',
        updatedAt: _t1,
      );
      final backup = LocalArticleBackup(
        version: LocalArticleCodec.backupVersion,
        articles: [newer],
        checksumState: LocalArticleBackupChecksum.verified,
      );

      final plan = LocalBackupDiffPlanner.plan(
        backup: backup,
        existingArticles: [existing],
        policy: BackupCollisionPolicy.overwriteNewerOnly,
      );

      final report = await applyBackupImportPlan(
        plan: plan,
        repository: repository,
        clock: () => _t2,
      );

      expect(report.clean, isTrue);
      expect(report.updated, 1);
      final updated = (await repository.get(
        existing.id,
      )).fold((f) => fail(f.message), (a) => a!);
      expect(updated.title, 'Newer Title');
      expect(updated.revision, 1);
    });

    test('creates a separate valid copy under keepBothAsCopy', () async {
      final existing = _article(
        id: 'local:aaaaaaaaaaaaaaaa',
        title: 'Essay',
        body: 'Local text',
        updatedAt: _t0,
      );
      await repository.create(existing);

      final incoming = _article(
        id: existing.id,
        title: 'Essay',
        body: 'Backup text',
        updatedAt: _t1,
      );
      final backup = LocalArticleBackup(
        version: LocalArticleCodec.backupVersion,
        articles: [incoming],
        checksumState: LocalArticleBackupChecksum.verified,
      );

      final plan = LocalBackupDiffPlanner.plan(
        backup: backup,
        existingArticles: [existing],
        policy: BackupCollisionPolicy.keepBothAsCopy,
      );

      final report = await applyBackupImportPlan(
        plan: plan,
        repository: repository,
        clock: () => _t2,
      );

      expect(report.clean, isTrue);
      expect(report.added, 1);
      final all = (await repository.list()).fold(
        (f) => fail(f.message),
        (rows) => rows,
      );
      expect(all.length, 2);
      expect(all.any((a) => a.body == 'Local text'), isTrue);
      expect(all.any((a) => a.body == 'Backup text'), isTrue);
    });

    test(
      'tracks pending review items without writing under requireManualReview',
      () async {
        final existing = _article(
          id: 'local:aaaaaaaaaaaaaaaa',
          title: 'Essay',
          body: 'Local text',
          updatedAt: _t0,
        );
        await repository.create(existing);

        final incoming = _article(
          id: existing.id,
          title: 'Essay',
          body: 'Different text',
          updatedAt: _t1,
        );
        final backup = LocalArticleBackup(
          version: LocalArticleCodec.backupVersion,
          articles: [incoming],
          checksumState: LocalArticleBackupChecksum.verified,
        );

        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: [existing],
          policy: BackupCollisionPolicy.requireManualReview,
        );

        final report = await applyBackupImportPlan(
          plan: plan,
          repository: repository,
        );

        expect(report.clean, isTrue);
        expect(report.added, 0);
        expect(report.updated, 0);
        expect(report.pendingReview, 1);
      },
    );

    test(
      'records refusal when persisted revision moved before overwrite',
      () async {
        final existing = _article(
          id: 'local:aaaaaaaaaaaaaaaa',
          title: 'V0',
          body: 'V0 body',
          updatedAt: _t0,
        );
        await repository.create(existing);

        final incoming = _article(
          id: existing.id,
          title: 'Backup',
          body: 'Backup body',
          updatedAt: _t1,
        );
        final backup = LocalArticleBackup(
          version: LocalArticleCodec.backupVersion,
          articles: [incoming],
          checksumState: LocalArticleBackupChecksum.verified,
        );

        // Plan built against revision 0.
        final plan = LocalBackupDiffPlanner.plan(
          backup: backup,
          existingArticles: [existing],
          policy: BackupCollisionPolicy.overwriteNewerOnly,
        );

        // Concurrent edit bumps revision to 1 before apply runs.
        await repository.commit(
          existing.copyWith(title: 'V1 Concurrent', updatedAt: _t1),
          expectedRevision: 0,
        );

        final report = await applyBackupImportPlan(
          plan: plan,
          repository: repository,
          clock: () => _t2,
        );

        expect(report.clean, isFalse);
        expect(report.failures.single.code, LocalArticleFailureCodes.conflict);
        final kept = (await repository.get(
          existing.id,
        )).fold((f) => fail(f.message), (a) => a!);
        expect(kept.title, 'V1 Concurrent');
      },
    );
  });

  group('applyConflictResolutionPlan', () {
    test('commits merged article and creates separate copy cleanly', () async {
      final persisted = _article(
        id: 'local:aaaaaaaaaaaaaaaa',
        title: 'Persisted',
        body: 'Line 1\nLine 2\n',
        updatedAt: _t0,
      );
      await repository.create(persisted);

      final incoming = _article(
        id: 'local:bbbbbbbbbbbbbbbb',
        title: 'Incoming',
        body: 'Line 1\nLine 2 revised\n',
        updatedAt: _t1,
      );
      final conflict = LocalConflictResolver.analyze(
        persisted: persisted,
        incoming: incoming,
      );

      final copyPlan = LocalConflictResolver.resolve(
        conflict: conflict,
        choice: ConflictResolutionChoice.keepBothAsCopy,
        now: _t2,
        copyId: LocalArticleIds.fromDigest('conflict-copy-test'),
      );
      final copyFailure = await applyConflictResolutionPlan(
        conflict: conflict,
        plan: copyPlan,
        repository: repository,
      );
      expect(copyFailure, isNull);

      final incomingPlan = LocalConflictResolver.resolve(
        conflict: conflict,
        choice: ConflictResolutionChoice.keepIncoming,
        now: _t2,
      );
      final incomingFailure = await applyConflictResolutionPlan(
        conflict: conflict,
        plan: incomingPlan,
        repository: repository,
      );
      expect(incomingFailure, isNull);

      final updated = (await repository.get(
        persisted.id,
      )).fold((f) => fail(f.message), (a) => a!);
      expect(updated.title, 'Incoming');
      expect(updated.body, 'Line 1\nLine 2 revised\n');
    });
  });

  group('offsetForLineNumber & l10n label adapters', () {
    test('computes exact UTF-16 offsets for 1-based line numbers', () {
      const text = '# Title\n\n## Second\nBody';
      expect(offsetForLineNumber(text, 1), 0);
      expect(offsetForLineNumber(text, 2), 8);
      expect(offsetForLineNumber(text, 3), 9);
      expect(offsetForLineNumber(text, 4), 19);
      expect(offsetForLineNumber(text, 99), text.length);
      expect(offsetForLineNumber('', 3), 0);
    });

    test('builds non-empty localized labels for zh and en', () {
      for (final locale in const [Locale('zh'), Locale('en')]) {
        final l10n = lookupAppLocalizations(locale);
        expect(documentOutlineLabels(l10n).title, isNotEmpty);
        expect(documentStatsLabels(l10n).title, isNotEmpty);
        expect(editorialReadinessLabels(l10n).title, isNotEmpty);
        expect(anthologyExportLabels(l10n).title, isNotEmpty);
        expect(backupImportPreviewLabels(l10n).title, isNotEmpty);
        expect(conflictResolutionLabels(l10n).title, isNotEmpty);
        expect(duplicateReviewLabels(l10n).title, isNotEmpty);
      }
    });

    test('buildAnthologyExportFile names a markdown export with prefix', () {
      final file = buildAnthologyExportFile(markdown: '# Book', now: _t0);
      expect(file.fileName.startsWith('belog-local-anthology-'), isTrue);
      expect(file.fileName.endsWith('.md'), isTrue);
      expect(file.text, '# Book');
    });
  });
}
