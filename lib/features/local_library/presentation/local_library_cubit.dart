import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

enum LocalLibraryStatus { ready, failed }

class LocalLibraryState extends Equatable {
  const LocalLibraryState({
    this.status = LocalLibraryStatus.ready,
    this.articles = const [],
    this.query = '',
  });

  final LocalLibraryStatus status;
  final List<LocalArticle> articles;
  final String query;

  LocalLibraryState copyWith({
    LocalLibraryStatus? status,
    List<LocalArticle>? articles,
    String? query,
  }) => LocalLibraryState(
    status: status ?? this.status,
    articles: articles ?? this.articles,
    query: query ?? this.query,
  );

  @override
  List<Object?> get props => [status, articles, query];
}

/// The Local article list. It reads the device library only: no account,
/// no network, and no dependency on the no-wave session.
class LocalLibraryCubit extends Cubit<LocalLibraryState> {
  LocalLibraryCubit(this._repository) : super(const LocalLibraryState());

  final LocalArticleRepository _repository;

  /// Each search gets a number; an answer to an older query is dropped so a
  /// slow earlier search cannot overwrite the list the user is looking at.
  int _request = 0;

  Future<void> load({String query = ''}) async {
    final request = ++_request;
    final result = await _repository.list(
      query: query.trim().isEmpty ? null : query,
    );
    if (isClosed || request != _request) return;
    final articles = result.fold<List<LocalArticle>?>((_) => null, (a) => a);
    emit(
      articles == null
          ? state.copyWith(status: LocalLibraryStatus.failed, query: query)
          : state.copyWith(
              status: LocalLibraryStatus.ready,
              articles: articles,
              query: query,
            ),
    );
  }

  /// Deletes [id] and refreshes the list. The caller has already asked the
  /// author to confirm; this method does not ask again.
  Future<bool> delete(String id) async {
    final result = await _repository.delete(id);
    final deleted = result.fold<bool>((_) => false, (_) => true);
    if (isClosed) return deleted;
    if (deleted) {
      await load(query: state.query);
    } else {
      emit(state.copyWith(status: LocalLibraryStatus.failed));
    }
    return deleted;
  }
}
