import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_section_heading.dart';
import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:belog/features/blog/presentation/blocs/source_hub/source_hub_cubit.dart';
import 'package:belog/features/blog/presentation/sources/article_source_labels.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// Where the author chooses which store they are working in.
///
/// The page needs no session, no server and no network: it reads three status
/// snapshots, and an unreachable or unconfigured source is a *line* here, not a
/// failure of the page. Each row states what the source is, whether it is
/// ready, and what it can do, so "why can't I publish from here" is answered
/// before the author taps anything.
class ContentSourcesPage extends StatefulWidget {
  const ContentSourcesPage({super.key});

  @override
  State<ContentSourcesPage> createState() => _ContentSourcesPageState();
}

class _ContentSourcesPageState extends State<ContentSourcesPage> {
  late final SourceHubCubit _cubit = context.read<SourceHubCubit>();

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load(keepArticles: true));
  }

  Future<void> _select(ArticleSourceId id) async {
    await _cubit.select(id);
    if (!mounted) return;
    final state = _cubit.state;
    if (state.failure != null) return;
    showSnackBar(context, context.l10n.sourceSwitched(id.label(context)));
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<SourceHubCubit, SourceHubState>(
      listenWhen: (previous, current) => previous.failure != current.failure,
      listener: (context, state) {
        final failure = state.failure;
        if (failure == null) return;
        showSnackBar(context, failure.message);
        _cubit.clearFailure();
      },
      builder: (context, state) => Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.sourceHubTitle),
          actions: [
            IconButton(
              tooltip: context.l10n.actionRefresh,
              onPressed: state.isBusy
                  ? null
                  : () => unawaited(_cubit.load(keepArticles: true)),
              icon: const Icon(Icons.refresh),
            ),
            const SizedBox(width: NoWaveSpacing.small),
          ],
        ),
        body: NoWaveRefresh(
          onRefresh: () => _cubit.load(keepArticles: true),
          child: _body(context, state),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, SourceHubState state) {
    final l10n = context.l10n;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: NoWaveColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                NoWaveSpacing.page,
                NoWaveSpacing.large,
                NoWaveSpacing.page,
                NoWaveSpacing.medium,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NoWaveSectionHeading(title: l10n.sourceHubTitle),
                  const SizedBox(height: NoWaveSpacing.small),
                  Text(
                    l10n.sourceHubIntro,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: NoWaveSpacing.large),
                  if (state.isBusy && state.statuses.isEmpty)
                    NoWaveLoadingLabel(
                      semanticLabel: l10n.localLibraryLoadFailed,
                    ),
                  for (final id in const [
                    ArticleSourceId.local,
                    ArticleSourceId.nowave,
                    ArticleSourceId.notion,
                  ]) ...[
                    _sourceRow(context, state, id),
                    const SizedBox(height: NoWaveSpacing.medium),
                  ],
                  if (state.statuses.isEmpty && !state.isBusy)
                    NoWaveStatus(
                      message: l10n.localLibraryLoadFailed,
                      actionLabel: l10n.actionRetry,
                      onAction: () =>
                          unawaited(_cubit.load(keepArticles: true)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sourceRow(
    BuildContext context,
    SourceHubState state,
    ArticleSourceId id,
  ) {
    final l10n = context.l10n;
    final status = state.statusOf(id);
    final isActive = state.activeSourceId == id;
    final availability =
        status?.availability ?? ArticleSourceAvailability.unavailable;
    final ready = availability == ArticleSourceAvailability.ready;
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withAlpha(NoWaveOpacity.dividerAlpha),
              width: NoWaveStroke.hairline,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: NoWaveSpacing.medium),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(id.icon, size: NoWaveIconSize.action),
                  const SizedBox(width: NoWaveSpacing.small),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          id.label(context),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: NoWaveSpacing.xs),
                        Text(
                          availability.label(context),
                          style: NoWaveTypography.metaLabel(
                            context,
                            color: isActive
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isActive)
                    Padding(
                      padding: const EdgeInsets.only(left: NoWaveSpacing.small),
                      child: Text(
                        l10n.sourceInUse,
                        style: NoWaveTypography.metaLabel(
                          context,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: NoWaveSpacing.small),
              Text(
                id.detail(context),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: NoWaveSpacing.xs),
              Text(
                id.capabilitiesLabel(context),
                style: NoWaveTypography.meta(context),
              ),
              if (status?.accountLabel != null) ...[
                const SizedBox(height: NoWaveSpacing.xs),
                Text(
                  l10n.sourceStatusAccount(status!.accountLabel!),
                  style: NoWaveTypography.meta(context),
                ),
              ],
              if (!ready) ...[
                const SizedBox(height: NoWaveSpacing.small),
                NoWaveNotice(
                  message: id == ArticleSourceId.local
                      ? l10n.sourceLocalOnlyHint
                      : l10n.sourceNotConnectedNotice,
                  tone: NoWaveNoticeTone.info,
                ),
              ],
              const SizedBox(height: NoWaveSpacing.small),
              Wrap(
                spacing: NoWaveSpacing.small,
                runSpacing: NoWaveSpacing.small,
                children: [
                  NoWaveButton(
                    label: isActive ? l10n.actionOpen : l10n.sourceSwitch,
                    variant: isActive
                        ? NoWaveButtonVariant.primary
                        : NoWaveButtonVariant.secondary,
                    onPressed: state.isBusy
                        ? null
                        : () => isActive ? _open(id) : _select(id),
                  ),
                  if (id != ArticleSourceId.local)
                    NoWaveButton(
                      label: l10n.sourceSettings,
                      variant: NoWaveButtonVariant.quiet,
                      onPressed: () => _openSettings(id),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _open(ArticleSourceId id) {
    switch (id) {
      case ArticleSourceId.local:
        context.push(RoutePaths.localLibrary);
      case ArticleSourceId.nowave:
        context.push(RoutePaths.search);
      case ArticleSourceId.notion:
        context.push(RoutePaths.notionSettingsPage);
    }
  }

  void _openSettings(ArticleSourceId id) {
    if (id == ArticleSourceId.notion) {
      context.push(RoutePaths.notionSettingsPage);
      return;
    }
    // no-wave's settings are the existing account screen, which already owns
    // sign-in, sign-out and the session list. This page does not duplicate it.
    showSnackBar(context, context.l10n.sourceRequiresAccount);
  }
}
