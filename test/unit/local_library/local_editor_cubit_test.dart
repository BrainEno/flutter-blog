import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_cubit.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

/// Short enough to keep the suite fast, long enough to test the ordering.
const _debounce = Duration(milliseconds: 5);
const _quiet = Duration(milliseconds: 60);
final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

/// Forwards to the real repository and can be told to fail commits, so save
/// failures and write counts are observed on the real code path.
class _CountingRepository implements LocalArticleRepository {
  _CountingRepository(this.inner);

  final LocalArticleRepository inner;
  int commits = 0;
  bool failCommits = false;
  bool failCreates = false;

  /// True makes the *read* of the new-draft slot fail - the only thing that can
  /// go wrong while a new editor is opening.
  bool failSlotRead = false;

  /// True makes a *write* to the new-draft slot fail. The editor has to notice:
  /// a row may only be built on a buffer this method confirmed.
  bool failSlotWrite = false;

  /// True makes every buffer write fail, a saved article's own included.
  bool failBufferWrite = false;

  /// The ids `putAutosave` was asked to write, in order - which is how a test
  /// can see *where* an unsaved change went without reaching into the store.
  final buffered = <String>[];

  /// `create` parks until `createGate` completes, and `createStarted` fires
  /// first, so a test can look at the world while the row of a brand-new
  /// article is in flight. Opt-in on purpose: a gate every save walked into
  /// would stall every test in this file that only wants an article created.
  bool gateCreates = false;
  final createStarted = Completer<void>();
  final createGate = Completer<void>();

  /// The same door on the buffer write, for the case where the author types
  /// while one is in flight. Opt-in for the same reason as `gateCreates`.
  bool gateBuffers = false;
  final bufferStarted = Completer<void>();
  final bufferGate = Completer<void>();

  /// 最近一次提交声明"吸收到这里"的时刻；null 表示走的是旧的粗契约。
  DateTime? lastAbsorbedAt;

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) => inner.list(folder: folder, query: query);

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) => inner.get(id);

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async {
    if (gateCreates) {
      if (!createStarted.isCompleted) createStarted.complete();
      await createGate.future;
    }
    if (failCreates) {
      return left(
        const Failure(
          'disk full',
          kind: FailureKind.storage,
          code: LocalArticleFailureCodes.storage,
        ),
      );
    }
    return inner.create(article);
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    commits++;
    lastAbsorbedAt = absorbsAutosaveSavedAtOrBefore;
    if (failCommits) {
      return left(
        const Failure(
          'disk unavailable',
          kind: FailureKind.storage,
          code: LocalArticleFailureCodes.storage,
        ),
      );
    }
    return inner.commit(article, expectedRevision: expectedRevision);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async {
    buffered.add(autosave.articleId);
    if (gateBuffers) {
      if (!bufferStarted.isCompleted) bufferStarted.complete();
      await bufferGate.future;
    }
    final isSlot = LocalArticleIds.isNewDraftSlot(autosave.articleId);
    if (failBufferWrite || (failSlotWrite && isSlot)) {
      return left(
        const Failure(
          'buffer unwritable',
          kind: FailureKind.storage,
          code: LocalArticleFailureCodes.storage,
        ),
      );
    }
    return inner.putAutosave(autosave);
  }

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) {
    if (failSlotRead && LocalArticleIds.isNewDraftSlot(id)) {
      return Future.value(
        left(
          const Failure(
            'slot unreadable',
            kind: FailureKind.storage,
            code: LocalArticleFailureCodes.storage,
          ),
        ),
      );
    }
    return inner.getAutosave(id);
  }

  @override
  Future<Either<Failure, void>> delete(String id) => inner.delete(id);
}

T _ok<T>(Either<Failure, T> result) => result.fold(
  (failure) => throw StateError('${failure.code}: ${failure.message}'),
  (value) => value,
);

/// Puts a draft in the new-draft slot from outside the editor, which is how a
/// test creates the one situation the editor must not guess about: a buffer
/// that was there before anybody read it.
Future<void> _putSlot(
  LocalArticleRepository repository, {
  String title = '读不到的那份',
  String body = '还在槽里',
}) async {
  _ok(
    await repository.putAutosave(
      LocalAutosave(
        articleId: LocalArticleIds.newDraftSlot,
        title: title,
        body: body,
        baseRevision: 0,
        savedAt: _t0,
      ),
    ),
  );
}

