// Scenarios A-J of the round-2 brief, run as `flutter test` against a real
// SQLite database (in memory, or a temp file where persistence matters). They
// are not on-device `integration_test` runs: the device-level checks are listed
// as open items in the PR.
import 'dart:io';

import 'package:belog/boot/startup_mode.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:belog/di/local_only_modules.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_cubit.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:get_it/get_it.dart';

const _debounce = Duration(milliseconds: 5);
const _quiet = Duration(milliseconds: 60);
final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

User _user(String id) =>
    User(id: id, email: '$id@example.invalid', name: id, updatedAt: _t0);

T _ok<T>(Either<Failure, T> result) => result.fold(
  (failure) => fail('${failure.code}: ${failure.message}'),
  (value) => value,
);

LocalArticle _article({
  String id = _id,
  String title = 'Title',
  String body = 'body',
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

LocalEditorCubit _editor(
  LocalArticleRepository repository, {
  String? id = _id,
}) => LocalEditorCubit(
  repository: repository,
  articleId: id,
  debounce: _debounce,
  now: () => _t0,
  newId: () => _id,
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

  test(
    'A. fresh install: no API origin starts local-only and can write',
    () async {
      expect(startupModeFor(null), StartupMode.localOnly);

      final locator = GetIt.asNewInstance();
      addTearDown(locator.reset);
      registerLocalOnlyModules(
        locator,
        database,
        ContentSourceRegistry.localOnlyLaunch,
      );
      expect(locator.isRegistered<NowaveApiClient>(), isFalse);

      final local = locator<LocalArticleRepository>();
      _ok(await local.create(_article(title: 'First note')));
      expect(_ok(await local.list()).single.title, 'First note');
    },
  );

  test('B. reopen: articles and an unsaved buffer survive a restart', () async {
    final directory = Directory.systemTemp.createTempSync('local_first_b');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/belog.sqlite');

    final first = AppDatabase.open(file);
    final firstRepo = LocalArticleRepositoryImpl(
      SqliteLocalArticleStore(first),
    );
    _ok(await firstRepo.create(_article(body: 'kept')));
    _ok(
      await firstRepo.putAutosave(
        LocalAutosave(
          articleId: _id,
          title: 'Title',
          body: 'unsaved at kill',
          baseRevision: 0,
          savedAt: _t0,
        ),
      ),
    );
    await first.close();

    final reopened = AppDatabase.open(file);
    addTearDown(reopened.close);
    final secondRepo = LocalArticleRepositoryImpl(
      SqliteLocalArticleStore(reopened),
    );
    expect(_ok(await secondRepo.get(_id))?.body, 'kept');
    expect(_ok(await secondRepo.getAutosave(_id))?.body, 'unsaved at kill');
  });

  test('C. offline CRUD works with no network client registered', () async {
    final locator = GetIt.asNewInstance();
    addTearDown(locator.reset);
    registerLocalOnlyModules(
      locator,
      database,
      ContentSourceRegistry.localOnlyLaunch,
    );
    final local = locator<LocalArticleRepository>();

    _ok(await local.create(_article(body: 'v0')));
    final current = _ok(await local.get(_id))!;
    final saved = _ok(
      await local.commit(
        current.copyWith(body: 'v1'),
        expectedRevision: current.revision,
      ),
    );
    expect(saved.revision, 1);
    _ok(await local.delete(_id));
    expect(_ok(await local.get(_id)), isNull);
  });

  test(
    'D. token expiry: an editor keeps saving after the session expires',
    () async {
      final appUser = AppUserCubit();
      addTearDown(appUser.close);
      appUser.updateUser(_user('a'));
      _ok(await repository.create(_article()));

      final editor = _editor(repository);
      addTearDown(editor.close);
      await editor.load();

      appUser.updateUser(null); // the access token expired; no session now
      editor.edit(title: 'Title', body: 'written after expiry');
      expect(await editor.flush(), isTrue);
      expect(_ok(await repository.get(_id))?.body, 'written after expiry');
    },
  );

  test(
    'E. refresh failure: local data is unchanged by the session dropping',
    () async {
      final appUser = AppUserCubit();
      addTearDown(appUser.close);
      appUser.updateUser(_user('a'));
      _ok(await repository.create(_article(title: 'Mine')));
      final before = _ok(await repository.list());

      appUser.updateUser(null); // a refresh failure clears the session
      expect(_ok(await repository.list()), before);
      expect(_ok(await repository.get(_id))?.title, 'Mine');
    },
  );

  test('F. rapid edits: a burst of keystrokes is one write', () async {
    _ok(await repository.create(_article()));
    final editor = _editor(repository);
    addTearDown(editor.close);
    await editor.load();

    for (var i = 0; i < 25; i++) {
      editor.edit(title: 'Title', body: 'burst $i');
    }
    await Future<void>.delayed(_quiet);

    final stored = _ok(await repository.get(_id));
    expect(stored?.body, 'burst 24');
    expect(stored?.revision, 1);
  });

  test(
    'G. delete then a late autosave does not bring the article back',
    () async {
      _ok(await repository.create(_article()));
      final editor = _editor(repository);
      addTearDown(editor.close);
      await editor.load();

      editor.edit(title: 'Title', body: 'typing');
      expect(await editor.deleteArticle(), isTrue);
      editor.edit(title: 'Title', body: 'late autosave');
      await editor.save();
      await Future<void>.delayed(_quiet);

      expect(_ok(await repository.get(_id)), isNull);
      expect(_ok(await repository.list()), isEmpty);
      expect(_ok(await repository.getAutosave(_id)), isNull);
    },
  );

  test(
    'H. account switch: local articles are not cleared by switching',
    () async {
      final appUser = AppUserCubit();
      addTearDown(appUser.close);
      _ok(await repository.create(_article(title: 'Device only')));

      appUser.updateUser(_user('a'));
      appUser.updateUser(_user('b'));
      appUser.updateUser(null);

      final articles = _ok(await repository.list());
      expect(articles.map((a) => a.title), ['Device only']);
    },
  );

  test('I. no-wave regression: a configured origin still selects no-wave', () {
    expect(startupModeFor('https://api.example.invalid'), StartupMode.nowave);
    expect(
      parseApiBaseUrlSetting('https://api.example.invalid').host,
      'api.example.invalid',
    );
    expect(() => parseApiBaseUrlSetting('not a url'), throwsA(anything));
  });

  test(
    'J. concurrent writers: one wins, the other is refused, nothing is lost',
    () async {
      _ok(await repository.create(_article(body: 'base')));
      final a = _editor(repository);
      final b = _editor(repository);
      addTearDown(a.close);
      addTearDown(b.close);
      await a.load();
      await b.load();

      a.edit(title: 'Title', body: 'from A');
      b.edit(title: 'Title', body: 'from B');
      final results = await Future.wait([a.flush(), b.flush()]);

      expect(results.where((ok) => ok).length, 1);
      final stored = _ok(await repository.get(_id));
      expect(['from A', 'from B'], contains(stored?.body));
      expect(stored?.revision, 1);
    },
  );

  test(
    'K. switching which sources are active costs an in-progress draft nothing',
    () async {
      // P1-3's second line, run instead of promised. Switching which sources
      // are active means a different launch in this app (ADR 0009 derives them
      // once, from `API_BASE_URL`), so what has to be true is that a draft's
      // durability does not depend on the shape it was typed in. Which
      // registrations each shape carries is `test/unit/di/`'s business; this
      // case is about the bytes on disk between two launches.
      final directory = Directory.systemTemp.createTempSync('local_first_k');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/belog.sqlite');

      // Launch 1: local-only, signed out, no client. The author types into an
      // article that never got a row, and the launch ends there - the state a
      // killed process leaves, written the way the editor writes it.
      final offline = AppDatabase.open(file);
      final offlineLocator = GetIt.asNewInstance();
      registerLocalOnlyModules(
        offlineLocator,
        offline,
        ContentSourceRegistry.localOnlyLaunch,
      );
      final localOnly = offlineLocator<LocalArticleRepository>();
      _ok(
        await localOnly.putAutosave(
          LocalAutosave(
            articleId: LocalArticleIds.newDraftSlot,
            title: '切源前起的头',
            body: '两个形状之间没有落库的字',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );
      await offlineLocator.reset();
      await offline.close();

      // Launch 2: same device, a build with a backend and an account. The
      // editor opens empty-looking and finds the draft; a save moves it onto a
      // row, which is the point of the slot.
      final online = AppDatabase.open(file);
      final onlineRepo = LocalArticleRepositoryImpl(
        SqliteLocalArticleStore(online),
      );
      final editor = _editor(onlineRepo, id: null);
      await editor.load();
      expect(editor.state.recovered, isTrue, reason: '另一个形状起的草稿不该在换形状时变成没写过');
      expect(editor.state.body, '两个形状之间没有落库的字');
      expect(_ok(await onlineRepo.list()), isEmpty, reason: '读回来不是替他建一篇');
      editor.edit(title: '切源前起的头', body: '今天写完了');
      expect(await editor.flush(), isTrue);
      expect(
        _ok(await onlineRepo.getAutosave(LocalArticleIds.newDraftSlot)),
        isNull,
        reason: '行有了，槽就该空',
      );
      await editor.close();
      await online.close();

      // Launch 3: back to local-only. The article is there, the slot is not.
      final backOffline = AppDatabase.open(file);
      addTearDown(backOffline.close);
      final back = LocalArticleRepositoryImpl(
        SqliteLocalArticleStore(backOffline),
      );
      final titles = _ok(await back.list()).map((a) => a.title).toList();
      expect(titles, ['切源前起的头']);
      expect(_ok(await back.getAutosave(LocalArticleIds.newDraftSlot)), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
