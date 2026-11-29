import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/files/local_article_files_port.dart';
import 'package:belog/features/blog/domain/sources/local_article_store.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:belog/features/blog/domain/sources/article_publisher.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// The device library: the list, the filters, deleting, importing and
/// exporting, and publishing one article to a connected source.
///
/// Filtering happens in SQLite through [SqliteLocalArticleStore.list], so a
/// long library does not have to be held in memory to be searched. The search
/// term is debounced by the page (not here) because the page owns the field.
class LocalLibraryCubit extends Cubit<LocalLibraryState> {
  LocalLibraryCubit({
    required this.store,
    required this.files,
    required this.publisher,
    this.defaultTarget,
  }) : super(const LocalLibraryState());

  final LocalArticleStore store;
  final LocalArticleFilesPort files;
  final ArticlePublisher publisher;

  /// The source the "publish" action offers first: the one the author last
  /// published to, or the first connected target.
  final ArticleSourceId? defaultTarget;

  int _generation = 0;

  Future<void> load({bool keepList = false}) async {
    final generation = ++_generation;
    emit(
      state.copyWith(
        isLoading: true,
        clearFailure: true,
        articles: keepList ? state.articles : const [],
        clearNextCursor: !keepList,
      ),
    );
    final query = ArticleQuery(
      search: state.query,
      tag: state.tag,
      includeDrafts: true,
      limit: 50,
    );
    final listed = await store.list(query: query);
    final folders = await store.folders();
    final targets = publisher.publishTargets;
    if (isClosed || generation != _generation) return;
    listed.match(
      (failure) => emit(state.copyWith(isLoading: false, failure: failure)),
      (page) {
        // The publish busy marker belongs to the row that started it; a reload
        // is how every finished publish ends, so it is cleared here.
        final items = state.draftsOnly
            ? page.items.where((article) => article.isDraft).toList()
            : page.items;
        final filtered = state.folder == null
            ? items
            : items
                  .where((article) => (article.folder ?? '') == state.folder)
                  .toList();
        emit(
          state.copyWith(
            isLoading: false,
            clearPublishingKey: true,
            articles: filtered,
            nextCursor: page.nextCursor?.isEmpty ?? true
                ? null
                : page.nextCursor,
            isComplete: page.isComplete,
            folders: folders.getRight().toNullable() ?? state.folders,
            publishTargets: targets,
            clearFailure: true,
          ),
        );
      },
    );
  }

  Future<void> setQuery(String query) async {
    if (query == state.query) return;
    emit(state.copyWith(query: query));
    await load();
  }

  Future<void> setFolder(String? folder) async {
    emit(state.copyWith(folder: folder, clearFolder: folder == null));
    await load();
  }

  Future<void> setDraftsOnly(bool value) async {
    emit(state.copyWith(draftsOnly: value));
    await load();
  }

  /// Deletes an article. The page confirms first; this writes directly and
  /// reports the outcome, because a confirmation that then silently failed
  /// would leave the row on screen with no explanation.
  Future<bool> delete(Article article) async {
    final result = await store.delete(article.ref.id);
    return result.match(
      (failure) {
        emit(state.copyWith(failure: failure));
        return false;
      },
      (_) async {
        emit(
          state.copyWith(
            articles: [
              for (final item in state.articles)
                if (item.ref.key != article.ref.key) item,
            ],
          ),
        );
        return true;
      },
    );
  }

  /// Imports [bytes] as a new draft and returns it.
  Future<Article?> importFile({
    required String fileName,
    required List<int> bytes,
  }) async {
    emit(state.copyWith(isImporting: true, clearFailure: true));
    final result = await files.importFile(fileName: fileName, bytes: bytes);
    if (isClosed) return null;
    final failure = result.fold((failure) => failure, (_) => null);
    if (failure != null) {
      emit(state.copyWith(isImporting: false, failure: failure));
      return null;
    }
    final created = result.getRight().toNullable();
    emit(
      state.copyWith(
        isImporting: false,
        lastImported: created?.title,
        clearLastImported: created == null,
      ),
    );
    await load(keepList: true);
    return created;
  }

