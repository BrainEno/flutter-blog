import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/presentation/blocs/local_editor/local_editor_cubit.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The device editor: autosave, and never losing text.
///
/// The autosave delay is injected so a test does not wait two real seconds; the
/// production value comes from `AppDurations.editorAutoSave`.
void main() {
  late AppDatabase database;
  late SqliteLocalArticleStore store;
  late LocalEditorCubit cubit;
  var counter = 0;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = SqliteLocalArticleStore(
      database,
      idGenerator: () => 'doc-${++counter}',
    );
    cubit = LocalEditorCubit(
      store: store,
      autoSaveDelay: const Duration(milliseconds: 10),
    );
  });

  tearDown(() async {
    await cubit.close();
    await database.close();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test('a new article is empty and unsaved', () async {
    await cubit.open(null);
    expect(cubit.state.title, '');
    expect(cubit.state.hasUnsavedChanges, isFalse);
    expect(cubit.state.isNew, isTrue);
  });

  test('typing autosaves the article to the database', () async {
    await cubit.open(null);
    cubit.titleChanged('Typed title');
    cubit.bodyChanged('Some body');
    await settle();
    final state = cubit.state;
    expect(state.articleId, isNotNull);
    expect(state.hasUnsavedChanges, isFalse);
    final stored = (await store.read(
      state.articleId!,
    )).getRight().toNullable()!;
    expect(stored.title, 'Typed title');
    expect(stored.body, 'Some body');
  });

  test('an article with no title is not written by the timer', () async {
    await cubit.open(null);
    cubit.bodyChanged('Body without a title');
    await settle();
    expect(cubit.state.articleId, isNull);
    expect(cubit.state.hasUnsavedChanges, isTrue);
    final all = (await store.list()).getRight().toNullable()!.items;
    expect(all, isEmpty);
  });

  test('an explicit save without a title reports the reason', () async {
    await cubit.open(null);
    cubit.bodyChanged('Body');
    final saved = await cubit.save();
    expect(saved, isNull);
    expect(cubit.state.failure?.code, 'local.title_required');
  });

  test(
    'further edits update the same article rather than creating another',
    () async {
      await cubit.open(null);
      cubit.titleChanged('One');
      await settle();
      final id = cubit.state.articleId;
      cubit.bodyChanged('More text');
      await settle();
      expect(cubit.state.articleId, id);
      final all = (await store.list()).getRight().toNullable()!.items;
      expect(all, hasLength(1));
      expect(all.single.body, 'More text');
    },
  );

  test('flushing on leave writes the pending text', () async {
    await cubit.open(null);
    cubit.titleChanged('Flush me');
    cubit.bodyChanged('text');
    final ok = await cubit.flush();
    expect(ok, isTrue);
    expect(cubit.state.hasUnsavedChanges, isFalse);
  });

  test('the close guard asks while text is unsaved', () async {
    await cubit.open(null);
    cubit.titleChanged('Title');
    cubit.bodyChanged('a');
    expect(cubit.state.hasRecoverableEdit, isTrue);
  });

  test('reopening an article loads its text and folder', () async {
    final created = (await store.create(
      const ArticleDraft(
        title: 'Stored',
        body: 'Stored body',
        contentFormat: ArticleContentFormat.markdown,
      ),
    )).getRight().toNullable()!;
    await cubit.open(created.ref.id);
    expect(cubit.state.title, 'Stored');
    expect(cubit.state.body, 'Stored body');
    expect(cubit.state.hasUnsavedChanges, isFalse);
    expect(cubit.state.lastSavedAt, isNotNull);
  });

  test(
    'switching article mid-edit does not write the old text to the new row',
    () async {
      final first = (await store.create(
        const ArticleDraft(
          title: 'First',
          body: 'First body',
          contentFormat: ArticleContentFormat.markdown,
        ),
      )).getRight().toNullable()!;
      final second = (await store.create(
        const ArticleDraft(
          title: 'Second',
          body: 'Second body',
          contentFormat: ArticleContentFormat.markdown,
        ),
      )).getRight().toNullable()!;
      await cubit.open(first.ref.id);
      cubit.bodyChanged('Edited first');
      await cubit.open(second.ref.id);
      await settle();
      final rereadFirst = (await store.read(
        first.ref.id,
      )).getRight().toNullable()!;
      final rereadSecond = (await store.read(
        second.ref.id,
      )).getRight().toNullable()!;
      expect(rereadFirst.body, 'First body');
      expect(rereadSecond.body, 'Second body');
    },
  );

  test('deleting from the editor clears the state', () async {
    final created = (await store.create(
      const ArticleDraft(
        title: 'Doomed',
        body: '',
        contentFormat: ArticleContentFormat.markdown,
      ),
    )).getRight().toNullable()!;
    await cubit.open(created.ref.id);
    final deleted = await cubit.delete();
    expect(deleted, isTrue);
    expect(cubit.state.articleId, isNull);
    expect((await store.read(created.ref.id)).isLeft(), isTrue);
  });

  test('tags and folder are stored', () async {
    await cubit.open(null);
    cubit.titleChanged('Tagged');
    cubit.tagsChanged([' one ', 'two', '']);
    cubit.folderChanged('Notes');
    await settle();
    final stored = (await store.read(
      cubit.state.articleId!,
    )).getRight().toNullable()!;
    expect(stored.tags, ['one', 'two']);
    expect(stored.folder, 'Notes');
  });
}
