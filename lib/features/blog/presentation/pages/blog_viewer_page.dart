import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/views/article_view_recorder.dart';
import 'package:belog/features/blog/domain/read_aloud/read_aloud_settings.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/domain/usecases/get_related_articles.dart';
import 'package:belog/features/blog/presentation/read_aloud/speech_coordinator.dart';
import 'package:belog/features/blog/presentation/bloc/blog_liked/blog_liked_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_viewer/blog_viewer_cubit.dart';
import 'package:belog/features/blog/presentation/viewer/reader_text_size_controller.dart';
import 'package:belog/features/blog/presentation/viewer/viewer_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:belog/router/route_paths.dart';

/// Shows a single article.
///
/// The page is opened from cards with the already fetched article passed as
/// `extra`, and from deep links (or a restored process) with only [blogId];
/// [BlogViewerCubit] loads the article in that case. Like state lives in a
/// page-scoped [BlogLikedBloc] created with this route.
class BlogViewerPage extends StatefulWidget {
  final String blogId;

  /// Device-local reading history sink (issue #22); injectable for tests,
  /// resolved from the service locator when absent.
  final ReadingHistoryStore? historyStore;

  /// Related-articles rider loader (issue #19); same injection pattern.
  final GetRelatedArticles? getRelatedArticles;

  /// Optional, best-effort view telemetry; injectable for reader tests.
  final RecordArticleView? recordArticleView;

  /// Injectable device speech and navigation boundaries for reader tests.
  final SpeechCoordinator? speechCoordinator;
  final ReadAloudPreferences? readAloudPreferences;
  final RouteObserver<PageRoute<dynamic>>? readAloudRouteObserver;

  /// The reader's text size; injectable for tests, resolved from the service
  /// locator when absent.
  final ReaderTextSizeController? textSize;

  /// The source the article being read belongs to.
  ///
  /// The reader shows one source's articles, and everything it offers belongs
  /// to that source: the reading position, the like state, the comments and
  /// the share link all belong to the article's own source, because the same
  /// id in another source is a different article (ADR 0003's identity rule).
  ///
  /// The route that opened the article knows which source it is - the card
  /// that was tapped carries the article, and a deep link carries the
  /// source the app is reading. The default is the no-wave one, which is what
  /// a launch without a remote source has.
  final ContentSourceId source;

  const BlogViewerPage({
    super.key,
    required this.blogId,
    this.historyStore,
    this.getRelatedArticles,
    this.recordArticleView,
    this.speechCoordinator,
    this.readAloudPreferences,
    this.readAloudRouteObserver,
    this.textSize,
    this.source = ContentSourceId.nowave,
  });

  @override
  State<BlogViewerPage> createState() => _BlogViewerPageState();
}

class _BlogViewerPageState extends State<BlogViewerPage> {
  /// Guards the history write so retries and like refreshes do not spam
  /// the store (the upsert would deduplicate anyway, but skip for free).
  String? _historyRecordedFor;
  final Set<String> _viewRecorded = {};
  final Set<String> _viewScheduled = {};

  /// Where the reader left this article last time, read once when the page
  /// opens; null until known, or when there is nothing to pick up.
  double? _resumeAt;

  /// The position last written, so a scroll that ends where it began does
  /// not write again.
  double? _savedProgress;

  @override
  void initState() {
    super.initState();
    // Opened from a card, the article is already here: the cubit starts
    // loaded and the listener below never hears a change, so the history
    // entry was only ever written for deep links. Record it now.
    final state = context.read<BlogViewerCubit>().state;
    // The listener below asks whether it is saved once the article loads; an
    // article that arrived already loaded is asked here. A draft has no save
    // toggle to fill in (see ReaderAppBar), so it is never asked.
    if (state is BlogViewerLoaded && !state.blog.isDraft) _checkIfIsLiked();
    unawaited(_loadResumePoint());
    final audience = _audience;
    if (state is BlogViewerLoaded && audience != null) {
      unawaited(_recordReadingHistory(audience, state.blog));
    }
  }

  ReadingHistoryStore? get _store {
    if (widget.historyStore case final store?) return store;
    final locator = GetIt.instance;
    return locator.isRegistered<ReadingHistoryStore>()
        ? locator<ReadingHistoryStore>()
        : null;
  }

  String? get _signedInUserId {
    final state = context.read<AppUserCubit>().state;
    return state is AppUserLoggedIn && state.user.id.isNotEmpty
        ? state.user.id
        : null;
  }

  /// Whose reading history this read belongs to.
  ///
  /// The account that is signed in, when there is one. Otherwise the
  /// device - but only for a source that keeps a history for a reader who is
  /// not signed in. A source whose history belongs to an account records
  /// nothing for a guest, because a row nobody can be shown again is a row
  /// that only takes space.
  ///
  /// Null means there is no history to write: the source keeps none, or the
  /// reader is a guest of a source whose history follows the account.
  ReadingAudience? get _audience {
    if (!_keepsHistory) return null;
    final userId = _signedInUserId;
    if (userId != null) return ReadingAudience.account(userId);
    if (!_capabilities.guestReadingHistory) return null;
    return ReadingAudience.device;
  }

