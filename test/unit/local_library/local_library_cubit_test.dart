import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_library_cubit.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 11, 29, 8);

LocalArticle _article(String id, String title, String body) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

void main() {
  late AppDatabase database;
  late LocalArticleRepository repository;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    await repository.create(_article('local:aaaa', 'Alpha', 'first body'));
    await repository.create(_article('local:bbbb', 'Beta', 'needle inside'));
  });

  tearDown(() async {
    await database.close();
  });

  test('loads every article and filters by query without a session', () async {
    final cubit = LocalLibraryCubit(repository);
    addTearDown(cubit.close);
    await cubit.load();
    expect(cubit.state.articles.length, 2);

    await cubit.load(query: 'needle');
    expect(cubit.state.articles.map((a) => a.id), ['local:bbbb']);
    expect(cubit.state.query, 'needle');
  });

  test('delete removes the article and refreshes the current query', () async {
    final cubit = LocalLibraryCubit(repository);
    addTearDown(cubit.close);
    await cubit.load(query: 'needle');
    expect(await cubit.delete('local:bbbb'), isTrue);
    expect(cubit.state.articles, isEmpty);
    final stored = (await repository.get('local:bbbb')).fold(
      (failure) => fail(failure.message),
      (article) => article,
    );
    expect(stored, isNull);
  });
}
