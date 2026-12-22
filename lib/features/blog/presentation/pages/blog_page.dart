import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_list_note.dart';
import 'package:belog/core/design/components/no_wave_end_mark.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/design/components/no_wave_entrance.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/components/no_wave_sliding_tabs.dart';
import 'package:belog/core/common/widgets/no_wave_masthead.dart';
import 'package:belog/core/common/widgets/no_wave_section_heading.dart';
import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/features/blog/presentation/notion/mapping_words.dart';
import 'package:belog/features/blog/presentation/source/feed_source_line.dart';
import 'package:belog/features/blog/presentation/tag_navigation.dart';
import 'package:belog/features/blog/presentation/widgets/blog_card.dart';
import 'package:belog/features/blog/presentation/widgets/blog_feed_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:belog/router/route_paths.dart';

class BlogPage extends StatefulWidget {
  const BlogPage({
    super.key,
    this.clock = DateTime.now,
    this.sourceStatus = ContentSourceStatus.deviceOnly,
  });

  /// The clock the dateline reads; injectable so a test can pin the day.
  final DateTime Function() clock;

  /// Where this launch's articles come from, for the line above the feed.
  ///
  /// Injected by the router rather than read from a container, which is how the
  /// Local library's own source line already works: a build that has no remote
  /// source and a launch that switched away from one both answer through this
  /// value, and the page needs no registry to say where its list came from.
  final ContentSourceStatus sourceStatus;

  @override
  State<BlogPage> createState() => _BlogPageState();
}

