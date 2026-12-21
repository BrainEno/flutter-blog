import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/l10n/content_source_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:flutter/material.dart';

/// Says what a content-source switch did (ADR 0013).
///
/// The sibling of [BackendSwitchNotice], and for the same reason but a sharper
/// one: a source switch drops the scope that holds the screen which asked for
/// it, because that screen's own client, stores and token are what is being
/// replaced. So the sheet that offered the choice cannot report the answer, and
/// an answer it cannot give is the one the reader needs most - "nothing
/// changed, and this is what the target was missing" is not something a screen
/// that is gone can say.
///
/// It reads the outcome on mount as well as on change, because the outcome
/// arrives while the tree is being replaced, which is exactly when nothing is
/// listening yet.
class SourceSwitchNotice extends StatefulWidget {
  const SourceSwitchNotice({super.key, required this.child});

  /// The tree this widget reports into.
  final Widget child;

  @override
  State<SourceSwitchNotice> createState() => _SourceSwitchNoticeState();
}

class _SourceSwitchNoticeState extends State<SourceSwitchNotice> {
  @override
  void initState() {
    super.initState();
    lastSourceSwitchOutcome.addListener(_report);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The outcome may have arrived while this tree was not up: the switch
    // replaces the tree it would have been reported from.
    _report();
  }

  @override
  void dispose() {
    lastSourceSwitchOutcome.removeListener(_report);
    super.dispose();
  }

  /// Says the outcome once, in the tree that is up now.
  void _report() {
    final outcome = lastSourceSwitchOutcome.value;
    if (outcome == null) return;
    // Consumed here, so the sentence is heard once rather than by every tree
    // that happens to be listening.
    lastSourceSwitchOutcome.value = null;
    final message = localizedSourceSwitchOutcome(context.l10n, outcome);
    // The bar belongs to the frame that is about to be drawn: the tree that
    // replaced the old one may still be on its way up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSnackBar(context, message);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
