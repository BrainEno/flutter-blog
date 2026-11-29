import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/core/utils/search_debounce.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Whether the library currently reflects storage.
enum LocalLibraryStatus { loading, ready, failed }

class LocalLibraryState {
  const LocalLibraryState({
    this.status = LocalLibraryStatus.loading,
    this.articles = const [],
    this.query = '',
    this.failure,
  });

  final LocalLibraryStatus status;
  final List<LocalArticle> articles;

  /// The filter these rows were produced by, so the field and the list cannot
  /// disagree while a debounced search is in flight.
  final String query;
  final Failure? failure;

  bool get isEmpty => articles.isEmpty;

  LocalLibraryState copyWith({
    LocalLibraryStatus? status,
    List<LocalArticle>? articles,
    String? query,
    Failure? failure,
  }) => LocalLibraryState(
    status: status ?? this.status,
    articles: articles ?? this.articles,
    query: query ?? this.query,
    failure: failure,
  );
}

/// The local article library's list: newest first, filtered by title or body.
///
/// It never asks for a session and never touches the network; the whole state
/// comes from [LocalArticleRepository]. The search box is debounced with the
/// app's shared 300ms pause, so typing does not re-query SQLite per keystroke.
class LocalLibraryCubit extends Cubit<LocalLibraryState> {
  LocalLibraryCubit(this._repository)
    : _debounce = SearchDebounce(),
      super(const LocalLibraryState());

  final LocalArticleRepository _repository;
  final SearchDebounce _debounce;

  Future<void> load() => _load(state.query);

  /// Typing handler: takes effect after the pause, and only if the text moved.
  void setQuery(String query) {
    final trimmed = query.trim();
    if (trimmed == state.query) return;
    _debounce(() => unawaited(_load(trimmed)));
  }

  /// Drops the pending query and shows everything again.
  Future<void> clearQuery() {
    _debounce.cancel();
    return _load('');
  }

  /// Deletes one article and reloads the list. Answers whether a row went.
  Future<bool> remove(LocalArticleId id) async {
    final removed = await _repository.delete(id).then((either) => either.fold(
      (failure) => false,
      (value) => value,
    ));
    if (removed) await _load(state.query);
    return removed;
  }

  Future<void> _load(String query) async {
    emit(state.copyWith(status: LocalLibraryStatus.loading, query: query));
    final result = await _repository.list(query: query);
    if (isClosed) return;
    result.fold<void>(
      (failure) => emit(
        state.copyWith(
          status: LocalLibraryStatus.failed,
          failure: failure,
          articles: const [],
        ),
      ),
      (articles) => emit(
        state.copyWith(
          status: LocalLibraryStatus.ready,
          articles: articles,
          failure: null,
        ),
      ),
    );
  }

  @override
  Future<void> close() {
    _debounce.dispose();
    return super.close();
  }
}