class _BlogPageState extends State<BlogPage> with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reconcileViewerAndRefresh();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reconcileViewerAndRefresh();
  }

  void _fetchFirstPage() {
    context.read<BlogBloc>().add(const BlogFetchFirstPage());
  }

  String? _viewerId(AppUserState state) =>
      state is AppUserLoggedIn ? state.user.id : null;

  void _reconcileViewerAndRefresh() {
    final bloc = context.read<BlogBloc>();
    final viewerId = _viewerId(context.read<AppUserCubit>().state);
    final current = bloc.state;
    // A page may be reattached after an account change happened elsewhere.
    // Listener callbacks only observe future changes, not the initial state.
    if (current.kind == BlogFeedKind.following &&
        current.viewerId != viewerId) {
      bloc.add(BlogViewerChanged(viewerId));
    } else {
      bloc.add(const BlogFetchFirstPage());
    }
  }

  void _selectFeed(BlogFeedKind kind, BlogState state) {
    final viewerId = _viewerId(context.read<AppUserCubit>().state);
    if (kind == state.kind &&
        (kind != BlogFeedKind.following || state.viewerId == viewerId)) {
      return;
    }
    if (kind == BlogFeedKind.following &&
        (viewerId == null || viewerId.isEmpty)) {
      showSnackBar(context, context.l10n.signInRequired);
      context.push(RoutePaths.withRedirect(RoutePaths.login, RoutePaths.feed));
      return;
    }
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    context.read<BlogBloc>().add(
      BlogFetchFirstPage(
        kind: kind,
        viewerId: kind == BlogFeedKind.following ? viewerId : null,
      ),
    );
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      context.read<BlogBloc>().add(const BlogLoadMore());
    }
  }

  Future<void> _refreshBlogs() async {
    _fetchFirstPage();
    await context.read<BlogBloc>().stream.firstWhere(
      (state) => state is BlogLoaded || state is BlogListFailure,
    );
  }

  Future<void> _openEditor() async {
    final published = await context.push<bool>(RoutePaths.editor);
    if (published == true && mounted) _fetchFirstPage();
  }

  @override
  Widget build(BuildContext context) {
    final viewerId = context.select<AppUserCubit, String?>(
      (cubit) => _viewerId(cubit.state),
    );
    return BlocListener<LocaleBloc, LocaleState>(
      // A content-language change (issue #108) starts a new paging session;
      // two interface choices that resolve to the same content language keep
      // the current one.
      listenWhen: (previous, current) => previous.content != current.content,
      listener: (context, state) =>
          context.read<BlogBloc>().add(const BlogFetchFirstPage()),
      child: _viewerScope(viewerId),
    );
  }

  /// Keeps the rendered feed tied to the account it was fetched for (#104).
  Widget _viewerScope(String? viewerId) {
    return BlocListener<AppUserCubit, AppUserState>(
      listenWhen: (previous, current) =>
          _viewerId(previous) != _viewerId(current),
      listener: (context, state) =>
          context.read<BlogBloc>().add(BlogViewerChanged(_viewerId(state))),
      child: Scaffold(
        appBar: AppBar(
          // The masthead starts on the same edge as the column under it, on
          // a phone (the gutter) and on a wide window (the column's margin).
          titleSpacing: NoWaveColumn.inset(MediaQuery.sizeOf(context).width),
          title: const NoWaveMasthead(),
        ),
        body: BlocConsumer<BlogBloc, BlogState>(
          listener: (context, state) {
            if (state is BlogListFailure &&
                (state.kind != BlogFeedKind.following ||
                    state.viewerId == viewerId)) {
              showSnackBar(
                context,
                localizedFailure(context.l10n, state.failure),
              );
            }
          },
          builder: (context, state) => Column(
            children: [
              // Said before the list, not under it: the question "where are
              // these from" is asked before the first card is read, and the
              // sheet it opens changes what the tabs above will fetch.
              _contentWidth(
                FeedSourceLine(
                  status: widget.sourceStatus,
                  onManageNotion: () => context.push(RoutePaths.notionSource),
                ),
              ),
              _feedSelector(state),
              Expanded(
                child: NoWaveRefresh(
                  onRefresh: _refreshBlogs,
                  child: _buildBody(state, viewerId),
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: BlocSelector<AppUserCubit, AppUserState, bool>(
          selector: (state) => state is AppUserLoggedIn,
          builder: (context, isLoggedIn) => isLoggedIn
              ? FloatingActionButton(
                  onPressed: _openEditor,
                  tooltip: context.l10n.newPostTooltip,
                  child: const Icon(Icons.add),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _feedSelector(BlogState state) {
    final l10n = context.l10n;
    // The orders this source can be read in. A source without a server has
    // only its own list; asking it for "popular" would be a request it
    // cannot answer, so the tab is not offered at all.
    final kinds = _feedKinds;
    if (kinds.isEmpty) return const SizedBox.shrink();
    // The order the feed is showing, as a place in the tabs above. A feed
    // whose order the source does not offer - a reader who switched source
    // while "popular" was open - shows the first tab instead.
    final selected = kinds.indexOf(state.kind);
    // The words start where the column below starts (the inset is the page
    // gutter), and the hairline under them runs a gutter wider on each side.
    return NoWaveColumn(
      maxWidth: NoWaveSizes.contentColumn + 2 * NoWaveSpacing.page,
      child: Padding(
        padding: const EdgeInsets.only(top: NoWaveSpacing.small),
        child: NoWaveSlidingTabs(
          labels: [
            for (final kind in kinds)
              switch (kind) {
                BlogFeedKind.latest => l10n.feedTabLatest,
                BlogFeedKind.featured => l10n.feedTabFeatured,
                BlogFeedKind.popular => l10n.feedTabPopular,
                BlogFeedKind.following => l10n.feedTabFollowing,
              },
          ],
          selected: selected < 0 ? 0 : selected,
          onSelected: (index) => _selectFeed(kinds[index], state),
        ),
      ),
    );
  }

  /// The orders the source of this feed can be read in.
  ///
  /// Asked of the source the feed belongs to, and answered by its
  /// capabilities. A launch without a registry answers with every order,
  /// because a container that has not decided anything must not lose its
  /// tabs.
  List<BlogFeedKind> get _feedKinds {
    final kinds = context.sourceCapabilities.feedKinds;
    if (kinds.isEmpty) return const <BlogFeedKind>[];
    // The order of the tabs is the order of the enum, whatever the source
    // allows: a source that allows "latest" and "popular" shows them in
    // that order, not in the order of its set.
    return BlogFeedKind.values.where(kinds.contains).toList();
  }

  DateTime _clock() => widget.clock();

  Widget _heading(BlogFeedKind kind) {
    final l10n = context.l10n;
    final title = switch (kind) {
      BlogFeedKind.latest => l10n.feedHeading,
      BlogFeedKind.featured => l10n.feedTabFeatured,
      BlogFeedKind.popular => l10n.feedTabPopular,
      BlogFeedKind.following => l10n.feedTabFollowing,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NoWaveSectionHeading(
          title: title,
          companion: kind == BlogFeedKind.latest
              ? l10n.feedHeadingCompanion
              : null,
          // Today's date over the heading, like the dateline of a paper:
          // the feed is an edition, not an endless stream. It is the only
          // line there - a strapline saying what the app is repeated the
          // masthead.
          aside: formatDateline(Localizations.localeOf(context), _clock()),
        ),
        if (kind == BlogFeedKind.popular) ...[
          const SizedBox(height: NoWaveSpacing.small),
          Text(
            l10n.feedPopularDescription,
            style: NoWaveTypography.meta(context),
          ),
        ],
      ],
    );
  }

  Widget _contentWidth(Widget child) => NoWaveColumn(child: child);

  /// What this page's source knows about its own columns, said once.
  ///
  /// A Notion table read with a column name it does not have, or with a column
  /// whose type the app cannot read, becomes an article with a hole in it and
  /// no explanation: no date, no tags, and nothing on screen saying why. The
  /// rows report it, `NotionBlogRepository` counts it, and this says it - one
  /// line per column, at the head of the list, next to the way to fix it
  /// (ADR 0016).
  ///
  /// Three findings is the ceiling on purpose. The report is about a
  /// configuration and not about the reader, and a wall of diagnostics over a
  /// feed is a wall a reader learns to walk past; the settings page the action
  /// leads to lists every one of them.
  ///
  /// A capped query gets its own quiet line for the same reason the cache
  /// does: the rows are real and the list is usable, and only the belief that
  /// the reader has reached the end of the table would be wrong.
  List<Widget> _sourceFindings(BlogLoaded? loaded) {
    if (loaded == null) return const [];
    final l10n = context.l10n;
    final findings = loaded.mappingFindings;
    return [
      if (findings.isNotEmpty) ...[
        const SizedBox(height: NoWaveSpacing.small),
        NoWaveNotice(
          message: l10n.notionMappingFeedNotice(findings.length),
          tone: NoWaveNoticeTone.warning,
          actionLabel: l10n.notionMappingFeedAction,
          onAction: () => context.push(RoutePaths.notionSource),
        ),
        for (final finding in findings.take(3))
          Padding(
            padding: const EdgeInsets.only(top: NoWaveSpacing.xs),
            child: Text(
              notionFindingSentence(l10n, finding),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (findings.length > 3)
          Padding(
            padding: const EdgeInsets.only(top: NoWaveSpacing.xs),
            child: Text(
              l10n.notionMappingFeedMore(findings.length - 3),
              style: NoWaveTypography.metaLabel(context),
            ),
          ),
      ],
      if (loaded.incompleteReason != null) ...[
        const SizedBox(height: NoWaveSpacing.small),
        NoWaveNotice(
          message: l10n.feedIncompleteNotice,
          tone: NoWaveNoticeTone.info,
        ),
      ],
    ];
  }

  Widget _statusList(Widget status, BlogFeedKind kind) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(
      NoWaveSpacing.page,
      NoWaveSpacing.large,
      NoWaveSpacing.page,
      NoWaveSpacing.section,
    ),
    children: [
      _contentWidth(_heading(kind)),
      const SizedBox(height: NoWaveSpacing.section),
      _contentWidth(status),
    ],
  );

  Widget _buildBody(BlogState state, String? viewerId) {
    final l10n = context.l10n;
    // A session event can reach the UI before the queued bloc reset. Hide
    // the old viewer's follow list immediately, even for that brief frame.
    if (state.kind == BlogFeedKind.following &&
        (viewerId == null || viewerId != state.viewerId)) {
      return _statusList(
        NoWaveStatus(message: l10n.signInRequired),
        state.kind,
      );
    }
    final blogs = _visibleBlogs(state);
    final isCached = _visibleSource(state) == BlogFeedSource.cache;
    if (blogs.isEmpty &&
        (state is BlogInitial || state is BlogFirstPageLoading)) {
      // The heading is static, so it is drawn while the articles are not: the
      // list grows into the space it already occupies instead of pushing the
      // page down after the first frame.
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          NoWaveSpacing.page,
          NoWaveSpacing.large,
          NoWaveSpacing.page,
          NoWaveSpacing.section,
        ),
        children: [
          _contentWidth(
            Padding(
              padding: const EdgeInsets.only(bottom: NoWaveSpacing.large),
              child: _heading(state.kind),
            ),
          ),
          _contentWidth(BlogFeedSkeleton(semanticLabel: l10n.loadingArticles)),
        ],
      );
    }
    if (state is BlogListFailure && blogs.isEmpty) {
      return _statusList(
        NoWaveStatus(
          message: localizedFailure(l10n, state.failure),
          actionLabel: l10n.actionRetry,
          onAction: _fetchFirstPage,
        ),
        state.kind,
      );
    }
    if (blogs.isEmpty) {
      final emptyMessage = switch (state.kind) {
        BlogFeedKind.latest => l10n.feedEmpty,
        BlogFeedKind.featured => l10n.feedFeaturedEmpty,
        BlogFeedKind.popular => l10n.feedPopularEmpty,
        BlogFeedKind.following => l10n.feedFollowingEmpty,
      };
      return _statusList(
        isCached
            ? NoWaveStatus(
                message: l10n.feedCachedEmpty,
                actionLabel: l10n.actionRetry,
                onAction: _fetchFirstPage,
              )
            : NoWaveStatus(message: emptyMessage),
        state.kind,
      );
    }

    final loaded = state is BlogLoaded ? state : null;
    final loadingMore =
        state is BlogLoaded && state.isLoadingMore && !state.hasReachedMax;
    final reachedMax = state is BlogLoaded && state.hasReachedMax;
    final depthLimited = state is BlogLoaded && state.depthLimited;
    final failure = state is BlogListFailure ? state.failure : null;
    final hasFooter = loadingMore || reachedMax || failure != null;
    // A different feed is a new entrance; a refresh or next page is not.
    return NoWaveEntranceScope(
      generation: state.kind,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          NoWaveSpacing.page,
          NoWaveSpacing.large,
          NoWaveSpacing.page,
          NoWaveSpacing.section,
        ),
        itemCount: 1 + blogs.length + (hasFooter ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) {
            return _contentWidth(
              Padding(
                padding: const EdgeInsets.only(bottom: NoWaveSpacing.large),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _heading(state.kind),
                    if (isCached) ...[
                      const SizedBox(height: NoWaveSpacing.small),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          l10n.feedCachedNotice,
                          style: NoWaveTypography.meta(context),
                        ),
                      ),
                    ],
                    ..._sourceFindings(loaded),
                  ],
                ),
              ),
            );
          }
          final articleIndex = index - 1;
          if (articleIndex == blogs.length) {
            if (failure != null) {
              // The snackbar already announced it; the note stays quiet and
              // keeps the reason next to the retry once the snackbar is gone.
              return _contentWidth(
                NoWaveListNote(
                  message: localizedFailure(l10n, failure),
                  actionLabel: l10n.actionRetry,
                  onAction: _fetchFirstPage,
                ),
              );
            }
            if (loadingMore) {
              return Padding(
                padding: const EdgeInsets.all(NoWaveSpacing.medium),
                child: Center(
                  child: NoWaveLoadingLabel(
                    semanticLabel: l10n.loadingMoreArticles,
                    compact: true,
                  ),
                ),
              );
            }
            if (depthLimited) {
              // The order ended, not the library: say where reading can continue
              // instead of claiming there is nothing more.
              return _contentWidth(
                NoWaveListNote(
                  message: l10n.feedPopularDepthLimit,
                  actionLabel: l10n.feedPopularDepthAction,
                  onAction: () => _selectFeed(BlogFeedKind.latest, state),
                ),
              );
            }
            // The bottom of the feed is printed like the end of an article,
            // so the last card reads as last, not as a page still loading.
            return _contentWidth(
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: NoWaveSpacing.large,
                ),
                child: NoWaveEndMark(
                  label: isCached ? l10n.feedCachedNoMore : l10n.feedNoMore,
                ),
              ),
            );
          }
          final blog = blogs[articleIndex];
          return _contentWidth(
            NoWaveEntrance(
              index: articleIndex,
              child: BlogCard(
                blog: blog,
                featured: articleIndex == 0,
                index: articleIndex + 1,
                onTagTap: (tag) => openTagArticles(context, tag),
                onTap: () =>
                    context.push(RoutePaths.view(blog.id), extra: blog),
              ),
            ),
          );
        },
      ),
    );
  }

  BlogFeedSource? _visibleSource(BlogState state) {
    if (state is BlogLoaded) return state.source;
    if (state is BlogFirstPageLoading) return state.previousSource;
    if (state is BlogListFailure && state.previousState != null) {
      return _visibleSource(state.previousState!);
    }
    return null;
  }

  List<Blog> _visibleBlogs(BlogState state) {
    if (state is BlogLoaded) return state.blogs;
    if (state is BlogFirstPageLoading) return state.previousBlogs;
    if (state is BlogListFailure && state.previousState != null) {
      return _visibleBlogs(state.previousState!);
    }
    return const [];
  }
}
