import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_menu_group.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

/// Checks a candidate token against Notion, and answers what it found.
///
/// A function rather than a client, because the client that checks a token
/// is not the client the app reads with: the checked token is typed into a
/// field and has not been saved anywhere yet, and the app's own client reads
/// the token from the platform's secure storage.
typedef NotionTokenCheck = Future<Map<String, dynamic>> Function(
  String token,
);

/// The Notion source's settings: the credential, the data source, and the
/// switch between this workspace and the backend.
///
/// Three things live here, and they are kept apart because they are not the
/// same kind of thing:
///
/// * the **integration token** is a credential. It is typed into a field,
///   checked against Notion's `users/me`, and then filed in the platform's
///   secure storage - never in the app's database, never in a log, never in
///   a bundle.
/// * the **data source id** is not a credential. It names a table in a
///   workspace and appears in that workspace's own URLs, so it is filed in
///   the app's metadata table and survives a restart.
/// * the **switch** is what points the app at one of the two. Switching to a
///   workspace does not sign the reader out of the backend: the two are
///   separate servers with separate credentials, and the no-wave session is
///   still there when the reader goes back to it.
///
/// The screen is reachable without an account - the app's own shell is the
/// backend's shell, and a workspace has no account of its own.
class NotionSourcePage extends StatefulWidget {
  const NotionSourcePage({
    super.key,
    this.credentialStore,
    this.settings,
    this.switcher,
    this.registry,
    this.checkToken,
  });

  /// Injected by tests; production reads it from the container.
  final NotionCredentialStore? credentialStore;

  /// Injected by tests; production reads it from the container.
  final NotionSourceSettings? settings;

  /// Injected by tests; production reads it from the container.
  final SourceSwitchService? switcher;

  /// Injected by tests; production reads it from the container.
  final ContentSourceRegistry? registry;

  /// Injected by tests; production asks Notion's `users/me`.
  final NotionTokenCheck? checkToken;

  @override
  State<NotionSourcePage> createState() => _NotionSourcePageState();
}

class _NotionSourcePageState extends State<NotionSourcePage> {
  final TextEditingController _token = TextEditingController();
  final TextEditingController _dataSource = TextEditingController();

  /// Whether a token is filed in the secure storage.
  ///
  /// The token itself is never read into the field: the field is for typing
  /// a *new* token, and a field that opens with the saved token in it is a
  /// field that shows a credential on a screen somebody may screenshot.
  bool _hasToken = false;

  /// Whether the workspace is the source the app reads from now.
  bool _workspaceIsActive = false;

  /// Whether the screen is doing something right now.
  ///
  /// One flag for all the actions, because they all end in the same place -
  /// the screen says what happened - and two of them running at once would
  /// let a save land after a switch that already happened.
  bool _busy = false;

  /// The line under the heading: what the last action did.
  String? _status;