  /// Whether this source keeps a reading history for what it was read.
  ///
  /// The history is device-local and per account, so a source without an
  /// account has nothing to attach one to - and asking would only create
  /// rows nobody can read.
  bool get _keepsHistory => _capabilities.readingHistory;

  /// What the source of the article being read can do.
  ///
  /// Read from the registry rather than from the scope below, because the
  /// scope is established by the build and `initState` runs before it. The
  /// two answers agree: the scope wraps the reader in *this* source, so a
  /// widget under it asks the same question and gets the same answer.
  ///
  /// The fallback is the launch's active source, which is what a reader
  /// without a registry of its own gets - a container that has not decided
  /// anything yet must not lose its buttons.
  ContentSourceCapabilities get _capabilities =>
      context.sourceOf(widget.source)?.capabilities ??
      activeSourceCapabilities();

  /// The source the article being read belongs to.
  ///
  /// The reader shows one source's articles, and the history row belongs to
  /// that source: the same id in another source is a different article
  /// (ADR 0003's identity rule).
  ContentSourceId get _articleSource => widget.source;

  /// Positions are kept with the reading history, so - like it - only for a
  /// signed-in reader, and a failed read only means opening at the top.
  Future<void> _loadResumePoint() async {
    final audience = _audience;
    final store = _store;
    if (audience == null || store == null) return;
    try {
      final progress = await store.progressOf(
        audience: audience,
        blogId: widget.blogId,
        source: _articleSource,
      );
      if (!mounted || progress == null) return;
      _savedProgress = progress;
      setState(() => _resumeAt = progress);
    } catch (e, stackTrace) {
      AppLogger.error(
        'reading the resume point failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _saveProgress(double progress) async {
    final audience = _audience;
    final store = _store;
    if (audience == null || store == null) return;
    final saved = _savedProgress;
    if (saved != null && (saved - progress).abs() < 0.01) return;
    _savedProgress = progress;
    try {
      await store.saveProgress(
        audience: audience,
        blogId: widget.blogId,
        progress: progress,
        source: _articleSource,
      );
    } catch (e, stackTrace) {
      AppLogger.error(
        'saving the reading position failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  void _checkIfIsLiked() {
    final appUserState = context.read<AppUserCubit>().state;

    // A source that keeps no likes has no like state to ask about, and the
    // question would be sent to a server that never heard of this article:
    // the answer would be a failure, and the reader would see a like button
    // that is not there.
    if (!_capabilities.likes) return;

    if (appUserState is AppUserLoggedIn) {
      context.read<BlogLikedBloc>().add(
        GetIsBlogLiked(userId: appUserState.user.id, blogId: widget.blogId),
      );
    }
  }

  /// Reading history is device-local (issue #22): it belongs to an account,
  /// or to the device when the source keeps a history for a reader who is
  /// not signed in. Failures are swallowed - the reader must never break
  /// because a bookkeeping write failed.
  ///
  /// A draft is the author's own preview, not reading: it stays out of the
  /// history, as it stays out of the view count.
  Future<void> _recordReadingHistory(
    ReadingAudience audience,
    Blog blog,
  ) async {
    if (blog.isDraft || !_keepsHistory) return;
    final key = '${audience.key}_${blog.id}';
    if (_historyRecordedFor == key) return;
    _historyRecordedFor = key;
    final store = _store;
    if (store == null) return;
    try {
      await store.record(audience: audience, blog: blog);
    } catch (e, stackTrace) {
      AppLogger.error(
        'recording the reading history failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  /// Schedule only after a frame displaying this edition completed. The initial
  /// state may already be loaded (card navigation), so a state listener alone
  /// would miss it. Retries/rebuilds on this route do not send another beacon.
  void _scheduleView(Blog blog) {
    if (blog.isDraft ||
        blog.id.isEmpty ||
        !const {'zh-CN', 'zh-TW', 'en'}.contains(blog.locale)) {
      return;
    }
    final key = '${blog.id}\u0000${blog.locale}';
    if (_viewRecorded.contains(key) || !_viewScheduled.add(key)) return;
    PreparedArticleView? operation;
    try {
      final recorder =
          widget.recordArticleView ??
          (GetIt.instance.isRegistered<RecordArticleView>()
              ? GetIt.instance<RecordArticleView>()
              : null);
      operation = recorder?.prepare(blog);
    } catch (_) {
      _viewScheduled.remove(key);
      return;
    }
    final prepared = operation;
    if (prepared == null) {
      _viewScheduled.remove(key);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewScheduled.remove(key);
      if (!mounted) return;
      final current = context.read<BlogViewerCubit>().state;
      if (current is! BlogViewerLoaded ||
          current.blog.id != blog.id ||
          current.blog.locale != blog.locale ||
          current.blog.isDraft) {
        return;
      }
      _viewRecorded.add(key);
      _sendView(prepared);
    });
  }

  Future<void> _sendView(PreparedArticleView operation) async {
    try {
      await operation();
    } catch (_) {
      // Optional telemetry must not change content, trigger a snackbar, or
      // retry after an uncertain network outcome.
    }
  }

  void _requestLogin() {
    final currentLocation = GoRouterState.of(context).uri.toString();
    context.push(RoutePaths.withRedirect(RoutePaths.login, currentLocation));
  }

  /// Only the author sees their draft, but the check stays explicit; and a
  /// body only the web editor can carry losslessly is not offered here.
  bool _canEditDraft(Blog blog) =>
      blog.isDraft &&
      blog.editableBody != null &&
      _signedInUserId == blog.posterId;

  /// Opens the draft in the editor of this tab's branch: the profile branch
  /// has its own; every other tab uses the feed's. A save or publish there
  /// answers `true`, and the preview reloads to show what changed.
  Future<void> _editDraft(Blog blog) async {
    final inProfile = GoRouterState.of(
      context,
    ).uri.path.startsWith('${RoutePaths.profile}/');
    final changed = await context.push<bool>(
      inProfile ? RoutePaths.profileEditor : RoutePaths.editor,
      extra: blog,
    );
    if (changed == true && mounted) {
      unawaited(context.read<BlogViewerCubit>().load(widget.blogId));
    }
  }

  /// The related-articles use case is an optional decoration, not part of
  /// reading the article: an unregistered one must hide that section rather
  /// than throw a red screen over the whole page. The registration itself is
  /// kept from drifting by `service_locator_registration_test`.
  GetRelatedArticles? _relatedArticles() {
    if (widget.getRelatedArticles != null) return widget.getRelatedArticles;
    return GetIt.instance.isRegistered<GetRelatedArticles>()
        ? GetIt.instance<GetRelatedArticles>()
        : null;
  }

  @override
  Widget build(BuildContext context) {
    // The reader belongs to the source that holds the article, not to
    // whatever source happens to be active: the two are the same as long as
    // there is one remote source, and the difference is what keeps the
    // reader's buttons honest when they are not (ADR 0003).
    //
    // A source this launch does not hold leaves the reader unwrapped, and an
    // unwrapped reader asks the launch's active source - which is what a
    // device-only launch wants.
    final source = context.sourceOf(widget.source);
    final reader = BlocConsumer<BlogViewerCubit, BlogViewerState>(
      listener: (context, state) {
        if (state is BlogViewerFailure) {
          showSnackBar(context, localizedFailure(context.l10n, state.failure));
        } else if (state is BlogViewerLoaded) {
          final appUserState = context.read<AppUserCubit>().state;
          if (appUserState is AppUserLoggedIn && !state.blog.isDraft) {
            // The like state belongs to the source that keeps likes; a
            // source that keeps none has no state to ask about.
            if (_capabilities.likes) {
              context.read<BlogLikedBloc>().add(
                GetIsBlogLiked(
                  userId: appUserState.user.id,
                  blogId: state.blog.id,
                ),
              );
            }
          }
          // The history belongs to whoever the read belongs to: the account
          // that is signed in, or the device when the source keeps a history
          // for a reader who is not.
          final audience = _audience;
          if (audience != null && !state.blog.isDraft) {
            unawaited(_recordReadingHistory(audience, state.blog));
          }
        }
      },
      builder: (context, state) {
        if (state is BlogViewerLoaded) {
          final blog = state.blog;
          _scheduleView(blog);
          // A draft is a preview: no related reading, and no reading place to
          // keep or offer - the author is checking the text, not reading it.
          final draft = blog.isDraft;
          return ViewerScaffold(
            blog: blog,
            onRequestLogin: _requestLogin,
            getRelatedArticles: draft ? null : _relatedArticles(),
            speechCoordinator:
                widget.speechCoordinator ??
                (GetIt.instance.isRegistered<SpeechCoordinator>()
                    ? GetIt.instance<SpeechCoordinator>()
                    : null),
            readAloudPreferences:
                widget.readAloudPreferences ??
                (GetIt.instance.isRegistered<ReadAloudPreferences>()
                    ? GetIt.instance<ReadAloudPreferences>()
                    : null),
            readAloudRouteObserver: widget.readAloudRouteObserver,
            resumeAt: draft ? null : _resumeAt,
            onProgress: draft ? null : _saveProgress,
            onEditDraft: _canEditDraft(blog) ? () => _editDraft(blog) : null,
            textSize:
                widget.textSize ??
                (GetIt.instance.isRegistered<ReaderTextSizeController>()
                    ? GetIt.instance<ReaderTextSizeController>()
                    : null),
          );
        }
        if (state is BlogViewerFailure) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(NoWaveSpacing.page),
                child: NoWaveStatus(
                  message: localizedFailure(context.l10n, state.failure),
                  actionLabel: context.l10n.actionRetry,
                  onAction: () =>
                      context.read<BlogViewerCubit>().load(widget.blogId),
                ),
              ),
            ),
          );
        }
        return const Scaffold(body: Center(child: NoWaveLoadingLabel()));
      },
    );
    if (source == null) return reader;
    return ContentSourceScope(source: source, child: reader);
  }
}
