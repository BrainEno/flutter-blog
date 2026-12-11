import 'dart:async';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/common/widgets/no_wave_action_row.dart';
import 'package:belog/core/common/widgets/no_wave_avatar.dart';
import 'package:belog/core/common/widgets/no_wave_menu_group.dart';
import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/common/widgets/theme_toggle_button.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_link_button.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/display_name_l10n.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/common/widgets/language_menu_button.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/auth/domain/account_editorial_capacity.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/auth/presentation/bloc/editorial_capacity_cubit.dart';
import 'package:belog/features/messages/presentation/bloc/message_unread_badge_cubit.dart';
import 'package:belog/features/notifications/presentation/bloc/notification_badge_cubit.dart';
import 'package:belog/features/user/domain/usecases/export_user_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/route_paths.dart';

/// The signed-in account's own page: identity, the way into every account
/// screen, and badges for unread notifications and private messages.
///
/// The badges are page-scoped state: they read when the page opens, when the
/// account changes, and when their inbox is closed. The message count is
/// limited to the newest 50 conversations because the API has no global count
/// endpoint or list cursor. Neither badge polls; this client has no push
/// channel, so polling would spend requests to stay stale.
class ProfilePage extends StatelessWidget {
  const ProfilePage({
    super.key,
    this.badgeCubit,
    this.messageBadgeCubit,
    this.editorialCubit,
  });

  /// Injected by tests; production creates page-scoped instances.
  final NotificationBadgeCubit? badgeCubit;
  final MessageUnreadBadgeCubit? messageBadgeCubit;

  /// Whether to offer the editorial shelf row (#377). Read once per menu
  /// opening, like the badges, and never from a cache.
  final EditorialCapacityCubit? editorialCubit;

  @override
  Widget build(BuildContext context) {
    final messages = messageBadgeCubit;
    final Widget profileView = messages == null
        ? BlocProvider<MessageUnreadBadgeCubit>(
            create: (_) => GetIt.instance<MessageUnreadBadgeCubit>(),
            child: const _ProfileView(),
          )
        : BlocProvider<MessageUnreadBadgeCubit>.value(
            value: messages,
            child: const _ProfileView(),
          );

    final notifications = badgeCubit;
    if (notifications != null) {
      return _withEditorialProvider(
        BlocProvider<NotificationBadgeCubit>.value(
          value: notifications,
          child: profileView,
        ),
        editorialCubit,
      );
    }
    return _withEditorialProvider(
      BlocProvider<NotificationBadgeCubit>(
        create: (_) => GetIt.instance<NotificationBadgeCubit>(),
        child: profileView,
      ),
      editorialCubit,
    );
  }
}

/// The editorial row needs one read per menu opening, exactly like the two
/// badges: a provider per page rather than an app-wide cubit, because the
/// answer belongs to the session being looked at, and a kept-alive copy of it
/// is how a demoted editor keeps seeing an entry point.
Widget _withEditorialProvider(Widget child, EditorialCapacityCubit? provided) {
  if (provided != null) {
    return BlocProvider<EditorialCapacityCubit>.value(
      value: provided,
      child: child,
    );
  }
  return BlocProvider<EditorialCapacityCubit>(
    create: (_) => GetIt.instance<EditorialCapacityCubit>(),
    child: child,
  );
}

class _ProfileView extends StatelessWidget {
  const _ProfileView();

  /// Re-reads the notification badge after returning from its inbox.
  Future<void> _openInbox(BuildContext context) async {
    final badge = context.read<NotificationBadgeCubit>();
    await context.push(RoutePaths.notifications);
    if (!context.mounted) return;
    unawaited(badge.refresh());
  }

  /// Re-reads unread totals after messages were opened or marked read.
  Future<void> _openMessages(BuildContext context) async {
    final badge = context.read<MessageUnreadBadgeCubit>();
    await context.push(RoutePaths.messages);
    if (!context.mounted) return;
    unawaited(badge.refresh());
  }

  /// Opens the editor above the profile; a published article lands in
  /// "my articles", which re-reads the list whenever it opens.
  Future<void> _openEditor(BuildContext context) async {
    await context.push<bool>(RoutePaths.profileEditor);
  }