  /// Exports [article] as [format]. Returns the written file, or null.
  Future<String?> exportArticle(
    Article article,
    ArticleFileFormat format,
  ) async {
    emit(state.copyWith(isExporting: true, clearFailure: true));
    final result = await files.exportArticle(article, format);
    if (isClosed) return null;
    emit(
      state.copyWith(
        isExporting: false,
        exportedPath: result.getRight().toNullable()?.path,
        clearExportedPath: result.isLeft(),
        failure: result.fold((failure) => failure, (_) => null),
      ),
    );
    return result.getRight().toNullable()?.path;
  }

  Future<int?> exportBackup() async {
    emit(state.copyWith(isExporting: true, clearFailure: true));
    final result = await files.exportBackup();
    if (isClosed) return null;
    if (result.isLeft()) {
      emit(
        state.copyWith(
          isExporting: false,
          failure: result.getLeft().toNullable(),
        ),
      );
      return null;
    }
    final count = state.articles.length;
    emit(state.copyWith(isExporting: false, backedUpCount: count));
    return count;
  }

  /// Restores a backup the author picked. The page confirms first: a restore
  /// can replace articles this device already holds.
  Future<int?> restoreBackup(List<int> bytes) async {
    emit(state.copyWith(isRestoring: true, clearFailure: true));
    final result = await files.tryRestoreBackup(
      bytes,
      findByRemote: (article) => article.remote == null
          ? Future<Article?>.value(null)
          : store.findByRemote(article.remote!.source, article.remote!.id),
    );
    if (isClosed) return null;
    if (result == null) {
      emit(
        state.copyWith(
          isRestoring: false,
          failure: const Failure(
            '这不是本应用写的备份',
            kind: FailureKind.validation,
            code: 'local.import_not_a_backup',
          ),
        ),
      );
      return null;
    }
    final failure = result.fold((failure) => failure, (_) => null);
    final count = result.getRight().toNullable();
    emit(
      state.copyWith(
        isRestoring: false,
        restoredCount: count,
        failure: failure,
      ),
    );
    if (failure == null) await load(keepList: true);
    return count;
  }

  /// Publishes [article] to [target], creating or updating as the link allows.
  ///
  /// [confirmedOverwrite] is only true after the page showed the remote edit
  /// and the author chose to replace it.
  Future<PublishResult?> publish(
    Article article,
    ArticleSourceId target, {
    bool copyOnly = false,
    bool confirmedOverwrite = false,
  }) async {
    emit(state.copyWith(publishingKey: article.ref.key, clearFailure: true));
    final result = await publisher.publishLocal(
      article: article,
      target: target,
      mode: copyOnly ? PublishMode.copy : PublishMode.publishLinked,
      confirmedOverwrite: confirmedOverwrite,
    );
    if (isClosed) return null;
    final failure = result.fold((failure) => failure, (_) => null);
    if (failure != null) {
      emit(state.copyWith(publishingKey: null, failure: failure));
      return null;
    }
    final published = result.getRight().toNullable();
    emit(
      state.copyWith(
        publishingKey: null,
        lastPublish: published,
        backedUpCount: state.backedUpCount,
      ),
    );
    await load(keepList: true);
    return published;
  }

  void clearFailure() => emit(state.copyWith(clearFailure: true));

  void clearAnnouncement() => emit(
    state.copyWith(
      clearFailure: true,
      clearLastImported: true,
      clearLastPublish: true,
      clearRestoredCount: true,
      clearBackedUpCount: true,
      clearExportedPath: true,
    ),
  );
}

