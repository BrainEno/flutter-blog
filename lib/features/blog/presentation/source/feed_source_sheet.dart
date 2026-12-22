import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_action_row.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/content_source_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

/// Which icon stands for which source, on the rows that offer it.
///
/// This is a picture of a *kind*, next to its name, and it lives here rather
/// than on `ContentSource` for the reason `sourceDisplayName` gives: the source
/// record is core data and carries no presentation. Exhaustive for the same
/// reason - a fourth source has to be given a picture before this compiles, so
/// the sheet cannot quietly grow a row with nothing at its left edge.
IconData sourceDisplayIcon(ContentSourceId id) => switch (id) {
  ContentSourceId.nowave => Icons.dns_outlined,
  ContentSourceId.notion => Icons.description_outlined,
  ContentSourceId.local => Icons.folder_outlined,
};

/// Asks which source the app should read from.
///
/// A sheet rather than a page: this is the same shape as every other
/// "pick one thing" surface in the app (export, import, write-back, copy), and a
/// route would have to be registered in two routers, guarded, and goldened for a
/// decision that takes one tap to make and one to undo.
///
/// The rows are `registry.sources` filtered by [ContentSource.isRemote] - a
/// source with an origin is one the app can be pointed at - plus one row for the
/// device library. That second row is **not** a switch: the device library is not
/// an activatable reading source (its capabilities are `none`), it is the
/// articles this device holds, so its row navigates. A sheet that called
/// `switchTo(local)` would answer a tap with "nothing changed".
Future<void> showFeedSourceSheet(
  BuildContext context, {
  ContentSourceRegistry? registry,
  SourceSwitchService? switcher,
  VoidCallback? onManageNotion,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (sheetContext) => _FeedSourceSheet(
    sheetContext: sheetContext,
    hostContext: context,
    registry: registry ?? _registryOrNull(),
    switcher: switcher ?? _switcherOrNull(),
    onManageNotion: onManageNotion,
  ),
);

/// The registry, when this container has one.
///
/// A container that has not wired a registry has not decided anything, and an
/// empty sheet is the honest answer; throwing would be a red screen over a
/// question about where articles come from.
ContentSourceRegistry? _registryOrNull() {
  final locator = GetIt.instance;
  if (!locator.isRegistered<ContentSourceRegistry>()) return null;
  return locator<ContentSourceRegistry>();
}

SourceSwitchService? _switcherOrNull() {
  final locator = GetIt.instance;
  if (!locator.isRegistered<SourceSwitchService>()) return null;
  return locator<SourceSwitchService>();
}

class _FeedSourceSheet extends StatelessWidget {
  const _FeedSourceSheet({
    required this.sheetContext,
    required this.hostContext,
    required this.registry,
    required this.switcher,
    this.onManageNotion,
  });

  /// The sheet's own element: the only one that can pop the sheet.
  final BuildContext sheetContext;

  /// The element the sheet was opened from, and the one navigation must use.
  ///
  /// A route that has been popped must not be used to ask for another one - the
  /// router lives above it and is reached through an element that is on its way
  /// out. `notionWriteBackFlow` keeps the page's context for the same reason.
  final BuildContext hostContext;

  final ContentSourceRegistry? registry;
  final SourceSwitchService? switcher;
  final VoidCallback? onManageNotion;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = registry?.activeTarget;
    final switcher = this.switcher;
    final hasNowave = registry?.source(ContentSourceId.nowave) != null;
    final canSwitchBackToLocal =
        !hasNowave &&
        active?.sourceId == ContentSourceId.notion &&
        switcher != null;
    final targets = [
      // `isRemote` is the whole test for "can be pointed at": a source with an
      // origin has somewhere its requests go, and the device library has none.
      for (final source in registry?.sources ?? const <ContentSource>[])
        if (source.isRemote) (source, source.target == active),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          NoWaveSpacing.page,
          NoWaveSpacing.large,
          NoWaveSpacing.page,
          NoWaveSpacing.section,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.feedSourceSheetTitle,
                style: NoWaveTypography.title(context),
              ),
            ),
            const SizedBox(height: NoWaveSpacing.xs),
            Text(
              l10n.feedSourceSheetHint,
              style: NoWaveTypography.meta(
                context,
              ).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: NoWaveSpacing.medium),
            if (targets.isEmpty && switcher == null)
              // Nothing to point the app at and nothing that could do the
              // pointing: said plainly rather than shown as a list of one row
              // that goes nowhere.
              Text(
                l10n.feedSourceSheetUnavailable,
                style: NoWaveTypography.meta(context),
              ),
            for (final (source, isCurrent) in targets)
              _SourceRow(
                source: source,
                isCurrent: isCurrent,
                // Without a switcher the rows cannot do anything, so they are
                // drawn as what the app is reading rather than as choices.
                onSelect: switcher == null
                    ? null
                    : () => unawaited(_switch(switcher, source.target)),
              ),
            if (canSwitchBackToLocal)
              NoWaveActionRow(
                key: const ValueKey('feed-source-switch-local'),
                icon: sourceDisplayIcon(ContentSourceId.local),
                label: l10n.feedSourceSheetSwitchToLocal,
                description: l10n.feedSourceSheetSwitchToLocalNote,
                onTap: () =>
                    unawaited(_switch(switcher, ContentSourceTarget.local)),
              ),
            if (onManageNotion != null)
              NoWaveActionRow(
                key: const ValueKey('feed-source-manage-notion'),
                icon: Icons.tune_outlined,
                label: l10n.feedSourceSheetManageNotion,
                description: l10n.feedSourceSheetManageNotionNote,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  onManageNotion!.call();
                },
              ),
            // Not a switch: the device library is not an activatable reading
            // source, so this row navigates instead of calling the service.
            NoWaveActionRow(
              key: const ValueKey('feed-source-local-library'),
              icon: sourceDisplayIcon(ContentSourceId.local),
              label: l10n.feedSourceSheetOpenLocal,
              description: l10n.feedSourceSheetLocalNote,
              onTap: () {
                Navigator.of(sheetContext).pop();
                hostContext.push(RoutePaths.localLibrary);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Points the app at [target] and files the answer for the tree that follows.
  ///
  /// The sheet closes **first**. A switch that works drops the scope this route
  /// sits in and rebuilds the tree, so a sheet still on screen is one the
  /// framework is on its way to removing - and the outcome it would have shown
  /// cannot be said by a widget that is gone. `lastSourceSwitchOutcome` is where
  /// the answer waits, and `SourceSwitchNotice` says it in the new tree (the same
  /// arrangement ADR 0012 uses for a backend switch).
  Future<void> _switch(
    SourceSwitchService switcher,
    ContentSourceTarget target,
  ) async {
    Navigator.of(sheetContext).pop();
    final outcome = await switcher.switchTo(target);
    lastSourceSwitchOutcome.value = outcome;
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.isCurrent,
    required this.onSelect,
  });

  final ContentSource source;
  final bool isCurrent;

  /// Null when this launch has no way to switch: the row then says what the app
  /// reads without pretending a tap would change it.
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final name = sourceDisplayName(l10n, source.id);
    final select = onSelect;
    return NoWaveActionRow(
      key: ValueKey('feed-source-target-${source.id.wireName}'),
      icon: sourceDisplayIcon(source.id),
      label: isCurrent ? name : l10n.feedSourceSheetSwitchTo(name),
      description: source.namespace,
      // The row the app is already reading goes nowhere, so it carries no
      // arrow; the marker beside it is the answer, not a destination.
      showArrow: !isCurrent && select != null,
      trailing: isCurrent
          ? Text(
              l10n.feedSourceSheetCurrent,
              style: NoWaveTypography.metaLabel(context),
            )
          : null,
      onTap: select ?? () => Navigator.of(context).pop(),
    );
  }
}
