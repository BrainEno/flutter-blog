import 'package:belog/core/design/components/no_wave_badge.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:flutter/material.dart';

/// Display names and status lines for the three sources, in one place so the
/// hub, the library, the editor and the settings screen cannot disagree.
extension ArticleSourceLabels on ArticleSourceId {
  /// The name shown in a switch row or a publish button.
  String label(BuildContext context) => switch (this) {
    ArticleSourceId.local => context.l10n.sourceLocalName,
    ArticleSourceId.nowave => context.l10n.sourceNowaveName,
    ArticleSourceId.notion => context.l10n.sourceNotionName,
  };

  /// One sentence describing what the source is.
  String detail(BuildContext context) => switch (this) {
    ArticleSourceId.local => context.l10n.sourceLocalDetail,
    ArticleSourceId.nowave => context.l10n.sourceNowaveDetail,
    ArticleSourceId.notion => context.l10n.sourceNotionDetail,
  };

  /// What the source can do, in the author's words.
  String capabilitiesLabel(BuildContext context) => switch (this) {
    ArticleSourceId.local => context.l10n.sourceLocalCapabilities,
    ArticleSourceId.nowave => context.l10n.sourceNowaveCapabilities,
    ArticleSourceId.notion => context.l10n.sourceNotionCapabilities,
  };

  IconData get icon => switch (this) {
    ArticleSourceId.local => Icons.phone_android_outlined,
    ArticleSourceId.nowave => Icons.cloud_outlined,
    ArticleSourceId.notion => Icons.grid_view_outlined,
  };
}

extension ArticleSourceStatusLabels on ArticleSourceAvailability {
  String label(BuildContext context) => switch (this) {
    ArticleSourceAvailability.ready => context.l10n.sourceStatusReady,
    ArticleSourceAvailability.needsAuthorization =>
      context.l10n.sourceStatusNeedsAuthorization,
    ArticleSourceAvailability.rejected => context.l10n.sourceStatusRejected,
    ArticleSourceAvailability.unavailable =>
      context.l10n.sourceStatusUnavailable,
  };
}

extension ArticleSyncStateLabels on ArticleSyncState {
  /// The short label under a library row: what the *link* to the remote copy
  /// currently is, never a claim that a background sync happened.
  String label(BuildContext context) => switch (this) {
    ArticleSyncState.localOnly => context.l10n.syncLocalOnly,
    ArticleSyncState.pending => context.l10n.syncPending,
    ArticleSyncState.synced => context.l10n.syncSynced,
    ArticleSyncState.remoteChanged => context.l10n.syncRemoteChanged,
    ArticleSyncState.failed => context.l10n.syncFailed,
    ArticleSyncState.conflict => context.l10n.syncConflict,
  };
}

/// The small "Draft", "Not published" and "Conflict" marks on a library row.
class ArticleStateMarks extends StatelessWidget {
  const ArticleStateMarks({super.key, required this.article});

  final Article article;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final marks = <(String, NoWaveBadgeTone)>[
      if (article.isDraft)
        (l10n.localLibraryDraftBadge, NoWaveBadgeTone.neutral),
      if (article.sync == ArticleSyncState.conflict)
        (l10n.syncConflict, NoWaveBadgeTone.emphasize)
      else if (article.sync == ArticleSyncState.failed)
        (l10n.syncFailed, NoWaveBadgeTone.neutral)
      else if (article.remote == null)
        (l10n.syncLocalOnly, NoWaveBadgeTone.neutral),
    ];
    if (marks.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: NoWaveSpacing.xs,
      runSpacing: NoWaveSpacing.xs,
      children: [
        for (final (label, tone) in marks)
          NoWaveBadge(label: label, tone: tone),
      ],
    );
  }
}

/// The line that says where an article is, when it changed, and whether it is
/// saved — the "status strip" the brief asks every editing surface to show.
class ArticleStatusStrip extends StatelessWidget {
  const ArticleStatusStrip({
    super.key,
    required this.source,
    this.account,
    this.isSaved,
    this.isOnline,
    this.sync,
  });

  final ArticleSourceId source;

  /// The account or workspace the active source is using, when it has one.
  final String? account;

  /// Null when the surface has no save state to report (a read-only list).
  final bool? isSaved;
  final bool? isOnline;
  final ArticleSyncState? sync;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final parts = <String>[
      l10n.statusStripSource(source.label(context)),
      if (account != null && account!.trim().isNotEmpty)
        l10n.statusStripAccount(account!),
      if (isSaved != null)
        isSaved! ? l10n.statusStripSaved : l10n.statusStripUnsaved,
      if (isOnline != null)
        isOnline! ? l10n.statusStripOnline : l10n.statusStripOffline,
      if (sync != null) sync!.label(context),
    ];
    return Semantics(
      container: true,
      child: Text(
        parts.join(' · '),
        style: NoWaveTypography.meta(context),
      ),
    );
  }
}
