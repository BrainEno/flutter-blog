import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_library_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

LocalArticle _article({
  required String id,
  required String title,
  String? folder,
  required DateTime createdAt,
  required DateTime updatedAt,
}) => LocalArticle(
  id: id,
  title: title,
  body: 'Body of $title',
  folder: folder,
  createdAt: createdAt,
  updatedAt: updatedAt,
);

class _InMemoryLocalRepo implements LocalArticleRepository {
  _InMemoryLocalRepo(List<LocalArticle> initial)
    : _items = List<LocalArticle>.of(initial);

  final List<LocalArticle> _items;
  bool failList = false;
  bool failDelete = false;
  Completer<void>? gate;

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) async {
    if (gate != null) await gate!.future;
    if (failList) return left(Failure.storage(cause: 'disk busy'));
    final q = query?.trim().toLowerCase();
    final filtered = _items.where((article) {
      if (folder != null && article.folder?.trim() != folder) return false;
      if (q != null && q.isNotEmpty) {
        final inTitle = article.title.toLowerCase().contains(q);
        final inBody = article.body.toLowerCase().contains(q);
        if (!inTitle && !inBody) return false;
      }
      return true;
    }).toList();
    return right(filtered);
  }

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) async {
    for (final item in _items) {
      if (item.id == id) return right(item);
    }
    return right(null);
  }

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async {
    _items.add(article);
    return right(article);
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    final index = _items.indexWhere((a) => a.id == article.id);
    if (index >= 0) _items[index] = article;
    return right(article);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async =>
      right(null);

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) async =>
      right(null);

  @override
  Future<Either<Failure, void>> delete(String id) async {
    if (failDelete) return left(Failure.storage(cause: 'delete refused'));
    _items.removeWhere((a) => a.id == id);
    return right(null);
  }
}

void main() {
  final sampleArticles = [
    _article(
      id: 'local:a',
      title: 'Zebra Essay',
      folder: 'essays',
      createdAt: DateTime.utc(2026, 1, 10),
      updatedAt: DateTime.utc(2026, 5, 1),
    ),
    _article(
      id: 'local:b',
      title: 'Alpha Notes',
      folder: 'notes',
      createdAt: DateTime.utc(2026, 4, 20),
      updatedAt: DateTime.utc(2026, 4, 25),
    ),
    _article(
      id: 'local:c',
      title: 'Beta Draft',
      folder: null,
      createdAt: DateTime.utc(2026, 3, 15),
      updatedAt: DateTime.utc(2026, 6, 1),
    ),
  ];

  group('LocalLibraryCubit folder filtering & sorting', () {
    test(
      'loads articles sorted by updatedDesc and extracts sorted folders',
      () async {
        final repo = _InMemoryLocalRepo(sampleArticles);
        final cubit = LocalLibraryCubit(repo);
        addTearDown(cubit.close);

        await cubit.load();

        expect(cubit.state.status, LocalLibraryStatus.ready);
        expect(cubit.state.articles.map((a) => a.id), [
          'local:c',
          'local:a',
          'local:b',
        ]);
        expect(cubit.state.availableFolders, ['essays', 'notes']);
        expect(cubit.state.hasActiveFilter, isFalse);
      },
    );

    test(
      'selecting a folder filters rows while preserving availableFolders',
      () async {
        final repo = _InMemoryLocalRepo(sampleArticles);
        final cubit = LocalLibraryCubit(repo);
        addTearDown(cubit.close);

        await cubit.load();
        await cubit.selectFolder('essays');

        expect(cubit.state.selectedFolder, 'essays');
        expect(cubit.state.hasActiveFilter, isTrue);
        expect(cubit.state.articles.map((a) => a.id), ['local:a']);
        expect(cubit.state.availableFolders, ['essays', 'notes']);

        await cubit.selectFolder(null);
        expect(cubit.state.selectedFolder, isNull);
        expect(cubit.state.articles.length, 3);
      },
    );

    test(
      'setSortOrder reorders articles by createdDesc and titleAsc',
      () async {
        final repo = _InMemoryLocalRepo(sampleArticles);
        final cubit = LocalLibraryCubit(repo);
        addTearDown(cubit.close);

        await cubit.load();

        cubit.setSortOrder(LocalLibrarySortOrder.createdDesc);
        expect(cubit.state.articles.map((a) => a.id), [
          'local:b',
          'local:c',
          'local:a',
        ]);

        cubit.setSortOrder(LocalLibrarySortOrder.titleAsc);
        expect(cubit.state.articles.map((a) => a.title), [
          'Alpha Notes',
          'Beta Draft',
          'Zebra Essay',
        ]);
      },
    );

    test('resetFilters clears both query and folder filter', () async {
      final repo = _InMemoryLocalRepo(sampleArticles);
      final cubit = LocalLibraryCubit(repo);
      addTearDown(cubit.close);

      await cubit.load();
      await cubit.load(query: 'Alpha', folder: 'essays');
      expect(cubit.state.articles, isEmpty);
      expect(cubit.state.hasActiveFilter, isTrue);

      await cubit.resetFilters();
      expect(cubit.state.query, isEmpty);
      expect(cubit.state.selectedFolder, isNull);
      expect(cubit.state.hasActiveFilter, isFalse);
      expect(cubit.state.articles.length, 3);
    });

    test(
      'drops stale in-flight query responses when a newer load starts',
      () async {
        final repo = _InMemoryLocalRepo(sampleArticles);
        final cubit = LocalLibraryCubit(repo);
        addTearDown(cubit.close);

        final firstGate = Completer<void>();
        repo.gate = firstGate;
        final firstLoad = cubit.load(query: 'Zebra');

        repo.gate = null;
        await cubit.load(query: 'Alpha');
        expect(cubit.state.articles.map((a) => a.id), ['local:b']);

        firstGate.complete();
        await firstLoad;
        expect(cubit.state.query, 'Alpha');
        expect(cubit.state.articles.map((a) => a.id), ['local:b']);
      },
    );

    test(
      'delete refreshes the active filtered list and reports failures honestly',
      () async {
        final repo = _InMemoryLocalRepo(sampleArticles);
        final cubit = LocalLibraryCubit(repo);
        addTearDown(cubit.close);

        await cubit.load();
        await cubit.selectFolder('essays');
        expect(cubit.state.articles.length, 1);

        expect(await cubit.delete('local:a'), isTrue);
        expect(cubit.state.articles, isEmpty);

        repo.failDelete = true;
        expect(await cubit.delete('local:b'), isFalse);
        expect(cubit.state.status, LocalLibraryStatus.failed);
      },
    );
  });
}
