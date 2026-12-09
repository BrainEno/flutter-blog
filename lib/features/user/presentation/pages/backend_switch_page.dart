import 'package:belog/core/common/widgets/no_wave_action_row.dart';
import 'package:belog/core/common/widgets/no_wave_menu_group.dart';
import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/design/components/no_wave_confirm_dialog.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

/// The runtime backend switch (ADR 0012).
///
/// One row per origin the build's compiled-in allowlist names, and the one
/// the app is talking to marked as the one in use. Nothing is typed: the list
/// *is* the allowlist, so a released build can never be pointed at an address
/// its publisher did not name, and a build with one origin has no list to
/// offer at all.
///
/// The state comes from the container and from nowhere else. The allowlist
/// says what this build may talk to, the registry says what it does talk to,
/// and the switch service does the work in the order the ADR fixes. A screen
/// that compared `StartupMode`, or compared origins of its own, would be able
/// to disagree with all three.
///
/// Switching replaces the app tree, so this page does not survive to report
/// what happened: the outcome goes to [lastBackendSwitchOutcome], and the tree
/// that comes after says it.
class BackendSwitchPage extends StatefulWidget {
  const BackendSwitchPage({
    super.key,
    this.allowlist,
    this.registry,
    this.switcher,
  });

  /// Injected by tests; production reads them from the container.
  final ApiOriginAllowlist? allowlist;

  /// Injected by tests; production reads them from the container.
  final ContentSourceRegistry? registry;

  /// Injected by tests; production reads them from the container.
  final BackendSwitchService? switcher;

  @override
  State<BackendSwitchPage> createState() => _BackendSwitchPageState();
}

class _BackendSwitchPageState extends State<BackendSwitchPage> {
  /// Whether a switch is already running.
  ///
  /// The confirm dialog is modal, so a second tap cannot happen while it is
  /// open - but it can happen after it closes and before the switch is done.
  ///
  /// This flag is the screen's own politeness: it saves the reader a second
  /// confirmation that would be refused. The rule is the coordinator's - one
  /// switch at a time - and the coordinator is shared by every screen and
  /// outlives the tree this one lives in, so a switch started somewhere else
  /// is refused too.
  bool _switching = false;

  ApiOriginAllowlist? get _allowlist =>
      widget.allowlist ??
      (GetIt.instance.isRegistered<ApiOriginAllowlist>()
          ? GetIt.instance<ApiOriginAllowlist>()
          : null);

  ContentSourceRegistry? get _registry =>
      widget.registry ??
      (GetIt.instance.isRegistered<ContentSourceRegistry>()
          ? GetIt.instance<ContentSourceRegistry>()
          : null);

  BackendSwitchService? get _switcher =>
      widget.switcher ??
      (GetIt.instance.isRegistered<BackendSwitchService>()
          ? GetIt.instance<BackendSwitchService>()
          : null);

  /// The origin the app is talking to right now.
  ///
  /// The registry's, not the allowlist's: the allowlist's first entry is the
  /// origin the *build* starts with, which is not the origin the app is on
  /// after a switch.
  Uri? get _currentOrigin => _registry?.activeSource.origin;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final allowlist = _allowlist;
    final origins = allowlist?.origins ?? const <Uri>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.backendSwitchTitle)),
      body: ListView(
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
                  Text(l10n.backendSwitchHint),
                  NoWaveMenuGroup(
                    title: l10n.backendSwitchOriginsLabel,
                    children: [
                      for (final origin in origins) _originRow(context, origin),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One origin, with the one in use marked.
  Widget _originRow(BuildContext context, Uri origin) {
    final l10n = context.l10n;
    final current = _sameTarget(origin, _currentOrigin);
    return NoWaveActionRow(
      icon: current ? Icons.check_circle_outline : Icons.language,
      label: origin.toString(),
      description: current ? l10n.backendSwitchCurrentBadge : null,
      // The origin in use is not a destination: there is nothing to go to.
      showArrow: !current,
      onTap: current
          ? () => showSnackBar(context, l10n.backendSwitchAlreadyInUse)
          : () => _switchTo(context, origin),
    );
  }

  /// Asks, then switches.
  ///
  /// The confirmation is not politeness: the switch signs the reader out of
  /// the origin they are on, and there is no way back to that session.
  Future<void> _switchTo(BuildContext context, Uri origin) async {
    if (_switching) return;
    final l10n = context.l10n;
    final switcher = _switcher;
    if (switcher == null) return;
    final confirmed = await showNoWaveConfirmDialog(
      context,
      title: l10n.backendSwitchConfirmTitle,
      message: l10n.backendSwitchConfirmMessage(
        _currentOrigin?.toString() ?? '',
        origin.toString(),
      ),
      cancelLabel: l10n.actionCancel,
      confirmLabel: l10n.backendSwitchConfirmAction,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _switching = true);
    final outcome = await switcher.switchTo(origin);
    if (mounted) setState(() => _switching = false);
    // The tree that replaces this one says the outcome: a switch replaces
    // every singleton, so this page does not survive to report it.
    lastBackendSwitchOutcome.value = outcome;
  }

  /// Whether two origins name the same backend.
  ///
  /// The allowlist compares origins the way the storage layer does - by the
  /// namespace they produce - so a trailing slash is not a second backend.
  bool _sameTarget(Uri a, Uri? b) {
    if (b == null) return false;
    return contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: a) ==
        contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: b);
  }
}
