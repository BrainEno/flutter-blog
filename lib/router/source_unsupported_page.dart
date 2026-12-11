import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:flutter/material.dart';

/// The page a path lands on when the current source cannot serve it.
///
/// ADR 0003 asks the app to say what a source cannot do instead of offering
/// an entry point that fails. This is that sentence, on a route: a link from
/// another source, a stale bookmark, a deep link - the path is right, the
/// *source* is the one that cannot serve it, and the reader is told which.
///
/// The alternative - not registering the path at all - turns the same link
/// into a "page not found", which blames the link for being wrong. It is not:
/// the link was right for the source that made it.
class SourceUnsupportedPage extends StatelessWidget {
  const SourceUnsupportedPage({super.key, required this.feature});

  /// What the path was for, in the reader's own words: "author pages",
  /// "private messages". Named by the route, so the sentence is about the
  /// thing the reader asked for and not about the source in the abstract.
  final String feature;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.sourceUnsupportedTitle)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(NoWaveSpacing.page),
          child: NoWaveStatus(
            message: l10n.sourceUnsupportedFeature(feature),
            detail: l10n.sourceUnsupportedDetail,
          ),
        ),
      ),
    );
  }
}