LocalArticle _seed({String body = 'saved'}) => LocalArticle(
  id: _id,
  title: 'Title',
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;
  late _CountingRepository counting;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    counting = _CountingRepository(repository);
  });

  tearDown(() async {
    await database.close();
  });

  LocalEditorCubit editorFor(
    LocalArticleRepository repo, {
    String? articleId = _id,
  }) => LocalEditorCubit(
    repository: repo,
    articleId: articleId,
    debounce: _debounce,
    now: () => _t0,
    newId: () => _id,
  );

  Future<void> seed({String body = 'saved'}) async {
    _ok(await repository.create(_seed(body: body)));
  }

  test(
    'a new article is written on the first save and reports saved',
    () async {
      final cubit = editorFor(counting, articleId: null);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.loading, isFalse);
      expect(cubit.state.status, LocalSaveStatus.idle);

      cubit.edit(title: 'Hi', body: 'Body');
      expect(cubit.state.status, LocalSaveStatus.unsaved);
      expect(await cubit.flush(), isTrue);

      expect(cubit.state.status, LocalSaveStatus.saved);
      expect(cubit.state.articleId, _id);
      expect(_ok(await repository.get(_id))?.title, 'Hi');
    },
  );

  test('an untouched new article is never written', () async {
    final cubit = editorFor(counting, articleId: null);
    addTearDown(cubit.close);
    await cubit.load();
    expect(await cubit.flush(), isTrue);
    expect(counting.commits, 0);
    expect(_ok(await repository.list()), isEmpty);
  });

  group('the new-draft slot', () {
    const slot = LocalArticleIds.newDraftSlot;

    LocalEditorCubit newEditor({
      bool holdsCreate = false,
      bool holdsBuffer = false,
    }) {
      counting.gateCreates = holdsCreate;
      counting.gateBuffers = holdsBuffer;
      final cubit = editorFor(counting, articleId: null);
      addTearDown(cubit.close);
      // A gated write must be released before the database closes, or the
      // queue dies holding a write to a handle that is already gone. Each gate
      // is released by the test that asked for it - or by these two lines.
      addTearDown(() {
        if (!counting.createGate.isCompleted) counting.createGate.complete();
        if (!counting.bufferGate.isCompleted) counting.bufferGate.complete();
      });
      return cubit;
    }

    test('the text is durable before the row exists', () async {
      final cubit = newEditor(holdsCreate: true);
      await cubit.load();
      cubit.edit(title: '起个头', body: '第一段');
      await counting.createStarted.future;

      expect(
        counting.buffered,
        contains(slot),
        reason: 'the slot is written before the create, not after it',
      );
      expect(_ok(await repository.get(_id)), isNull);
      expect(
        _ok(await repository.getAutosave(slot))?.body,
        '第一段',
        reason: 'this is the text a crash would otherwise cost',
      );

      counting.createGate.complete();
      expect(await cubit.flush(), isTrue);
      expect(_ok(await repository.get(_id))?.body, '第一段');
      expect(
        _ok(await repository.getAutosave(slot)),
        isNull,
        reason: 'the row holds exactly this text, so the slot hands it over',
      );
      expect(counting.buffered.first, slot);
    });

    test(
      'a create that lands with the slot text hands the slot over',
      () async {
        final cubit = newEditor();
        await cubit.load();
        cubit.edit(title: '起个头', body: '第一段');
        expect(await cubit.flush(), isTrue);
        expect(_ok(await repository.get(_id))?.title, '起个头');
        expect(_ok(await repository.getAutosave(slot)), isNull);
      },
    );

    test(
      'a refused create keeps the text, and the author is not moved on',
      () async {
        counting.failCreates = true;
        final cubit = newEditor();
        await cubit.load();
        cubit.edit(title: '只写了一半', body: '磁盘不肯收');

        expect(await cubit.flush(), isFalse);
        expect(cubit.state.status, LocalSaveStatus.failed);
        expect(_ok(await repository.list()), isEmpty);
        expect(
          _ok(await repository.getAutosave(slot))?.title,
          '只写了一半',
          reason: 'a refused write may not also cost the text',
        );
      },
    );

    test('a teardown with no row still keeps the text', () async {
      // `bufferOnExit` used to return here: there was no id to address, so the
      // only durable copy of a new draft was a save that had already landed.
      counting.failCreates = true;
      final cubit = newEditor();
      await cubit.load();
      cubit.edit(title: '关掉就走', body: '没有落库的一刻');
      await cubit.bufferOnExit();
      expect(_ok(await repository.getAutosave(slot))?.body, '没有落库的一刻');
    });

    test('opening a new article reads the slot back and says so', () async {
      await repository.putAutosave(
        LocalAutosave(
          articleId: slot,
          title: '昨天的开头',
          body: '还没成篇',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      final cubit = newEditor();
      await cubit.load();

      expect(cubit.state.title, '昨天的开头');
      expect(cubit.state.body, '还没成篇');
      expect(cubit.state.recovered, isTrue);
      expect(cubit.state.status, LocalSaveStatus.unsaved);
      expect(cubit.state.articleId, isNull);
      expect(_ok(await repository.list()), isEmpty);
      expect(counting.commits, 0);
    });

    test('reading a draft back is not a decision to have an article', () async {
      await repository.putAutosave(
        LocalAutosave(
          articleId: slot,
          title: '昨天的开头',
          body: '还没成篇',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      final cubit = newEditor();
      await cubit.load();

      expect(
        await cubit.flush(),
        isTrue,
        reason: 'leaving is allowed; it must not create a row',
      );
      expect(_ok(await repository.list()), isEmpty);
      expect(_ok(await repository.getAutosave(slot))?.title, '昨天的开头');
    });

    test('typing after a resume makes it an article, once', () async {
      await repository.putAutosave(
        LocalAutosave(
          articleId: slot,
          title: '昨天的开头',
          body: '还没成篇',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      final cubit = newEditor();
      await cubit.load();
      cubit.edit(title: '昨天的开头', body: '还没成篇，今天写完了');

      expect(await cubit.flush(), isTrue);
      final stored = _ok(await repository.list());
      expect(stored.map((a) => a.body), ['还没成篇，今天写完了']);
      expect(_ok(await repository.getAutosave(slot)), isNull);
    });

    test('an unreadable slot is an error, not an empty editor', () async {
      // This case used to expect the opposite, and review said no: opening a
      // blank editor on a failed read agrees with the author that their draft
      // is not there, and the next keystroke then writes over a text nobody
      // looked at. 「unreadable」 is its own answer, with its own state.
      await _putSlot(repository, '读不到的那份', '还在槽里');
      counting.failSlotRead = true;
      final cubit = newEditor();
      AppLogger.clearDiagnostics();
      await cubit.load();

      expect(cubit.state.loading, isFalse);
      expect(cubit.state.title, isEmpty);
      expect(cubit.state.recovered, isFalse);
      expect(cubit.state.status, LocalSaveStatus.failed);
      expect(cubit.state.error, LocalEditorError.storage);
      expect(cubit.state.slotAccess, LocalDraftSlotAccess.unknown);
      expect(
        AppLogger.diagnosticsReport(),
        contains('new-draft slot unread'),
        reason: 'a possible loss of user text is not a debug line',
      );
      expect(
        _ok(await repository.getAutosave(slot))?.body,
        '还在槽里',
        reason: 'unread is no licence to replace what the slot holds',
      );
    });

    // Everything under this name is a storage answer the editor must not
    // confuse with another one. 「没有草稿」「读不到」and「这一笔没落盘」are three
    // facts; the editor used to treat the last two as the first, and both
    // times it was the author's text that paid for the confusion.
    group('when storage fails', () {
      test('an empty slot opens an editor that may write', () async {
        final cubit = newEditor();
        await cubit.load();

        expect(cubit.state.slotAccess, LocalDraftSlotAccess.writable);
        expect(cubit.state.status, LocalSaveStatus.idle);
        expect(cubit.state.error, isNull);
        expect(cubit.state.recovered, isFalse);
      });

      test('typing while the slot is unknown writes nothing', () async {
        await _putSlot(repository);
        counting.failSlotRead = true;
        final cubit = newEditor();
        await cubit.load();

        cubit.edit(title: '我在这里打字', body: '但槽读不到');

        expect(await cubit.flush(), isFalse);
        expect(
          counting.buffered,
          isEmpty,
          reason: 'refused before the write, not failed inside one',
        );
        expect(_ok(await repository.list()), isEmpty, reason: 'no row either');
        expect(_ok(await repository.getAutosave(slot))?.body, '还在槽里');
        expect(cubit.state.slotAccess, LocalDraftSlotAccess.unknown);
        expect(
          cubit.state.status,
          LocalSaveStatus.unsaved,
          reason: 'held back, never thrown away',
        );
      });

      test('a retry reads the slot and hands the draft back', () async {
        await _putSlot(repository);
        counting.failSlotRead = true;
        final cubit = newEditor();
        await cubit.load();
        expect(cubit.state.slotAccess, LocalDraftSlotAccess.unknown);

        counting.failSlotRead = false;
        await cubit.retrySlotRead();

        expect(cubit.state.slotAccess, LocalDraftSlotAccess.writable);
        expect(cubit.state.title, '读不到的那份');
        expect(cubit.state.body, '还在槽里');
        expect(cubit.state.recovered, isTrue);
        expect(cubit.state.error, isNull);
        expect(
          _ok(await repository.list()),
          isEmpty,
          reason: 'a retry looks; it does not decide to have an article',
        );
        expect(counting.buffered, isEmpty);
      });

      test('a retry that finds another draft lets both live', () async {
        // Two drafts of an article that has no row: the slot's, and the one the
        // author typed while the slot was unreadable. Picking a winner is not
        // the editor's call, so its own text becomes a row and the slot keeps
        // the other - the next open offers that one, not a duplicate.
        await _putSlot(repository, title: '别人的稿子', body: '别替我写字');
        counting.failSlotRead = true;
        final cubit = newEditor();
        await cubit.load();
        cubit.edit(title: '我这边的', body: '读不到的时候打的字');

        counting.failSlotRead = false;
        await cubit.retrySlotRead();

        expect(cubit.state.slotAccess, LocalDraftSlotAccess.elsewhere);
        expect(cubit.state.error, LocalEditorError.conflict);
        expect(_ok(await repository.getAutosave(slot))?.body, '别替我写字');

        expect(await cubit.flush(), isTrue);
        expect(_ok(await repository.get(_id))?.body, '读不到的时候打的字');
        expect(
          _ok(await repository.getAutosave(slot))?.body,
          '别替我写字',
          reason: 'the slot holds a text this row does not, so it stays',
        );
      });

      test('a failed slot write stops the create behind it', () async {
        counting.failSlotWrite = true;
        final cubit = newEditor();
        AppLogger.clearDiagnostics();
        await cubit.load();

        cubit.edit(title: '存不了的字', body: '第二次按键也一样');
        expect(await cubit.flush(), isFalse);

        expect(
          counting.buffered,
          [slot],
          reason: 'the write was tried, then refused',
        );
        expect(counting.commits, 0);
        expect(
          _ok(await repository.list()),
          isEmpty,
          reason: 'an unconfirmed buffer may not be traded for a row',
        );
        expect(cubit.state.slotAccess, LocalDraftSlotAccess.unknown);
        expect(cubit.state.status, LocalSaveStatus.failed);
        expect(
          AppLogger.diagnosticsReport(),
          contains('new-draft slot not kept'),
          reason: 'reported, and above the debug level',
        );

        // The retry is what unlocks it: once the slot has been read, the same
        // text goes through, and nothing had to be typed again.
        counting.failSlotWrite = false;
        await cubit.retrySlotRead();
        expect(await cubit.flush(), isTrue);
        expect(_ok(await repository.get(_id))?.body, '第二次按键也一样');
      });

      test('an exit that cannot keep a draft says so', () async {
        // `bufferOnExit` is the one path with no later save to notice a
        // failure, so it is the one path allowed to stay silent about nothing.
        counting.failSlotWrite = true;
        final cubit = newEditor();
        await cubit.load();
        cubit.edit(title: '要走但存不下', body: '槽写不进去');
        AppLogger.clearDiagnostics();

        await cubit.bufferOnExit();

        expect(
          AppLogger.diagnosticsReport(),
          contains('left behind unwritten'),
          reason: 'an exit that loses a draft has no banner to leave behind, '
              'so the record has to be the log',
        );
        expect(cubit.state.status, LocalSaveStatus.failed);
        expect(cubit.state.slotAccess, LocalDraftSlotAccess.unknown);
        expect(
          _ok(await repository.getAutosave(slot)),
          isNull,
          reason: 'a write nobody confirmed is not a reason to try a second one',
        );
      });

      test('a refused buffer is never reported as saved', () async {
        await seed();
        final cubit = editorFor(counting);
        addTearDown(cubit.close);
        await cubit.load();
        counting.failBufferWrite = true;
        cubit.edit(title: 'Title', body: '离场时写不进去');
        expect(await cubit.flush(), isFalse);
        AppLogger.clearDiagnostics();

        await cubit.bufferOnExit();

        expect(cubit.state.status, LocalSaveStatus.failed);
        expect(cubit.state.error, LocalEditorError.storage);
        expect(
          AppLogger.diagnosticsReport(),
          contains('unsaved buffer not kept'),
          reason: 'an exit that lost the text says so somewhere',
        );
        expect(
          _ok(await repository.get(_id))?.body,
          'saved',
          reason: 'a failed buffer write is not a rewrite of the row',
        );
      });

      test('text typed mid-write leaves no orphan in the slot', () async {
        // The text the slot is given has to be the text the row is built from:
        // buffer A, create B, and the handover inside the insert finds a draft
        // the row does not hold - so the slot keeps A forever, and the next new
        // article is handed a text this row already took over. Both gates hold
        // that instant open long enough to look inside it.
        final cubit = newEditor(holdsCreate: true, holdsBuffer: true);
        await cubit.load();
        cubit.edit(title: '第一句', body: 'A');
        await counting.bufferStarted.future;
        cubit.edit(title: '第一句', body: 'AB');

        expect(counting.buffered, [slot]);
        counting.bufferGate.complete();
        counting.createGate.complete();
        expect(await cubit.flush(), isTrue);

        expect(_ok(await repository.get(_id))?.body, 'AB');
        expect(
          _ok(await repository.getAutosave(slot)),
          isNull,
          reason: 'the row holds the buffered text, so the slot hands it over',
        );
        expect(
          counting.buffered,
          [slot, _id],
          reason: 'the newer keystrokes went to the row, not back to the slot',
        );

        final reopened = newEditor();
        await reopened.load();
        expect(reopened.state.recovered, isFalse);
        expect(reopened.state.title, isEmpty);
        expect(
          reopened.state.body,
          isEmpty,
          reason: 'a handed-over draft is not offered a second time',
        );
      });
    });

    test('deleting an unsaved draft drops the slot too', () async {
      await repository.putAutosave(
        LocalAutosave(
          articleId: slot,
          title: '要扔掉的',
          body: '别再给我看',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      final cubit = newEditor();
      await cubit.load();
      expect(cubit.state.recovered, isTrue);

      expect(await cubit.deleteArticle(), isTrue);
      expect(_ok(await repository.getAutosave(slot)), isNull);
      expect(_ok(await repository.list()), isEmpty);
    });

    test('emptying the fields drops the slot', () async {
      await repository.putAutosave(
        LocalAutosave(
          articleId: slot,
          title: '昨天的开头',
          body: '还没成篇',
          baseRevision: 0,
          savedAt: _t0,
        ),
      );
      final cubit = newEditor();
      await cubit.load();
      cubit.edit(title: ' ', body: '');

      expect(await cubit.flush(), isTrue);
      expect(_ok(await repository.list()), isEmpty);
      expect(
        _ok(await repository.getAutosave(slot)),
        isNull,
        reason: 'an erased draft must stop being offered on the next open',
      );
    });
  });

  test('a burst of edits collapses into one debounced write', () async {
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();

    for (var i = 1; i <= 5; i++) {
      cubit.edit(title: 'Title', body: 'draft $i');
    }
    await Future<void>.delayed(_quiet);

    expect(counting.commits, 1);
    expect(cubit.state.status, LocalSaveStatus.saved);
    expect(_ok(await repository.get(_id))?.body, 'draft 5');
  });

  test('a save bounds the buffer clear to the instant it absorbed', () async {
    // 编辑器用同一个 `now` 写缓冲与文章行。把那个时刻交给仓储，清除范围就
    // 到此为止——别人更晚写下的缓冲不会被这次提交顺手带走。
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();
    cubit.edit(title: 'Title', body: 'typed');
    expect(await cubit.flush(), isTrue);
    expect(counting.commits, 1);
    expect(
      counting.lastAbsorbedAt,
      _t0,
      reason: 'cubit 的时钟是 _t0，边界必须就是它写入缓冲的那一刻',
    );
  });

  test('a failed save shows failed, keeps the text, and retries', () async {
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();

    counting.failCommits = true;
    cubit.edit(title: 'Title', body: 'typed while offline');
    expect(await cubit.flush(), isFalse);

    expect(cubit.state.status, LocalSaveStatus.failed);
    expect(cubit.state.error, LocalEditorError.storage);

    counting.failCommits = false;
    expect(await cubit.flush(), isTrue);
    expect(cubit.state.status, LocalSaveStatus.saved);
    expect(cubit.state.error, isNull);
    expect(_ok(await repository.get(_id))?.body, 'typed while offline');
  });

  test(
    'queued saves run in order and a stale save never overwrites newer text',
    () async {
      await seed();
      final cubit = editorFor(counting);
      addTearDown(cubit.close);
      await cubit.load();

      cubit.edit(title: 'Title', body: 'one');
      final first = cubit.save();
      cubit.edit(title: 'Title', body: 'two');
      final second = cubit.save();
      await Future.wait([first, second]);

      // The first run takes the latest text ('two') and writes it once; the
      // second run finds nothing dirty and writes nothing. Revision 0 -> 1.
      final stored = _ok(await repository.get(_id));
      expect(stored?.body, 'two');
      expect(counting.commits, 1);
      expect(stored?.revision, 1);
      expect(cubit.state.error, isNull);
      expect(cubit.state.status, LocalSaveStatus.saved);
    },
  );

  test('a late autosave after delete does not revive the article', () async {
    await seed();
    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();

    cubit.edit(title: 'Title', body: 'pending');
    expect(await cubit.deleteArticle(), isTrue);
    cubit.edit(title: 'Title', body: 'late');
    await cubit.save();
    await Future<void>.delayed(_quiet);

    expect(cubit.state.deleted, isTrue);
    expect(_ok(await repository.get(_id)), isNull);
    expect(_ok(await repository.getAutosave(_id)), isNull);
  });

  test(
    'a crash leaves a buffer that the next open restores and then clears',
    () async {
      await seed(body: 'saved');
      // What the process left behind: the buffer was written, the commit never ran.
      _ok(
        await repository.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'Title',
            body: 'typed before the crash',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );

      final reopened = editorFor(counting);
      addTearDown(reopened.close);
      await reopened.load();
      expect(reopened.state.recovered, isTrue);
      expect(reopened.state.body, 'typed before the crash');

      expect(await reopened.flush(), isTrue);
      expect(_ok(await repository.get(_id))?.body, 'typed before the crash');
      expect(_ok(await repository.getAutosave(_id)), isNull);
    },
  );

  test('a buffer typed against an older revision is not restored', () async {
    await seed(body: 'v0');
    _ok(
      await repository.putAutosave(
        LocalAutosave(
          articleId: _id,
          title: 'Title',
          body: 'stale draft',
          baseRevision: 0,
          savedAt: _t0,
        ),
      ),
    );
    _ok(await repository.commit(_seed(body: 'v1'), expectedRevision: 0));

    final cubit = editorFor(counting);
    addTearDown(cubit.close);
    await cubit.load();
    expect(cubit.state.recovered, isFalse);
    expect(cubit.state.body, 'v1');
  });

  test(
    'a second writer is told about the conflict and nothing is overwritten',
    () async {
      await seed(body: 'base');
      final first = editorFor(repository);
      final second = editorFor(repository);
      addTearDown(first.close);
      addTearDown(second.close);
      await first.load();
      await second.load();

      first.edit(title: 'Title', body: 'from A');
      expect(await first.flush(), isTrue);

      second.edit(title: 'Title', body: 'from B');
      expect(await second.flush(), isFalse);
      expect(second.state.error, LocalEditorError.conflict);
      expect(second.state.status, LocalSaveStatus.failed);
      expect(_ok(await repository.get(_id))?.body, 'from A');
    },
  );

  test('a deleted article opened from a stale link shows as missing', () async {
    final cubit = editorFor(repository);
    addTearDown(cubit.close);
    await cubit.load();
    expect(cubit.state.missing, isTrue);
    cubit.edit(title: 'x', body: 'y');
    expect(cubit.state.status, isNot(LocalSaveStatus.unsaved));
  });
}
