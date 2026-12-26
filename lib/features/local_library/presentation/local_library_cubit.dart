import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/domain/local_library_query_engine.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

enum LocalLibraryStatus { ready, failed }

/// How the Local article list orders its visible rows.
enum LocalLibrarySortOrder { updatedDesc, createdDesc, titleAsc }

class LocalLibraryState extends Equatable {
  const LocalLibraryState({
    this.status = LocalLibraryStatus.ready,
    this.articles = const [],
    this.query = '',
    this.selectedFolder,
    this.availableFolders = const [],
    this.sortOrder = LocalLibrarySortOrder.updatedDesc,
    this.snippets = const {},
  });

  final LocalLibraryStatus status;
  final List<LocalArticle> articles;
  final String query;

  /// Active folder filter, or `null` when showing every folder.
  final String? selectedFolder;

  /// Distinct non-empty folder names known across the library, sorted A–Z.
  ///
  /// Kept separate from [articles] so selecting a folder or narrowing a search
  /// does not hide the other folder chips the author may want to switch to.
  final List<String> availableFolders;

  final LocalLibrarySortOrder sortOrder;

  /// Optional search excerpt keyed by [LocalArticle.id] when a query matched
  /// body or summary text.
  final Map<String, String> snippets;

  bool get hasActiveFilter => query.trim().isNotEmpty || selectedFolder != null;

  LocalLibraryState copyWith({
    LocalLibraryStatus? status,
    List<LocalArticle>? articles,
    String? query,
    String? selectedFolder,
    bool clearSelectedFolder = false,
    List<String>? availableFolders,
    LocalLibrarySortOrder? sortOrder,
    Map<String, String>? snippets,
  }) => LocalLibraryState(
    status: status ?? this.status,
    articles: articles ?? this.articles,
    query: query ?? this.query,
    selectedFolder: clearSelectedFolder
        ? null
        : (selectedFolder ?? this.selectedFolder),
    availableFolders: availableFolders ?? this.availableFolders,
    sortOrder: sortOrder ?? this.sortOrder,
    snippets: snippets ?? this.snippets,
  );

  @override
  List<Object?> get props => [
    status,
    articles,
    query,
    selectedFolder,
    availableFolders,
    sortOrder,
    snippets,
  ];
}

/// The Local article list. It reads the device library only: no account,
/// no network, and no dependency on the no-wave session.
class LocalLibraryCubit extends Cubit<LocalLibraryState> {
  LocalLibraryCubit(this._repository) : super(const LocalLibraryState());

  final LocalArticleRepository _repository;

  /// Each search/filter gets a number; an answer to an older query is dropped
  /// so a slow earlier search cannot overwrite the list the user is looking at.
  int _request = 0;

  Future<void> load({
    String? query,
    String? folder,
    bool clearFolder = false,
    LocalLibrarySortOrder? sortOrder,
  }) async {
    final nextQuery = query ?? state.query;
    final nextFolder = clearFolder ? null : (folder ?? state.selectedFolder);
    final nextSort = sortOrder ?? state.sortOrder;
    final request = ++_request;

    final trimmedQuery = nextQuery.trim();
    final result = await _repository.list(folder: nextFolder);
    if (isClosed || request != _request) return;

    final loaded = result.fold<List<LocalArticle>?>((_) => null, (a) => a);
    if (loaded == null) {
      emit(
        state.copyWith(
          status: LocalLibraryStatus.failed,
          query: nextQuery,
          selectedFolder: nextFolder,
          clearSelectedFolder: nextFolder == null,
          sortOrder: nextSort,
        ),
      );
      return;
    }

    // Refresh the full folder catalog on unfiltered loads; when filtered,
    // merge any newly seen folder so chips stay stable without extra roundtrips.
    final nextFolders = (trimmedQuery.isEmpty && nextFolder == null)
        ? _extractFolders(loaded)
        : _mergeFolders(state.availableFolders, loaded);

    final List<LocalArticle> visible;
    final Map<String, String> snippets;
    if (trimmedQuery.isEmpty) {
      visible = _sortArticles(loaded, nextSort);
      snippets = const {};
    } else {
      final hits = LocalLibraryQueryEngine.search(loaded, trimmedQuery);
      visible = _sortArticles([for (final hit in hits) hit.article], nextSort);
      snippets = Map<String, String>.unmodifiable({
        for (final hit in hits)
          if (hit.snippet != null && hit.snippet!.text.trim().isNotEmpty)
            hit.article.id: hit.snippet!.text,
      });
    }

    emit(
      state.copyWith(
        status: LocalLibraryStatus.ready,
        articles: visible,
        query: nextQuery,
        selectedFolder: nextFolder,
        clearSelectedFolder: nextFolder == null,
        availableFolders: nextFolders,
        sortOrder: nextSort,
        snippets: snippets,
      ),
    );
  }

  /// Selects a folder filter (or `null` for all folders) and reloads.
  Future<void> selectFolder(String? folder) =>
      load(folder: folder, clearFolder: folder == null);

  /// Updates the sort order immediately in memory without an extra DB read.
  void setSortOrder(LocalLibrarySortOrder order) {
    if (order == state.sortOrder) return;
    emit(
      state.copyWith(
        sortOrder: order,
        articles: _sortArticles(state.articles, order),
      ),
    );
  }

  /// Clears both search query and folder filter and reloads the full library.
  Future<void> resetFilters() => load(query: '', clearFolder: true);

  /// Deletes [id] and refreshes the list. The caller has already asked the
  /// author to confirm; this method does not ask again.
  Future<bool> delete(String id) async {
    final result = await _repository.delete(id);
    final deleted = result.fold<bool>((_) => false, (_) => true);
    if (isClosed) return deleted;
    if (deleted) {
      await load();
    } else {
      emit(state.copyWith(status: LocalLibraryStatus.failed));
    }
    return deleted;
  }

  static List<String> _extractFolders(List<LocalArticle> articles) {
    final folders = <String>{};
    for (final article in articles) {
      final folder = article.folder?.trim();
      if (folder != null && folder.isNotEmpty) {
        folders.add(folder);
      }
    }
    final list = folders.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return List<String>.unmodifiable(list);
  }

  static List<String> _mergeFolders(
    List<String> existing,
    List<LocalArticle> loaded,
  ) {
    final folders = <String>{...existing};
    for (final article in loaded) {
      final folder = article.folder?.trim();
      if (folder != null && folder.isNotEmpty) {
        folders.add(folder);
      }
    }
    final list = folders.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return List<String>.unmodifiable(list);
  }

  static List<LocalArticle> _sortArticles(
    List<LocalArticle> articles,
    LocalLibrarySortOrder order,
  ) {
    final copy = List<LocalArticle>.of(articles);
    switch (order) {
      case LocalLibrarySortOrder.updatedDesc:
        copy.sort((a, b) {
          final byUpdated = b.updatedAt.compareTo(a.updatedAt);
          return byUpdated != 0 ? byUpdated : a.id.compareTo(b.id);
        });
      case LocalLibrarySortOrder.createdDesc:
        copy.sort((a, b) {
          final byCreated = b.createdAt.compareTo(a.createdAt);
          return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
        });
      case LocalLibrarySortOrder.titleAsc:
        copy.sort((a, b) {
          final aTitle = a.title.trim().toLowerCase();
          final bTitle = b.title.trim().toLowerCase();
          final byTitle = aTitle.compareTo(bTitle);
          return byTitle != 0 ? byTitle : b.updatedAt.compareTo(a.updatedAt);
        });
    }
    return List<LocalArticle>.unmodifiable(copy);
  }
}
