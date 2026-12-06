import 'package:belog/core/design/components/no_wave_pressable.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/l10n/tag_l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:flutter/material.dart';

/// A rectangular type label.
///
/// With [onTap] it becomes a real button: focusable, keyboard-activatable and
/// carrying a 48×48 tap target, while the drawn chip stays the same size as
/// the read-only label. Without it the label is inert, which is what list rows
/// that are already one big link use it for.
class ArticleTagLabel extends StatelessWidget {
  const ArticleTagLabel({
    super.key,
    required this.tag,
    this.onTap,
    this.quiet = false,
  });

  /// Set as a word in the article's kicker instead of a boxed chip: the
  /// reading page opens on type, not on a row of outlines.
  final bool quiet;

  /// The stored tag value (what the article carries), not a localized label.
  final String tag;

  /// Opens the tag's article list when provided.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final display = localizedTag(l10n, tag);
    final foreground = Theme.of(context).colorScheme.onSurface;
    final chip = quiet
        // The word carries the space after it (see NoWaveSpacing.kickerWord),
        // so a kicker row reads evenly however long each word is.
        ? Padding(
            padding: const EdgeInsetsDirectional.only(
              end: NoWaveSpacing.kickerWord,
            ),
            child: Text(
              display,
              style: NoWaveTypography.metaLabel(
                context,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ).copyWith(fontWeight: FontWeight.w500),
            ),
          )
        : Container(
            padding: const EdgeInsets.symmetric(
              horizontal: NoWaveSpacing.small,
              vertical: 2, // design-token-ok: badge padding, optical not a step
            ),
            decoration: BoxDecoration(border: Border.all(color: foreground)),
            child: Text(
              display,
              style: NoWaveTypography.meta(
                context,
              ).copyWith(color: foreground, fontWeight: FontWeight.w500),
            ),
          );

    final handler = onTap;
    if (handler == null) return chip;

    return Semantics(
      button: true,
      label: l10n.tagBrowseSemantics(display),
      // The button's own semantics is excluded, so the action has to live on
      // this node - otherwise the screen reader would announce a button that
      // cannot be activated.
      onTap: handler,
      child: ExcludeSemantics(
        child: NoWavePressable(
          onTap: handler,
          // The chip keeps its compact look and does not sink when pressed:
          // a word in a kicker that shrinks reads as a mistake. The wash
          // still answers the touch, and the focus still answers the key.
          sink: false,
          child: ConstrainedBox(
            // The target is a full target, wide and high: the chip sits on
            // its start edge rather than in the middle of it, because a short
            // label is narrower than the target and the title under it starts
            // at the gutter. The pressable would otherwise centre the chip in
            // the padded target it draws around it.
            constraints: const BoxConstraints(
              minWidth: NoWaveSizes.tapTarget,
              minHeight: NoWaveSizes.tapTarget,
            ),
            child: Align(
              // The width factor keeps the label from filling a row it is
              // sharing: the target is as wide as it needs to be, and no
              // wider.
              widthFactor: 1,
              alignment: AlignmentDirectional.centerStart,
              child: chip,
            ),
          ),
        ),
      ),
    );
  }
}
