// Scenarios A-J of the round-2 brief, run as `flutter test` against a real
// SQLite database (in memory, or a temp file where persistence matters). They
// are not on-device `integration_test` runs: the device-level checks are listed
// as open items in the PR.
import 'dart:io';

import 'package:belog/boot/startup_mode.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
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
  String newId = _id,
}) => LocalEditorCubit(
  repository: repository,
  articleId: id,
  debounce: _debounce,
  now: () => _t0,
  newId: () => newId,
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
      registerLocalOnlyModules(locator, database);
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
    registerLocalOnlyModules(locator, database);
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
    'J1. a second editor of one article is read-only, not a rival',
    () async {
      _ok(await repository.create(_article(body: 'base')));
      final a = _editor(repository);
      final b = _editor(repository);
      addTearDown(a.close);
      addTearDown(b.close);
      await a.load();
      await b.load();

      expect(b.state.openElsewhere, isTrue);
      b.edit(title: 'Title', body: 'from B');
      a.edit(title: 'Title', body: 'from A');
      expect(await a.flush(), isTrue);
      expect(await b.flush(), isTrue);

      final stored = _ok(await repository.get(_id));
      expect(stored?.body, 'from A');
      expect(stored?.revision, 1);
      expect(_ok(await repository.list()), hasLength(1));
    },
  );

  test(
    'J2. a write that loses a race becomes a copy, nothing is lost',
    () async {
      _ok(await repository.create(_article(body: 'base')));
      final a = _editor(repository, newId: 'local:fedcba9876543210');
      addTearDown(a.close);
      await a.load();

      // Another writer, outside this editor, commits first.
      _ok(
        await repository.commit(
          _article(body: 'from other'),
          expectedRevision: 0,
        ),
      );

      a.edit(title: 'Title', body: 'from A');
      expect(await a.flush(), isTrue);
      expect(a.state.savedAsCopy, isTrue);

      expect(_ok(await repository.get(_id))?.body, 'from other');
      final copies = _ok(await repository.list()).where((x) => x.id != _id);
      expect(copies.map((x) => x.body), ['from A']);
    },
  );
}
