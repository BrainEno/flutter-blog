import 'package:belog/core/design/components/no_wave_link_button.dart';
import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/components/no_wave_list_note.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/widgets/no_wave_avatar.dart';
import 'package:belog/core/common/widgets/no_wave_section_heading.dart';
import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_sliding_tabs.dart';
import 'package:belog/core/l10n/display_name_l10n.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/article_resource_opener.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/presentation/bloc/blog_by/blog_by_bloc.dart';
import 'package:belog/features/blog/presentation/tag_navigation.dart';
import 'package:belog/features/blog/presentation/widgets/blog_card.dart';
import 'package:belog/features/blog/presentation/widgets/blog_feed_skeleton.dart';
import 'package:belog/features/user/domain/entities/author_profile.dart';
import 'package:belog/features/user/domain/entities/author_relationship.dart';
import 'package:belog/features/user/presentation/bloc/author/author_cubit.dart';
import 'package:belog/router/shell_branch_location.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:belog/router/route_paths.dart';

/// Public author profile page (issue #20): who they are, the follow
/// relationship, and their published articles.
///
/// The follow state is server-resolved end to end — loads resolve
/// `isFollowing` against the viewer, and every toggle replaces the
/// profile with the fresh one the server returns. Signed-out visitors
/// are routed to login instead of a fake state; the author's own page
/// shows no follow button at all.
class AuthorPage extends StatefulWidget {
  final String userId;

  /// The whitelist plus the launcher, injectable so a test can count what the
  /// page tried to open instead of only checking that a button looks inert.
  final ArticleResourceOpener opener;

  const AuthorPage({
    super.key,
    required this.userId,
    this.opener = const ArticleResourceOpener(),
  });

  @override
  State<AuthorPage> createState() => _AuthorPageState();
}

class _AuthorPageState extends State<AuthorPage> {
  /// Which order the article list is showing.
  ///
  /// Kept on the page, not in the bloc's event, so the chips render before the
  /// first page arrives and a switch never has to wait for the old list.
  /// The two orders an author's articles can be read in, as the switch shows
  /// them.
  static const _articleOrders = [BlogFeedKind.latest, BlogFeedKind.popular];

  BlogFeedKind _articleKind = BlogFeedKind.latest;

  @override
  void initState() {
    super.initState();
    context.read<BlogByBloc>().add(
      GetBlogByPosterEvent(userId: widget.userId, kind: _articleKind),
    );
  }

  void _selectArticleOrder(BlogFeedKind kind) {
    if (kind == _articleKind) return;
    setState(() => _articleKind = kind);
    context.read<BlogByBloc>().add(
      GetBlogByPosterEvent(userId: widget.userId, kind: kind),
    );
  }

  /// What the list says after the rows: a next page, a retry, or the reason
  /// this order cannot go deeper.
  Widget _articlesFooter(BuildContext context, GetBlogsByUserSuccess state) {
    final l10n = context.l10n;
    if (state.loadingMore) {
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
    if (state.depthLimited) {
      // The order ended, not the author's work: say where reading continues
      // instead of claiming there is nothing left.
      return NoWaveListNote(
        message: l10n.feedPopularDepthLimit,
        actionLabel: l10n.feedPopularDepthAction,
        onAction: () => _selectArticleOrder(BlogFeedKind.latest),
      );
    }
    final loadMoreFailure = state.loadMoreFailure;
    if (loadMoreFailure != null) {
      return NoWaveListNote(
        message: localizedFailure(l10n, loadMoreFailure),
        actionLabel: l10n.actionRetry,
        onAction: () => context.read<BlogByBloc>().add(BlogByMoreRequested()),
        live: true,
      );
    }
    if (!state.hasMore) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(NoWaveSpacing.medium),
      child: NoWaveButton(
        label: l10n.authorArticlesLoadMore,
        variant: NoWaveButtonVariant.quiet,
        onPressed: () => context.read<BlogByBloc>().add(BlogByMoreRequested()),
      ),
    );
  }

