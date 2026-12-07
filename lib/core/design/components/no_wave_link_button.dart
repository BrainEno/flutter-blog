import 'package:belog/core/design/design_tokens.dart';
import 'package:flutter/material.dart';

/// A text link that starts on the column edge.
///
/// A plain `TextButton` pads its label on both sides, so a link placed
/// under a heading or a name started a step in from everything it belonged
/// to - the profile's author link, an author's follower links, the about
/// page's addresses. This one keeps only the trailing inset (the gap to
/// whatever follows) and the 48pt target height.
///
/// [icon] leads the label; [forward] adds the arrow after it for a link that
/// opens another page.
///
/// A few call sites need the link to say something a single word cannot, and
/// each gets one knob rather than a whole style:
///
/// - [padding] for a link that has to clear the word before it, or clear
///   whatever follows it further than the default gap.
/// - [labelStyle] for a link whose weight and colour are part of a sentence
///   rather than part of a button.
/// - [maxLines] and [overflow] for a link in a row that can run out of room.
/// - [minimumWidth] for a link that has to be a whole tap target wide, not
///   only as wide as its word.
/// - [alignment] for a link whose word has to sit at the start of that
///   target rather than in the middle of it.
/// - [foregroundColor] for a link that is not the page's ink; its word and
///   its glyph take it together.
/// - [iconGap] for a link whose glyph sits closer to its word than the
///   default gap.
///
/// Everything else stays the component's business.
class NoWaveLinkButton extends StatelessWidget {
  const NoWaveLinkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.forward = false,
    this.padding,
    this.labelStyle,
    this.maxLines,
    this.overflow,
    this.minimumWidth,
    this.alignment,
    this.foregroundColor,
    this.iconGap,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool forward;

  /// Replaces the component's own inset. The default keeps only the trailing
  /// gap, so the label starts on the column edge.
  final EdgeInsetsGeometry? padding;

  /// The label's own style, for a link that reads as part of a sentence.
  final TextStyle? labelStyle;

  /// How many lines the label may take before it is cut.
  final int? maxLines;

  /// How a label that does not fit is cut.
  final TextOverflow? overflow;

  /// The target's minimum width. The default lets the link be only as wide
  /// as its word; a link that has to be a whole target wide - a comment's
  /// actions, where the word changes with the interface language - says so
  /// and keeps its 48pt box.
  final double? minimumWidth;

  /// Where the label sits inside the target. The default centres it, which
  /// is right for a link that is its own box; a link that stands at the
  /// start of a row of targets aligns its word to the column edge.
  final AlignmentGeometry? alignment;

  /// The link's colour. The word and its glyph take it together, so a
  /// muted link never carries a bright mark beside its muted words.
  final Color? foregroundColor;

  /// The gap between the glyph and the label.
  final double? iconGap;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final labelStyle = this.labelStyle;
    final maxLines = this.maxLines;
    final overflow = this.overflow;
    final scheme = Theme.of(context).colorScheme;
    // The glyph belongs to the label: the caller's colour wins, then the
    // label's own, then the page's ink. Both are set from it, so a muted
    // link never carries a bright mark beside its muted words.
    final ink = foregroundColor ?? labelStyle?.color ?? scheme.onSurface;
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        iconColor: ink,
        padding:
            padding ??
            const EdgeInsetsDirectional.only(end: NoWaveSpacing.small),
        minimumSize: Size(minimumWidth ?? 0, NoWaveSizes.tapTarget),
        alignment: alignment,
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: NoWaveIconSize.inline),
            SizedBox(width: iconGap ?? NoWaveSpacing.small),
          ],
          Flexible(
            child: Text(
              label,
              style: labelStyle?.copyWith(color: ink),
              maxLines: maxLines,
              overflow: overflow,
            ),
          ),
          if (forward) ...[
            const SizedBox(width: NoWaveSpacing.xs),
            const Icon(Icons.arrow_forward, size: NoWaveIconSize.inline),
          ],
        ],
      ),
    );
  }
}
