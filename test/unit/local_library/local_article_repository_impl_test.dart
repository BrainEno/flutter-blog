import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

final _t0 = DateTime.utc(2026, 11, 29, 8);
const _id = 'local:0123456789abcdef';

LocalArticle _article({
  String id = _id,
  String title = 'T',
  String body = 'B',
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  createdAt: _t0,
  updatedAt: _t0,
);

T _right<T>(Either<Failure, T> result) => result.fold(
  (failure) =>
      fail('expected success, got ${failure.code}: ${failure.message}'),
  (value) => value,
);

Failure _left<T>(Either<Failure, T> result) => result.fold(
  (failure) => failure,
  (value) => fail('expected failure, got $value'),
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

  test('create then get round-trips the article at revision 0', () async {
    _right(await repository.create(_article(title: 'Hello')));
    final stored = _right(await repository.get(_id));
    expect(stored?.title, 'Hello');
    expect(stored?.revision, 0);
  });

  test('a missing article is a null read, not a failure', () async {
    expect(_right(await repository.get('local:ffff')), isNull);
  });

  test('a non-Local id is refused as a storage failure, not written', () async {
    final failure = _left(await repository.create(_article(id: 'nowave-slug')));
    expect(failure.code, LocalArticleFailureCodes.storage);
    expect(_right(await repository.list()), isEmpty);
  });

  test(
    'commit at the read revision advances it and clears the buffer',
    () async {
      _right(await repository.create(_article()));
      _right(
        await repository.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'T',
            body: 'buffered',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );
      // The buffer holds the text this commit writes, so it is cleared.
      // A buffer with other text is kept (see the sqlite store tests).
      final saved = _right(
        await repository.commit(
          _article(body: 'buffered'),
          expectedRevision: 0,
        ),
      );
      expect(saved.revision, 1);
      expect(_right(await repository.getAutosave(_id)), isNull);
    },
  );

  test(
    'a stale commit fails with the conflict code and keeps the row',
    () async {
      _right(await repository.create(_article()));
      _right(
        await repository.commit(_article(body: 'first'), expectedRevision: 0),
      );
      final failure = _left(
        await repository.commit(_article(body: 'second'), expectedRevision: 0),
      );
      expect(failure.code, LocalArticleFailureCodes.conflict);
      expect(_right(await repository.get(_id))?.body, 'first');
    },
  );

  test(
    'a commit to a deleted article is notFound and does not revive it',
    () async {
      _right(await repository.create(_article()));
      _right(await repository.delete(_id));
      final failure = _left(
        await repository.commit(_article(body: 'late'), expectedRevision: 0),
      );
      expect(failure.code, LocalArticleFailureCodes.notFound);
      expect(_right(await repository.get(_id)), isNull);
    },
  );

  test(
    'an autosave for a deleted article is refused and leaves no buffer',
    () async {
      _right(await repository.create(_article()));
      _right(await repository.delete(_id));
      final failure = _left(
        await repository.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'T',
            body: 'late',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );
      expect(failure.code, LocalArticleFailureCodes.notFound);
      expect(_right(await repository.getAutosave(_id)), isNull);
    },
  );

  test('search matches titles and the library filters by it', () async {
    _right(await repository.create(_article(title: 'Alpha notes')));
    _right(await repository.create(_article(id: 'local:aaaa', title: 'Beta')));
    final hits = _right(await repository.list(query: 'alpha'));
    expect(hits.map((a) => a.title), ['Alpha notes']);
  });

  test('delete removes the article and its autosave buffer together', () async {
    _right(await repository.create(_article()));
    _right(
      await repository.putAutosave(
        LocalAutosave(
          articleId: _id,
          title: 'T',
          body: 'x',
          baseRevision: 0,
          savedAt: _t0,
        ),
      ),
    );
    _right(await repository.delete(_id));
    expect(_right(await repository.get(_id)), isNull);
    expect(_right(await repository.getAutosave(_id)), isNull);
  });

  test(
    'discardAutosave drops a buffer that still matches, and only that',
    () async {
      _right(await repository.create(_article()));
      _right(
        await repository.putAutosave(
          LocalAutosave(
            articleId: _id,
            title: 'T',
            body: 'typed by A',
            baseRevision: 0,
            savedAt: _t0,
          ),
        ),
      );

      // Text that differs from the buffer belongs to another writer: kept.
      _right(
        await repository.discardAutosave(_id, title: 'T', body: 'typed by B'),
      );
      expect(_right(await repository.getAutosave(_id))?.body, 'typed by A');

      _right(
        await repository.discardAutosave(_id, title: 'T', body: 'typed by A'),
      );
      expect(_right(await repository.getAutosave(_id)), isNull);
    },
  );

  test('a single writer lease is held until it is released', () {
    expect(repository.tryLeaseArticle(_id), isTrue);
    expect(repository.tryLeaseArticle(_id), isFalse);
    expect(repository.tryLeaseArticle('local:other'), isTrue);

    repository.releaseArticle(_id);
    expect(repository.tryLeaseArticle(_id), isTrue);
  });
}