  void _requestLogin() {
    final currentLocation = GoRouterState.of(context).uri.toString();
    context.push(RoutePaths.withRedirect(RoutePaths.login, currentLocation));
  }

  Future<void> _openWebsite(String url) async {
    // A profile's web site is server-supplied, so it answers to the same
    // whitelist as article links; the opener owns both halves of that rule.
    final outcome = await widget.opener.open(url);
    if (outcome == ArticleResourceOutcome.opened) return;
    if (!mounted) return;
    showSnackBar(
      context,
      outcome == ArticleResourceOutcome.rejected
          ? context.l10n.invalidLink
          : context.l10n.cannotOpenLink,
    );
  }

  void _openRelationships(AuthorRelationshipKind kind) {
    context.push(
      shellBranchLocation(
        GoRouterState.of(context).uri,
        RoutePaths.authorRelationships(widget.userId, kind.name),
      ),
    );
  }

  /// Opens the private-message flow with this author.
  ///
  /// The inbox behind `/profile/messages` decides whether a conversation
  /// already exists: creating one here would open a second thread with the
  /// same person, because the server treats every create as a new conversation.
  void _messageAuthor() {
    final appUserState = context.read<AppUserCubit>().state;
    if (appUserState is! AppUserLoggedIn) {
      showSnackBar(context, context.l10n.signInRequired);
      _requestLogin();
      return;
    }
    context.push(RoutePaths.messagesWith(widget.userId));
  }

  void _onFollowTap() {
    final appUserState = context.read<AppUserCubit>().state;
    if (appUserState is! AppUserLoggedIn) {
      showSnackBar(context, context.l10n.signInRequired);
      _requestLogin();
      return;
    }
    context.read<AuthorCubit>().toggleFollow();
  }

