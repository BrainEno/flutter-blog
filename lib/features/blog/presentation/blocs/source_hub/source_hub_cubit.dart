import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// State for the source hub: which source is active, what each one reports,
/// and the articles of the active source.
///
/// It is deliberately one cubit rather than one per source: the brief's
/// requirement that "switching sources must not lose the open article" is a
/// property of a single writer of [selectedSourceId] plus [openArticleRef].
/// The open article is only cleared when the author explicitly drops it; a
/// switch keeps the reference so the UI can restore it, and re-selects the
/// article by **namespaced id** so a `local:1` never opens `notion:1`.
class SourceHubCubit extends Cubit<SourceHubState> {
  SourceHubCubit({required this.sources}) : super(const SourceHubState());

  final ArticleSourceManager sources;

  int _generation = 0;

  /// Reads every source's status and the active source's first page.
  Future<void> load({bool keepArticles = false}) async {
    await sources.ensureRestored();
    final generation = ++_generation;
    final previous = state;
    emit(
      state.copyWith(
        activeSourceId: sources.activeId,
        isBusy: true,
        clearFailure: true,
        articles: keepArticles ? previous.articles : const [],
        clearNextCursor: !keepArticles,
      ),
    );
    final statuses = await sources.statuses();
    final active = sources.activeId;
    final result = await sources.active.list(
      const ArticleQuery(includeDrafts: true, limit: 20),
    );
    if (isClosed || generation != _generation) return;
    result.match(
      (failure) => emit(
        state.copyWith(
          isBusy: false,
          statuses: statuses,
          activeSourceId: active,
          failure: failure,
        ),
      ),
      (page) => emit(
        state.copyWith(
          isBusy: false,
          statuses: statuses,
          activeSourceId: active,
          articles: page.items,
          nextCursor: page.nextCursor?.isEmpty ?? true ? null : page.nextCursor,
          isComplete: page.isComplete,
          clearFailure: true,
        ),
      ),
    );
  }

  /// Pages in the next slice of the active source, appending rather than
  /// replacing so a long library does not reload from the top.
  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.isLoadingMore || state.isBusy) return;
    final generation = _generation;
    emit(state.copyWith(isLoadingMore: true, clearFailure: true));
    final result = await sources.active.list(
      ArticleQuery(includeDrafts: true, limit: 20, cursor: cursor),
    );
    if (isClosed || generation != _generation) return;
    result.match(
      (failure) => emit(state.copyWith(isLoadingMore: false, failure: failure)),
      (page) => emit(
        state.copyWith(
          isLoadingMore: false,
          articles: [...state.articles, ...page.items],
          nextCursor: page.nextCursor?.isEmpty ?? true ? null : page.nextCursor,
          isComplete: page.isComplete,
        ),
      ),
    );
  }

  /// Switches the active source.
  ///
  /// The open article is *kept*: it is remembered in [SourceHubState
  /// .openArticleRef] so the editor can put it back when the author returns to
  /// the source it belongs to, and switching does not touch any source's data
  /// or credentials. Articles are replaced by the new source's first page only
  /// after the choice was stored, so a failed write leaves the UI and the
  /// preference agreeing.
  Future<void> select(ArticleSourceId id) async {
    if (id == sources.activeId) return;
    final chosen = await sources.select(id);
    if (isClosed) return;
    final failure = chosen.fold((failure) => failure, (_) => null);
    if (failure != null) {
      emit(state.copyWith(failure: failure));
      return;
    }
    emit(
      state.copyWith(
        activeSourceId: id,
        clearFailure: true,
        clearArticles: true,
        clearNextCursor: true,
        canRestoreOpenArticle: _belongsToOpen(id),
      ),
    );
    await load();
  }

  bool _belongsToOpen(ArticleSourceId id) =>
      state.openArticleRef?.source == id;

  /// Remembers the article being edited, so a source switch can restore it.
  void rememberOpenArticle(ArticleRef? ref) {
    emit(state.copyWith(openArticleRef: ref, clearOpenArticleRef: ref == null));
  }

  /// Clears a transient failure without touching the loaded page.
  void clearFailure() => emit(state.copyWith(clearFailure: true));

  // The manager is app-wide: this cubit observes it and must not dispose it, or
  // leaving the source screen would break the next visit.
}

class SourceHubState extends Equatable {
  const SourceHubState({
    this.activeSourceId = ArticleSourceId.local,
    this.statuses = const [],
    this.articles = const [],
    this.nextCursor,
    this.isComplete = true,
    this.isBusy = false,
    this.isLoadingMore = false,
    this.failure,
    this.openArticleRef,
    this.canRestoreOpenArticle = false,
  });

  final ArticleSourceId activeSourceId;
  final List<ArticleSourceStatus> statuses;
  final List<Article> articles;

  /// Null when the active source has no further page.
  final String? nextCursor;
  final bool isComplete;
  final bool isBusy;
  final bool isLoadingMore;
  final Failure? failure;

  /// The article that was open when the source changed, if any.
  final ArticleRef? openArticleRef;

  /// True when [openArticleRef] belongs to the now-active source.
  final bool canRestoreOpenArticle;

  ArticleSourceStatus? statusOf(ArticleSourceId id) {
    for (final status in statuses) {
      if (status.source == id) return status;
    }
    return null;
  }

  ArticleSourceCapabilities get capabilities =>
      statusOf(activeSourceId)?.capabilities ?? ArticleSourceCapabilities.local;

  bool get isEmpty => !isBusy && failure == null && articles.isEmpty;

  SourceHubState copyWith({
    ArticleSourceId? activeSourceId,
    List<ArticleSourceStatus>? statuses,
    List<Article>? articles,
    String? nextCursor,
    bool? isComplete,
    bool? isBusy,
    bool? isLoadingMore,
    Failure? failure,
    ArticleRef? openArticleRef,
    bool? canRestoreOpenArticle,
    bool clearFailure = false,
    bool clearArticles = false,
    bool clearNextCursor = false,
    bool clearOpenArticleRef = false,
  }) => SourceHubState(
    activeSourceId: activeSourceId ?? this.activeSourceId,
    statuses: statuses ?? this.statuses,
    articles: clearArticles ? const [] : (articles ?? this.articles),
    nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
    isComplete: isComplete ?? this.isComplete,
    isBusy: isBusy ?? this.isBusy,
    isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    failure: clearFailure ? null : (failure ?? this.failure),
    openArticleRef: clearOpenArticleRef
        ? null
        : (openArticleRef ?? this.openArticleRef),
    canRestoreOpenArticle:
        canRestoreOpenArticle ?? this.canRestoreOpenArticle,
  );

  @override
  List<Object?> get props => [
    activeSourceId,
    statuses,
    articles,
    nextCursor,
    isComplete,
    isBusy,
    isLoadingMore,
    failure,
    openArticleRef,
    canRestoreOpenArticle,
  ];
}