  /// Whether this build may switch backends (ADR 0012).
  ///
  /// The allowlist's own answer, read from the container: a build with one
  /// origin has nothing to choose, so the entry is not offered at all rather
  /// than offered and then refusing.
  bool get _canSwitchBackend {
    if (!GetIt.instance.isRegistered<ApiOriginAllowlist>()) return false;
    return GetIt.instance<ApiOriginAllowlist>().canSwitch;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // What the source behind this account can do. The rows below are the
    // account's own, so a source without one offers none of them (ADR 0003).
    final capabilities = context.sourceCapabilities;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.profileTitle),
        actions: const [
          ThemeToggleButton(),
          LanguageMenuButton(),
          SizedBox(width: NoWaveSpacing.medium),
        ],
      ),
      body: BlocListener<AuthBloc, AuthState>(
        listener: (context, state) {
          if (state is AuthLogoutFailure) {
            showSnackBar(context, localizedFailure(l10n, state.failure));
          }
        },
        child: BlocBuilder<AppUserCubit, AppUserState>(
          builder: (context, state) {
            if (state is! AppUserLoggedIn) {
              // A source with no account has nothing to sign in to, so the
              // page says what the source is instead of offering a sign-in
              // that cannot succeed (ADR 0003).
              if (!capabilities.profile) {
                return _accountless(context, l10n);
              }
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.notSignedIn),
                    const SizedBox(height: NoWaveSpacing.medium),
                    NoWaveButton(
                      label: l10n.signIn,
                      onPressed: () => context.push(RoutePaths.login),
                    ),
                  ],
                ),
              );
            }
            final user = state.user;
            final name = authorDisplayName(l10n, user.name);
            final scheme = Theme.of(context).colorScheme;
            // A single scrollable keeps the header and every action available
            // at large system text sizes.
            return ListView(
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
                        Row(
                          children: [
                            NoWaveAvatar(name: name, imageUrl: user.avatarUrl),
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
                                  if (user.website.trim().isNotEmpty) ...[
                                    const SizedBox(height: NoWaveSpacing.xs),
                                    Text(
                                      user.website.trim(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: NoWaveSpacing.small),
                        // On the column edge, like the name: a text button's
                        // own inset would set the link a step in from
                        // everything it belongs to.
                        NoWaveLinkButton(
                          label: l10n.viewMyAuthorProfile,
                          forward: true,
                          onPressed: () =>
                              context.push(RoutePaths.profileAuthor(user.id)),
                        ),
                        const SizedBox(height: NoWaveSpacing.medium),
                        // Writing is what an account is for here, so it is
                        // the page's one primary action rather than a row
                        // buried among the settings.
                        if (capabilities.publish)
                          NoWaveButton(
                            key: const Key('profile-write-article'),
                            label: l10n.editorNewTitle,
                            icon: Icons.edit_outlined,
                            expand: true,
                            onPressed: () => _openEditor(context),
                          ),
                        // Fourteen destinations in four groups, the ones
                        // with news first: a flat list made the reader scan
                        // every row to find the inbox.
                        // The inbox group exists only for a source that has
                        // an inbox. A group with a title and nothing under
                        // it is worse than no group: it says the reader has
                        // an inbox and has nothing in it.
                        if (capabilities.notifications || capabilities.messages)
                          NoWaveMenuGroup(
                            title: l10n.profileGroupInbox,
                            children: [
                              if (capabilities.notifications)
                                BlocBuilder<NotificationBadgeCubit, int>(
                                  builder: (context, unread) => NoWaveActionRow(
                                    icon: Icons.notifications_none,
                                    label: l10n.notificationsTitle,
                                    description: l10n.notificationsMenuHint,
                                    onTap: () => _openInbox(context),
                                    trailing: unread > 0
                                        ? _UnreadBadge(
                                            count: unread,
                                            semanticLabel: l10n
                                                .notificationsUnreadCount(
                                                  unread,
                                                ),
                                          )
                                        : null,
                                  ),
                                ),
                              if (capabilities.messages)
                                BlocBuilder<MessageUnreadBadgeCubit, int>(
                                  builder: (context, unread) => NoWaveActionRow(
                                    icon: Icons.mail_outline,
                                    label: l10n.messagesTitle,
                                    description: l10n.messagesMenuHint,
                                    onTap: () => _openMessages(context),
                                    trailing: unread > 0
                                        ? _UnreadBadge(
                                            count: unread,
                                            semanticLabel: l10n
                                                .messagesUnreadRecentCount(
                                                  unread,
                                                ),
                                            // The message count sums only the
                                            // newest conversations, so it is a
                                            // lower bound and says so (#429).
                                            isLowerBound: true,
                                          )
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        NoWaveMenuGroup(
                          title: l10n.profileGroupLibrary,
                          children: [
                            if (capabilities.publish) ...[
                              NoWaveActionRow(
                                icon: Icons.article_outlined,
                                label: l10n.menuMyArticles,
                                onTap: () =>
                                    context.push(RoutePaths.myArticles),
                              ),
                              NoWaveActionRow(
                                icon: Icons.cloud_upload_outlined,
                                label: l10n.publishQueueTitle,
                                description: l10n.publishQueueMenuHint,
                                onTap: () =>
                                    context.push(RoutePaths.publishQueue),
                              ),
                            ],
                            if (capabilities.readingHistory)
                              NoWaveActionRow(
                                icon: Icons.history,
                                label: l10n.menuReadingHistory,
                                onTap: () => context.push(RoutePaths.history),
                              ),
                            _EditorialShelfRow(l10n: l10n),
                            _EditorialCatalogueRow(l10n: l10n),
                          ],
                        ),
                        if (capabilities.profile)
                          NoWaveMenuGroup(
                            title: l10n.profileGroupAccount,
                            children: [
                              NoWaveActionRow(
                                icon: Icons.edit_outlined,
                                label: l10n.menuEditProfile,
                                onTap: () =>
                                    context.push(RoutePaths.editProfile),
                              ),
                              NoWaveActionRow(
                                icon: Icons.alternate_email,
                                label: l10n.accountEmailTitle,
                                description: user.email.isEmpty
                                    ? null
                                    : user.email,
                                onTap: () =>
                                    context.push(RoutePaths.changeEmail),
                              ),
                              NoWaveActionRow(
                                icon: Icons.mark_email_unread_outlined,
                                label: l10n.emailVerifyTitle,
                                onTap: () =>
                                    context.push(RoutePaths.emailVerification),
                              ),
                              NoWaveActionRow(
                                icon: Icons.lock_outline,
                                label: l10n.menuChangePassword,
                                onTap: () =>
                                    context.push(RoutePaths.changePassword),
                              ),
                              NoWaveActionRow(
                                icon: Icons.devices_outlined,
                                label: l10n.accountSessionsTitle,
                                onTap: () => context.push(RoutePaths.sessions),
                              ),
                              NoWaveActionRow(
                                icon: Icons.file_download_outlined,
                                label: l10n.exportMyData,
                                description: l10n.exportMyDataHint,
                                onTap: () => _exportData(context, user),
                              ),
                            ],
                          ),
                        // The last group has no title: the app itself, and
                        // the way out of it.
                        NoWaveMenuGroup(
                          children: _appRows(context, l10n, signedIn: true),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The app's own rows: the source settings, the switch, the About page and
  /// the way out.
  ///
  /// Shared by the signed-in view and the account-less one, so a source
  /// without an account still has the same way back to the app's own pages -
  /// only the sign-out row belongs to an account and is left out there.
  List<Widget> _appRows(
    BuildContext context,
    AppLocalizations l10n, {
    required bool signedIn,
  }) => [
    // The Notion source: the workspace the app reads instead of the
    // backend, with the token and the data source that make it possible.
    NoWaveActionRow(
      icon: Icons.description_outlined,
      label: l10n.notionSourceMenuLabel,
      description: l10n.notionSourceMenuHint,
      onTap: () => context.push(RoutePaths.notionSource),
    ),
    // The backend switch (ADR 0012), offered only by a build that has more
    // than one origin to choose from: one origin is not a choice.
    if (_canSwitchBackend)
      NoWaveActionRow(
        icon: Icons.dns_outlined,
        label: l10n.backendSwitchMenuLabel,
        description: l10n.backendSwitchMenuHint,
        onTap: () => context.push(RoutePaths.backendSwitch),
      ),
    NoWaveActionRow(
      icon: Icons.info_outline,
      label: l10n.menuAbout,
      onTap: () => context.push(RoutePaths.profileAbout),
    ),
    if (signedIn)
      NoWaveActionRow(
        icon: Icons.logout,
        label: l10n.logout,
        showArrow: false,
        onTap: () => context.read<AuthBloc>().add(AuthLogout()),
      ),
  ];

  /// The page of a source that has no account of its own.
  ///
  /// A workspace is read with the credentials it was given, so there is
  /// nothing to sign in to - and a sign-in button that cannot succeed is
  /// worse than an explanation (ADR 0003). What the page offers instead is
  /// the source's own settings and the app's own pages.
  Widget _accountless(BuildContext context, AppLocalizations l10n) {
    return ListView(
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
                NoWaveStatus(
                  message: l10n.profileNoAccountTitle,
                  detail: l10n.profileNoAccountHint,
                ),
                const SizedBox(height: NoWaveSpacing.section),
                NoWaveMenuGroup(
                  children: _appRows(context, l10n, signedIn: false),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Runs the export behind a non-dismissible progress dialog so a second
  /// tap cannot queue another network request or system share sheet.
  Future<void> _exportData(BuildContext context, User user) async {
    final exporter = GetIt.instance<ExportUserData>();
    final l10n = context.l10n;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => PopScope(
          canPop: false,
          child: Center(
            child: ColoredBox(
              color: Theme.of(dialogContext).colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.all(NoWaveSpacing.large),
                child: NoWaveLoadingLabel(semanticLabel: l10n.loading),
              ),
            ),
          ),
        ),
      ),
    );
    Either<Failure, void> result;
    try {
      result = await exporter.exportAndShare(
        user: user,
        shareTitle: l10n.exportShareTitle,
      );
    } catch (e, stackTrace) {
      AppLogger.error(
        'exporting user data failed',
        error: e,
        stackTrace: stackTrace,
      );
      result = left(Failure('导出失败，请重试', code: 'export.failed'));
    }
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    result.fold(
      (failure) => showSnackBar(context, localizedFailure(l10n, failure)),
      (_) => showSnackBar(context, l10n.exportDone),
    );
  }
}

/// The unread count as a pill. [semanticLabel] gives screen readers its
/// meaning; the visible number is capped so a long count cannot stretch the
/// row at large text sizes.
///
/// [isLowerBound] marks the count as a lower bound rather than a total. The
/// notification badge is exact - the server counts - while the message badge
/// sums only the newest conversations, because the API has no global count and
/// no cursor on the conversation list. Showing the two the same way would let
/// a reader take "3" for the whole mailbox when it is only the newest fifty
/// conversations, and then find more unread messages than the badge said
/// (#429). A "≥" in front of the number says what the number is: at least
/// this many.
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({
    required this.count,
    required this.semanticLabel,
    this.isLowerBound = false,
  });

  final int count;
  final String semanticLabel;

  /// Whether the count is a lower bound rather than an exact total.
  final bool isLowerBound;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final digits = count > 99 ? '99+' : '$count';
    final label = isLowerBound ? '≥$digits' : digits;
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 26),
        padding: const EdgeInsets.symmetric(
          horizontal: NoWaveSpacing.small,
          vertical: 3, // design-token-ok: optical centring of the badge digit
        ),
        decoration: BoxDecoration(
          color: scheme.primary,
          borderRadius: BorderRadius.circular(NoWaveRadius.pill),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: scheme.onPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// The featured-shelf row, offered only when the server has not said "no"
/// (#377). Kept as its own widget so the menu group below stays a list of rows
/// rather than a wall of conditional generics.
class _EditorialShelfRow extends StatelessWidget {
  const _EditorialShelfRow({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<EditorialCapacityCubit, AccountEditorialCapacity>(
      builder: (context, capacity) {
        if (!offersEditorialEntry(capacity)) return const SizedBox.shrink();
        return NoWaveActionRow(
          icon: Icons.star_outline,
          label: l10n.featuredShelfTitle,
          description: l10n.featuredShelfMenuHint,
          onTap: () => context.push(RoutePaths.featuredShelf),
        );
      },
    );
  }
}

/// The category-catalogue row (#381), offered by the same rule as the shelf's:
/// only a `denied` answer hides it. An account this deployment never answered
/// for may still be an editor, and hiding the entry would lock that editor out
/// of a server that would accept the write.
class _EditorialCatalogueRow extends StatelessWidget {
  const _EditorialCatalogueRow({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<EditorialCapacityCubit, AccountEditorialCapacity>(
      builder: (context, capacity) {
        if (!offersEditorialEntry(capacity)) return const SizedBox.shrink();
        return NoWaveActionRow(
          icon: Icons.category_outlined,
          label: l10n.taxonomyAdminTitle,
          description: l10n.taxonomyAdminMenuHint,
          onTap: () => context.push(RoutePaths.taxonomyAdmin),
        );
      },
    );
  }
}