  /// Whether the line under the heading is a failure.
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _token.dispose();
    _dataSource.dispose();
    super.dispose();
  }

  /// The collaborators, from the container unless a test handed them in.
  NotionCredentialStore? get _credentials {
    final provided = widget.credentialStore;
    if (provided != null) return provided;
    final locator = GetIt.instance;
    if (!locator.isRegistered<NotionCredentialStore>()) return null;
    return locator<NotionCredentialStore>();
  }

  NotionSourceSettings? get _settings {
    final provided = widget.settings;
    if (provided != null) return provided;
    final locator = GetIt.instance;
    if (!locator.isRegistered<NotionSourceSettings>()) return null;
    return locator<NotionSourceSettings>();
  }

  SourceSwitchService? get _switcher {
    final provided = widget.switcher;
    if (provided != null) return provided;
    final locator = GetIt.instance;
    if (!locator.isRegistered<SourceSwitchService>()) return null;
    return locator<SourceSwitchService>();
  }

  ContentSourceRegistry? get _registry {
    final provided = widget.registry;
    if (provided != null) return provided;
    final locator = GetIt.instance;
    if (!locator.isRegistered<ContentSourceRegistry>()) return null;
    return locator<ContentSourceRegistry>();
  }

  /// Reads what this device already has.
  Future<void> _load() async {
    final credentials = _credentials;
    var hasToken = false;
    if (credentials != null) {
      try {
        hasToken = (await credentials.readToken())?.isNotEmpty ?? false;
      } on Object catch (error) {
        // A device whose secure storage cannot be reached has no token as
        // far as this screen is concerned - and saying so is better than
        // failing to open the screen at all.
        AppLogger.debug('reading the Notion token failed: $error');
      }
    }
    String? dataSource;
    final settings = _settings;
    if (settings != null) {
      try {
        dataSource = await settings.readDataSourceId();
      } on Object catch (error) {
        AppLogger.debug('reading the Notion data source failed: $error');
      }
    }
    final active = _registry?.activeSource;
    if (!mounted) return;
    setState(() {
      _hasToken = hasToken;
      if (dataSource != null) _dataSource.text = dataSource;
      _workspaceIsActive = active?.id == ContentSourceId.notion;
    });
  }

  /// Checks the typed token against Notion and says what it found.
  Future<void> _validateToken() async {
    final token = _token.text.trim();
    if (token.isEmpty) {
      _say(context.l10n.notionSourceTokenMissing, isError: true);
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final workspace = await _check(token);
      if (!mounted) return;
      final name = _workspaceName(workspace);
      setState(() {
        _busy = false;
        _status = name == null
            ? context.l10n.notionSourceTokenValid
            : context.l10n.notionSourceTokenValidNamed(name);
        _statusIsError = false;
      });
    } on NotionApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _reasonFor(error);
        _statusIsError = true;
      });
    } on Object catch (error) {
      if (!mounted) return;
      AppLogger.error('checking the Notion token failed', error: error);
      setState(() {
        _busy = false;
        _status = context.l10n.notionSourceTokenInvalid;
        _statusIsError = true;
      });
    }
  }

  /// Asks Notion who the token belongs to.
  Future<Map<String, dynamic>> _check(String token) async {
    final provided = widget.checkToken;
    if (provided != null) return provided(token);
    final client = NotionClient(
      baseUrl: Uri.parse(kNotionApiOrigin),
      readToken: () async => token,
    );
    try {
      return await client.readWorkspace();
    } finally {
      // The client made its own HTTP client, and this one is not the app's
      // reading client - it has to let go of it.
      client.close();
    }
  }

  /// The workspace's own name, when Notion gave one.
  String? _workspaceName(Map<String, dynamic> workspace) {
    final name = workspace['name'];
    if (name is String && name.trim().isNotEmpty) return name.trim();
    final bot = workspace['bot'];
    if (bot is Map<String, dynamic>) {
      final botName = bot['name'];
      if (botName is String && botName.trim().isNotEmpty) {
        return botName.trim();
      }
    }
    return null;
  }

  /// What Notion's own answer means, in the app's words.
  String _reasonFor(NotionApiException error) {
    final l10n = context.l10n;
    switch (error.code) {
      case NotionApiException.codeUnauthorized:
        return l10n.notionSourceTokenInvalid;
      case NotionApiException.codeForbidden:
        return l10n.notionSourceTokenForbidden;
      case NotionApiException.codeNetwork:
      case NotionApiException.codeTimeout:
        return l10n.notionSourceNetworkFailed;
      default:
        return l10n.notionSourceTokenInvalid;
    }
  }

  /// Files the typed token in the platform's secure storage.
  Future<void> _saveToken() async {
    final credentials = _credentials;
    final token = _token.text.trim();
    if (credentials == null || token.isEmpty) {
      _say(context.l10n.notionSourceTokenMissing, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await credentials.writeToken(token);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _hasToken = true;
        _status = context.l10n.notionSourceTokenSaved;
        _statusIsError = false;
      });
      // The field is emptied: a credential that stays on the screen after it
      // has been filed is a credential that can end up in a screenshot.
      _token.clear();
    } on Object catch (error) {
      if (!mounted) return;
      AppLogger.error('saving the Notion token failed', error: error);
      setState(() {
        _busy = false;
        _status = context.l10n.notionSourceTokenSaveFailed;
        _statusIsError = true;
      });
    }
  }

  /// Files the typed data source id in the app's own metadata.
  Future<void> _saveDataSource() async {
    final settings = _settings;
    final id = _dataSource.text.trim();
    if (settings == null || id.isEmpty) {
      _say(context.l10n.notionSourceDataSourceMissing, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await settings.writeDataSourceId(id);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = context.l10n.notionSourceDataSourceSaved;
        _statusIsError = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      AppLogger.error('saving the Notion data source failed', error: error);
      setState(() {
        _busy = false;
        _status = context.l10n.notionSourceDataSourceSaveFailed;
        _statusIsError = true;
      });
    }
  }

  /// Points the app at this workspace.
  Future<void> _useWorkspace() async {
    final switcher = _switcher;
    final id = _dataSource.text.trim();
    if (switcher == null) return;
    if (id.isEmpty) {
      _say(context.l10n.notionSourceDataSourceMissing, isError: true);
      return;
    }
    final ContentSourceTarget target;
    try {
      target = ContentSourceTarget.notion(id);
    } on ArgumentError {
      _say(context.l10n.notionSourceDataSourceMissing, isError: true);
      return;
    }
    setState(() => _busy = true);
    final outcome = await switcher.switchTo(target);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _workspaceIsActive = outcome == SourceSwitchOutcome.switched;
      _status = _switchOutcomeText(outcome);
      _statusIsError = outcome != SourceSwitchOutcome.switched;
    });
  }

  /// Points the app back at the backend.
  ///
  /// The no-wave session is still there: the reader was never signed out of
  /// it, and going back is a source switch rather than a sign-in.
  Future<void> _useBackend() async {
    final switcher = _switcher;
    final backend = _registry?.source(ContentSourceId.nowave);
    if (switcher == null || backend == null) {
      _say(context.l10n.notionSourceBackendUnavailable, isError: true);
      return;
    }
    // What the screen said before the switch. A switch that did not happen
    // leaves the app exactly where it was, and the screen has to say so too:
    // a screen that claimed the backend was in use while the workspace still
    // was would offer the wrong button.
    final wasActive = _workspaceIsActive;
    setState(() => _busy = true);
    final outcome = await switcher.switchTo(backend.target);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _workspaceIsActive = outcome == SourceSwitchOutcome.switched
          ? false
          : wasActive;
      _status = _switchOutcomeText(outcome);
      _statusIsError = outcome != SourceSwitchOutcome.switched;
    });
  }

  /// What the switch ended as, in the app's words.
  String _switchOutcomeText(SourceSwitchOutcome outcome) {
    final l10n = context.l10n;
    switch (outcome) {
      case SourceSwitchOutcome.switched:
        return l10n.notionSourceSwitched;
      case SourceSwitchOutcome.notConfigured:
        return l10n.notionSourceNotConfigured;
      case SourceSwitchOutcome.switchInProgress:
        return l10n.notionSourceSwitchInProgress;
      case SourceSwitchOutcome.failed:
        return l10n.notionSourceSwitchFailed;
    }
  }

  /// Forgets the token on this device.
  ///
  /// This is the app's half of a revocation. The workspace owner still has
  /// to revoke the integration on Notion's side, and the screen says so:
  /// clearing the token here stops this device from reading the workspace,
  /// and only the owner can stop the token itself from working.
  Future<void> _revokeToken() async {
    final credentials = _credentials;
    if (credentials == null) return;
    setState(() => _busy = true);
    try {
      await credentials.clear();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _hasToken = false;
        _status = context.l10n.notionSourceTokenRevoked;
        _statusIsError = false;
      });
      _token.clear();
    } on Object catch (error) {
      if (!mounted) return;
      AppLogger.error('clearing the Notion token failed', error: error);
      setState(() {
        _busy = false;
        _status = context.l10n.notionSourceTokenRevokeFailed;
        _statusIsError = true;
      });
    }
  }

  /// Puts a line under the heading.
  void _say(String message, {required bool isError}) {
    if (!mounted) return;
    setState(() {
      _status = message;
      _statusIsError = isError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = _status;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.notionSourceTitle)),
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
                  Text(
                    l10n.notionSourceIntro,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  if (status != null) ...[
                    const SizedBox(height: NoWaveSpacing.medium),
                    NoWaveNotice(
                      message: status,
                      tone: _statusIsError
                          ? NoWaveNoticeTone.error
                          : NoWaveNoticeTone.info,
                      isLive: true,
                    ),
                  ],
                  NoWaveMenuGroup(
                    title: l10n.notionSourceCredentialHeading,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: NoWaveSpacing.small,
                          bottom: NoWaveSpacing.medium,
                        ),
                        child: Text(
                          _hasToken
                              ? l10n.notionSourceTokenConfigured
                              : l10n.notionSourceTokenMissing,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      TextField(
                        key: const Key('notion-source-token'),
                        controller: _token,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceTokenLabel,
                          helperText: l10n.notionSourceTokenHint,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      Row(
                        children: [
                          Expanded(
                            child: NoWaveButton(
                              key: const Key('notion-source-validate'),
                              label: _busy
                                  ? l10n.notionSourceValidating
                                  : l10n.notionSourceValidate,
                              isLoading: _busy,
                              onPressed: _busy ? null : _validateToken,
                            ),
                          ),
                          const SizedBox(width: NoWaveSpacing.small),
                          Expanded(
                            child: NoWaveButton(
                              key: const Key('notion-source-save-token'),
                              label: l10n.notionSourceSaveToken,
                              variant: NoWaveButtonVariant.secondary,
                              onPressed: _busy ? null : _saveToken,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  NoWaveMenuGroup(
                    title: l10n.notionSourceDataSourceHeading,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: NoWaveSpacing.small,
                          bottom: NoWaveSpacing.medium,
                        ),
                        child: Text(
                          l10n.notionSourceDataSourceHint,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      TextField(
                        key: const Key('notion-source-data-source'),
                        controller: _dataSource,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceDataSourceLabel,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      NoWaveButton(
                        key: const Key('notion-source-save-data-source'),
                        label: l10n.notionSourceSaveDataSource,
                        variant: NoWaveButtonVariant.secondary,
                        onPressed: _busy ? null : _saveDataSource,
                      ),
                    ],
                  ),
                  NoWaveMenuGroup(
                    title: l10n.notionSourceUseHeading,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: NoWaveSpacing.small,
                          bottom: NoWaveSpacing.medium,
                        ),
                        child: Text(
                          _workspaceIsActive
                              ? l10n.notionSourceWorkspaceInUse
                              : l10n.notionSourceUseHint,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      NoWaveButton(
                        key: const Key('notion-source-use-workspace'),
                        label: l10n.notionSourceUseWorkspace,
                        onPressed: _busy || _workspaceIsActive
                            ? null
                            : _useWorkspace,
                      ),
                      const SizedBox(height: NoWaveSpacing.small),
                      NoWaveButton(
                        key: const Key('notion-source-use-backend'),
                        label: l10n.notionSourceUseBackend,
                        variant: NoWaveButtonVariant.secondary,
                        onPressed: _busy || !_workspaceIsActive
                            ? null
                            : _useBackend,
                      ),
                    ],
                  ),
                  NoWaveMenuGroup(
                    title: l10n.notionSourceRevokeHeading,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: NoWaveSpacing.small,
                          bottom: NoWaveSpacing.medium,
                        ),
                        child: Text(
                          l10n.notionSourceRevokeHint,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      NoWaveButton(
                        key: const Key('notion-source-revoke'),
                        label: l10n.notionSourceRevoke,
                        variant: NoWaveButtonVariant.destructive,
                        onPressed: _busy || !_hasToken ? null : _revokeToken,
                      ),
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
}