  @override
  Widget build(BuildContext context) {
    final appUserState = context.watch<AppUserCubit>().state;
    final viewerId = appUserState is AppUserLoggedIn
        ? appUserState.user.id
        : null;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.authorTitle)),
      body: BlocConsumer<AuthorCubit, AuthorState>(
        listenWhen: (previous, current) =>
            current is AuthorLoaded &&
            previous is AuthorLoaded &&
            current.followError != previous.followError &&
            current.followError.isNotEmpty,
        listener: (context, state) {
          showSnackBar(
            context,
            localizedFailure(
              context.l10n,
              (state as AuthorLoaded).followFailure!,
            ),
          );
        },
        builder: (context, state) {
          if (state is AuthorLoading) {
            return Center(
              child: NoWaveLoadingLabel(semanticLabel: context.l10n.loading),
            );
          }
          if (state is AuthorFailure) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(NoWaveSpacing.medium),
                child: NoWaveStatus(
                  message: state.error.isNotEmpty
                      ? localizedFailure(context.l10n, state.failure)
                      : context.l10n.authorMissing,
                  actionLabel: context.l10n.actionRetry,
                  onAction: () => context.read<AuthorCubit>().load(),
                ),
              ),
            );
          }
          final loaded = state as AuthorLoaded;
          final profile = loaded.profile;
          final isSelf = viewerId != null && viewerId == profile.userId;

          return ListView(
            // The app's gutter, not a tighter one: the author's name and
            // their article list sit on the same edge as every other page.
            padding: const EdgeInsets.fromLTRB(
              NoWaveSpacing.page,
              NoWaveSpacing.large,
              NoWaveSpacing.page,
              NoWaveSpacing.section,
            ),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: NoWaveSizes.contentColumn,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ProfileHeader(
                        profile: profile,
                        onOpenWebsite: _openWebsite,
                        opener: widget.opener,
                        onOpenFollowers: () => _openRelationships(
                          AuthorRelationshipKind.followers,
                        ),
                        onOpenFollowing: () => _openRelationships(
                          AuthorRelationshipKind.following,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      // Side by side rather than stacked: the follow button
                      // already sets this row's height, and growing the header
                      // pushes the article list out of reach on small screens.
                      Wrap(
                        spacing: NoWaveSpacing.small,
                        runSpacing: NoWaveSpacing.small,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _FollowButton(
                            loaded: loaded,
                            isSelf: isSelf,
                            onTap: _onFollowTap,
                          ),
                          if (!isSelf)
                            NoWaveButton(
                              label: context.l10n.messagesStart,
                              variant: NoWaveButtonVariant.quiet,
                              icon: Icons.mail_outline,
                              iconSize: NoWaveIconSize.tiny,
                              onPressed: _messageAuthor,
                            ),
                        ],
                      ),
                      const SizedBox(height: NoWaveSpacing.section),
                      const Divider(height: NoWaveSizes.divider),
                      const SizedBox(height: NoWaveSpacing.medium),
                      NoWaveSectionHeading(
                        title: context.l10n.authorArticlesTitle,
                      ),
                      const SizedBox(height: NoWaveSpacing.small),
                      // Two orders, one list at a time. `popular` is re-ranked
                      // while it is read, so it can only go as deep as the
                      // server allows - which the footer says out loud.
                      // The same switch as the home feed: words on a hairline
                      // and the orange stroke. The column is already padded,
                      // so the first word sits flush with the heading.
                      NoWaveSlidingTabs(
                        inset: 0,
                        labels: [
                          for (final kind in _articleOrders)
                            switch (kind) {
                              BlogFeedKind.popular =>
                                context.l10n.feedTabPopular,
                              _ => context.l10n.feedTabLatest,
                            },
                        ],
                        selected: _articleOrders
                            .indexOf(_articleKind)
                            .clamp(0, _articleOrders.length - 1),
                        onSelected: (index) =>
                            _selectArticleOrder(_articleOrders[index]),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      BlocBuilder<BlogByBloc, BlogByState>(
                        builder: (context, articleState) {
                          if (articleState is GetBlogsByUserLoading ||
                              articleState is BlogByInitial) {
                            return Semantics(
                              container: true,
                              child: BlogFeedSkeleton(
                                showFeatured: false,
                                semanticLabel: context.l10n.loadingArticles,
                              ),
                            );
                          }
                          if (articleState is GetBlogsByUserFailure) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: NoWaveSpacing.large,
                              ),
                              child: NoWaveStatus(
                                message: articleState.error.isNotEmpty
                                    ? localizedFailure(
                                        context.l10n,
                                        articleState.failure,
                                      )
                                    : context.l10n.authorArticlesLoadFailed,
                                actionLabel: context.l10n.actionRetry,
                                onAction: () => context.read<BlogByBloc>().add(
                                  GetBlogByPosterEvent(
                                    userId: widget.userId,
                                    kind: _articleKind,
                                  ),
                                ),
                              ),
                            );
                          }
                          final List<Blog> blogs;
                          if (articleState is GetBlogsByUserSuccess) {
                            blogs = articleState.blogs;
                          } else {
                            blogs = const <Blog>[];
                          }
                          if (blogs.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: NoWaveSpacing.large,
                              ),
                              child: Center(
                                child: NoWaveStatus(
                                  message: context.l10n.authorNoArticles,
                                ),
                              ),
                            );
                          }
                          final success = articleState as GetBlogsByUserSuccess;
                          return Column(
                            children: [
                              for (var index = 0; index < blogs.length; index++)
                                BlogCard(
                                  blog: blogs[index],
                                  index: index + 1,
                                  // The tabs' hairline is the first rule.
                                  ruled: index > 0,
                                  onTagTap: (tag) =>
                                      openTagArticles(context, tag),
                                  onTap: () => context.push(
                                    shellBranchLocation(
                                      GoRouterState.of(context).uri,
                                      RoutePaths.view(blogs[index].id),
                                    ),
                                    extra: blogs[index],
                                  ),
                                ),
                              _articlesFooter(context, success),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  final AuthorProfile profile;
  final void Function(String url) onOpenWebsite;
  final VoidCallback onOpenFollowers;
  final VoidCallback onOpenFollowing;

  /// Shared with the page, so the inert/tappable decision and the launch go
  /// through one rule rather than two copies of it.
  final ArticleResourceOpener opener;

  const _ProfileHeader({
    required this.profile,
    required this.onOpenWebsite,
    required this.onOpenFollowers,
    required this.onOpenFollowing,
    required this.opener,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final name = authorDisplayName(l10n, profile.displayName);
    final website = profile.websiteUrl.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NoWaveAvatar(name: name, imageUrl: profile.avatarUrl),
            const SizedBox(width: NoWaveSpacing.large),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      name,
                      style: NoWaveTypography.title(
                        context,
                        size: NoWaveTypeScale.pageTitle,
                      ),
                    ),
                  ),
                  const SizedBox(height: NoWaveSpacing.xs),
                  Text(
                    l10n.followerStats(
                      profile.followerCount,
                      formatNumber(
                        Localizations.localeOf(context),
                        profile.followerCount,
                      ),
                      formatNumber(
                        Localizations.localeOf(context),
                        profile.followingCount,
                      ),
                    ),
                    style: NoWaveTypography.meta(context),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: NoWaveSpacing.xs),
        // On the column edge under the name, a step apart: a text button's
        // own inset used to start the first link inside the column.
        Wrap(
          spacing: NoWaveSpacing.large,
          children: [
            NoWaveLinkButton(
              label: l10n.viewFollowers,
              onPressed: onOpenFollowers,
            ),
            NoWaveLinkButton(
              label: l10n.viewFollowing,
              onPressed: onOpenFollowing,
            ),
          ],
        ),
        if (profile.bio.trim().isNotEmpty) ...[
          const SizedBox(height: NoWaveSpacing.medium),
          Text(profile.bio, style: const TextStyle(height: 1.5)),
        ],
        if (website.isNotEmpty) ...[
          const SizedBox(height: NoWaveSpacing.small),
          NoWaveLinkButton(
            icon: Icons.link,
            label: website,
            onPressed: _websiteAction(website),
          ),
        ],
      ],
    );
  }

  /// The link's tap handler, or `null` when the address must stay inert.
  ///
  /// An author's web site arrives with the profile, so it is server-supplied
  /// text. A `javascript:` or `intent:` value used to reach the operating
  /// system as soon as the button was tapped; now the same whitelist that
  /// guards article links decides, and an unsafe address is still shown -
  /// only as text a reader can copy, never as something this app launches.
  void Function()? _websiteAction(String value) {
    if (!opener.accepts(value)) return null;
    return () => onOpenWebsite(value);
  }
}

class _FollowButton extends StatelessWidget {
  final AuthorLoaded loaded;
  final bool isSelf;
  final VoidCallback onTap;

  const _FollowButton({
    required this.loaded,
    required this.isSelf,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (isSelf) {
      // No Align: a wrapping parent lays this out by its own width, and an
      // Align would claim the whole line. A square badge, not a Material
      // chip: the rounded pill was the last one on the page.
      return NoWaveBadge(
        label: context.l10n.thisIsYou,
        tone: NoWaveBadgeTone.neutral,
      );
    }

    final following = loaded.profile.isFollowing;
    final inFlight = loaded.followInFlight;

    return Semantics(
      toggled: following,
      child: NoWaveButton(
        label: following
            ? context.l10n.followingButton
            : context.l10n.followButton,
        icon: following ? Icons.check : Icons.person_add_alt_1,
        // Following is the resting state, so unfollow reads as secondary;
        // the action the page is asking for - follow - is the primary one.
        variant: following
            ? NoWaveButtonVariant.secondary
            : NoWaveButtonVariant.primary,
        isLoading: inFlight,
        onPressed: inFlight ? null : onTap,
      ),
    );
  }
}
