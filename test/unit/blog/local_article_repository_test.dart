import 'dart:io';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/repositories/local_article_repository_impl.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/either_peek.dart';

/// The local source's repository, over a real SQLite file.
///
/// The interesting cases are all about what a write is *allowed* to do: create
/// once, refuse to resurrect, refuse to overwrite, and report what storage
/// actually holds afterwards.
void main() {
  late Directory dir;
  late AppDatabase db;
  late LocalArticleRepositoryImpl repository;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-local-repo-');
    db = AppDatabase(NativeDatabase(File('${dir.path}/repo.sqlite')));
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(db));
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  const edit = LocalArticleEdit(title: '标题', content: '正文');

  test('creating mints a local id and stores one draft row', () async {
    final created = (await repository.create(edit)).value;
    expect(created, isNotNull);
    expect(LocalArticleId.isWellFormed(created!.id.value), isTrue);
    expect(created.revision, 1);
    expect(created.isDraft, isTrue);
    expect(await repository.count().value, 1);
  });

  test(
    'a blank title is refused instead of stored as an anonymous row',
    () async {
      for (final title in ['', '   ', '\n']) {
        final result = await repository.create(
          LocalArticleEdit(title: title, content: '有正文但没有标题'),
        );
        expect(
          result.code,
          'localArticle.emptyTitle',
          reason: '标题「$title」应当被拒绝',
        );
      }
      expect(await repository.count().value, 0);
    },
  );

  test(
    'saving the same article twice updates the row rather than adding one',
    () async {
      final first = (await repository.save(edit)).value!;
      final second = (await repository.save(
        LocalArticleEdit(
          id: first.id,
          title: first.title,
          content: '第二段',
          expectedRevision: first.revision,
        ),
      )).value!;

      expect(second.id, first.id);
      expect(second.content, '第二段');
      expect(second.revision, 2);
      expect(await repository.count().value, 1);
    },
  );

  test(
    'a save with a superseded revision is refused and reports the newer row',
    () async {
      final first = (await repository.save(edit)).value!;
      await repository.save(
        LocalArticleEdit(
          id: first.id,
          title: '标题',
          content: '别人的编辑',
          expectedRevision: first.revision,
        ),
      );

      final lateSave = await repository.save(
        LocalArticleEdit(
          id: first.id,
          title: '标题',
          content: '迟到的编辑',
          expectedRevision: first.revision,
        ),
      );

      final failure = lateSave.asFailure;
      expect(failure, isNotNull);
      expect(failure!.code, 'localArticle.staleWrite');
      final conflict = failure!.cause as LocalArticleSaveConflict;
      expect(conflict.outcome, LocalArticleSaveOutcome.stale);
      expect(conflict.current?.content, '别人的编辑');
    },
  );

  test(
    'a late autosave after a delete neither recreates nor errors away',
    () async {
      final created = (await repository.save(edit)).value!;
      expect(await repository.delete(created.id).value, true);

      final lateSave = await repository.save(
        LocalArticleEdit(
          id: created.id,
          title: '标题',
          content: '删除之后才到的自动保存',
          expectedRevision: created.revision,
        ),
      );

      expect(lateSave.code, 'localArticle.missing');
      expect(await repository.count().value, 0);
      expect(await repository.read(created.id).code, 'localArticle.missing');
    },
  );

  test('tags round-trip through the list, which is newest first', () async {
    final older = (await repository.save(edit)).value!;
    final newer = (await repository.save(
      const LocalArticleEdit(title: '新', content: '正文', tags: ['随笔', '山']),
    )).value!;

    final page = await repository.list().value ?? const [];
    expect(page.map((article) => article.id.value), [
      newer.id.value,
      older.id.value,
    ]);
    expect(page.last.tags, isEmpty);
    expect(page.first.tags, ['随笔', '山']);
  });

  test(
    'the list filters by a query and count follows the same filter',
    () async {
      await repository.save(
        const LocalArticleEdit(title: '读书笔记', content: '论散文'),
      );
      await repository.save(const LocalArticleEdit(title: '食谱', content: '汤'));

      expect(await repository.list(query: '散文').value, hasLength(1));
      expect(await repository.count(query: '散文').value, 1);
      expect(await repository.count(query: '不存在').value, 0);
    },
  );

  test('deleting an unknown id answers false rather than failing', () async {
    expect(await repository.delete(LocalArticleId.generate()).value, false);
  });

  test(
    'a storage failure surfaces as a storage failure, not as a save',
    () async {
      await db.close();

      final result = await repository.save(edit);
      final failure = result.asFailure;
      expect(failure, isNotNull);
      expect(failure!.kind, FailureKind.storage);
      expect(failure.code, 'localArticle.storage');
    },
  );
}
