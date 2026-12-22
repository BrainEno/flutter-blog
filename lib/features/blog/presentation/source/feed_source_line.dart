import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/design/components/no_wave_pressable.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/content_source_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import 'feed_source_sheet.dart';

/// What the feed is reading, in one line, and the way to point it elsewhere.
///
/// The question this answers is the one every other screen in the app already
/// answers for itself and the feed never did: **where are these articles
/// coming from?** A build that reads a workspace and a build that reads the
/// backend look identical, and a reader who has just switched source has no way
/// to see that the list under the line is a different pile of articles than the
/// one above it. [ContentSourceStatus] is the fact; this is the first place it
/// is rendered on the page that shows the most articles.
///
/// What it does **not** say is whether that source can be reached. That is
/// [ContentSourceStatus]'s own rule and it is kept here on purpose: a
/// reachability claim written into a page header goes stale under the reader's
/// fingers, and a stale "已连接" is worse than silence (ADR 0007, applied to the
/// second source by ADR 0013). A feed that cannot read its source says so where
/// the failure is - the retry affordance on the empty state - and this line
/// stays a statement about *where content lives*, which is the question a
/// screenshot of this app is asked to answer.
class FeedSourceLine extends StatelessWidget {
  const FeedSourceLine({
    super.key,
    required this.status,
    this.registry,
    this.switcher,
    this.onManageNotion,
  });

  /// Where this launch's content lives. Injected by the router, exactly as the
  /// Local library's own source line is, so the widget needs no container.
  final ContentSourceStatus status;

  /// Injected by tests; production reads it from the container. Null when the
  /// container holds none, and then the sheet has no sources to offer.
  final ContentSourceRegistry? registry;

  /// Injected by tests; production reads it from the container.
  final SourceSwitchService? switcher;

  /// Optional callback to open Notion workspace configuration from the sheet.
  final VoidCallback? onManageNotion;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final identity = status.activeNamespace;
    return NoWavePressable(
      key: const ValueKey('feed-source-line'),
      sink: false,
      onTap: () => showFeedSourceSheet(
        context,
        registry: registry,
        switcher: switcher,
        onManageNotion: onManageNotion,
      ),
      child: Container(
        constraints: const BoxConstraints(minHeight: NoWaveSizes.tapTarget),
        padding: const EdgeInsets.only(top: NoWaveSpacing.small),
        child: Row(
          children: [
            Flexible(
              child: Text(
                feedSourceLineSentence(l10n, status),
                style: NoWaveTypography.metaLabel(context),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (identity != null) ...[
              const SizedBox(width: NoWaveSpacing.small),
              // The namespace, not a display name: it is the value the rows on
              // screen are actually filed under, which is the only sense in
              // which "which backend" is a fact this app can state.
              Flexible(
                child: Text(
                  identity,
                  style: NoWaveTypography.meta(
                    context,
                  ).copyWith(color: scheme.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            const SizedBox(width: NoWaveSpacing.xs),
            Icon(
              Icons.swap_horiz,
              size: NoWaveIconSize.inline,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// The line's own words, as a function, so both shapes are testable without a
/// container - the same shape `localLibrarySourceLine` uses, where the sentence
/// is the whole product.
///
/// Null source means the launch has not decided what it is reading, which for
/// this app is the device-only answer rather than a third state: there is no
/// remote source to name, and the rows on screen are the reader's own.
String feedSourceLineSentence(
  AppLocalizations l10n,
  ContentSourceStatus status,
) {
  final id = status.activeSourceId;
  if (id == null) return l10n.feedSourceLineDeviceOnly;
  return l10n.feedSourceLineReading(sourceDisplayName(l10n, id));
}