class LocalLibraryState extends Equatable {
  const LocalLibraryState({
    this.articles = const [],
    this.folders = const [],
    this.publishTargets = const [],
    this.query = '',
    this.tag,
    this.folder,
    this.draftsOnly = false,
    this.nextCursor,
    this.isComplete = true,
    this.isLoading = false,
    this.isImporting = false,
    this.isExporting = false,
    this.isRestoring = false,
    this.publishingKey,
    this.lastImported,
    this.lastPublish,
    this.restoredCount,
    this.backedUpCount,
    this.exportedPath,
    this.failure,
  });

  final List<Article> articles;
  final List<String> folders;
  final List<ArticleSourceId> publishTargets;
  final String query;
  final String? tag;
  final String? folder;
  final bool draftsOnly;
  final String? nextCursor;
  final bool isComplete;
  final bool isLoading;
  final bool isImporting;
  final bool isExporting;
  final bool isRestoring;

  /// The id key of the article a publish is running for, so only its row shows
  /// the busy state.
  final String? publishingKey;
  final String? lastImported;
  final PublishResult? lastPublish;
  final int? restoredCount;
  final int? backedUpCount;
  final String? exportedPath;
  final Failure? failure;

  bool get isBusy => isLoading || isImporting || isExporting || isRestoring;

  bool get isEmpty => !isBusy && failure == null && articles.isEmpty;

  bool get hasFilters =>
      query.trim().isNotEmpty || folder != null || draftsOnly;

  LocalLibraryState copyWith({
    List<Article>? articles,
    List<String>? folders,
    List<ArticleSourceId>? publishTargets,
    String? query,
    String? tag,
    String? folder,
    bool? draftsOnly,
    String? nextCursor,
    bool? isComplete,
    bool? isLoading,
    bool? isImporting,
    bool? isExporting,
    bool? isRestoring,
    String? publishingKey,
    String? lastImported,
    PublishResult? lastPublish,
    int? restoredCount,
    int? backedUpCount,
    String? exportedPath,
    Failure? failure,
    bool clearFailure = false,
    bool clearFolder = false,
    bool clearNextCursor = false,
    bool clearLastImported = false,
    bool clearLastPublish = false,
    bool clearRestoredCount = false,
    bool clearBackedUpCount = false,
    bool clearExportedPath = false,
    bool clearPublishingKey = false,
  }) => LocalLibraryState(
    articles: articles ?? this.articles,
    folders: folders ?? this.folders,
    publishTargets: publishTargets ?? this.publishTargets,
    query: query ?? this.query,
    tag: tag ?? this.tag,
    folder: clearFolder ? null : (folder ?? this.folder),
    draftsOnly: draftsOnly ?? this.draftsOnly,
    nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
    isComplete: isComplete ?? this.isComplete,
    isLoading: isLoading ?? this.isLoading,
    isImporting: isImporting ?? this.isImporting,
    isExporting: isExporting ?? this.isExporting,
    isRestoring: isRestoring ?? this.isRestoring,
    publishingKey: clearPublishingKey
        ? null
        : (publishingKey ?? this.publishingKey),
    lastImported: clearLastImported
        ? null
        : (lastImported ?? this.lastImported),
    lastPublish: clearLastPublish ? null : (lastPublish ?? this.lastPublish),
    restoredCount: clearRestoredCount
        ? null
        : (restoredCount ?? this.restoredCount),
    backedUpCount: clearBackedUpCount
        ? null
        : (backedUpCount ?? this.backedUpCount),
    exportedPath: clearExportedPath
        ? null
        : (exportedPath ?? this.exportedPath),
    failure: clearFailure ? null : (failure ?? this.failure),
  );

  @override
  List<Object?> get props => [
    articles,
    folders,
    publishTargets,
    query,
    tag,
    folder,
    draftsOnly,
    nextCursor,
    isComplete,
    isLoading,
    isImporting,
    isExporting,
    isRestoring,
    publishingKey,
    lastImported,
    lastPublish,
    restoredCount,
    backedUpCount,
    exportedPath,
    failure,
  ];
}
