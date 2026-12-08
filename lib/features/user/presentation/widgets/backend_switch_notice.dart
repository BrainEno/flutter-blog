import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/l10n/backend_switch_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:flutter/material.dart';

/// Says what a backend switch did (ADR 0012).
///
/// A switch replaces the whole app tree: every singleton in it belongs to the
/// origin the app was talking to, so the screen that asked for the switch does
/// not survive to report what happened. This widget sits in the tree that
/// comes after and says it instead - "the switch did not happen and you have
/// been signed out of the backend you were using" is the answer the reader
/// most needs, and a screen that is gone cannot say it.
///
/// It reads the outcome when it mounts as well as when it changes: the
/// outcome usually arrives while the tree is being replaced, which is exactly
/// when there is no listener yet.
class BackendSwitchNotice extends StatefulWidget {
  const BackendSwitchNotice({super.key, required this.child});

  /// The tree this widget reports into.
  final Widget child;

  @override
  State<BackendSwitchNotice> createState() => _BackendSwitchNoticeState();
}

class _BackendSwitchNoticeState extends State<BackendSwitchNotice> {
  @override
  void initState() {
    super.initState();
    lastBackendSwitchOutcome.addListener(_report);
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
    lastBackendSwitchOutcome.removeListener(_report);
    super.dispose();
  }

  /// Says the outcome once, in the tree that is up now.
  void _report() {
    final outcome = lastBackendSwitchOutcome.value;
    if (outcome == null) return;
    // Consumed here: the outcome is reported once, not by every tree that
    // happens to be listening.
    lastBackendSwitchOutcome.value = null;
    final message = localizedBackendSwitchOutcome(context.l10n, outcome);
    // The snackbar belongs to the frame that is about to be drawn: the tree
    // that replaced the old one may still be on its way up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSnackBar(context, message);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
