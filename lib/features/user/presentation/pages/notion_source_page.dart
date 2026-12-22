import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_menu_group.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/content_source_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_data_source_id_parser.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/features/blog/domain/notion/notion_property_mapping.dart';
import 'package:belog/features/blog/presentation/notion/mapping_words.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

/// Checks a candidate token against Notion, and answers what it found.
///
/// A function rather than a client, because the client that checks a token
/// is not the client the app reads with: the checked token is typed into a
/// field and has not been saved anywhere yet, and the app's own client reads
/// the token from the platform's secure storage.
typedef NotionTokenCheck = Future<Map<String, dynamic>> Function(String token);

/// Reads the columns a data source declares, as name to type.
///
/// A separate typedef from [NotionTokenCheck] because it answers a different
/// question - what does this table look like, not who is this token - and a
/// test that fakes one should not have to fake the other.
typedef NotionSchemaCheck =
    Future<Map<String, String>> Function(String dataSourceId);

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
    this.checkColumns,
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

  /// Injected by tests; production asks Notion for the data source's schema.
  final NotionSchemaCheck? checkColumns;

  @override
  State<NotionSourcePage> createState() => _NotionSourcePageState();
}

class _NotionSourcePageState extends State<NotionSourcePage> {
  final TextEditingController _token = TextEditingController();
  final TextEditingController _dataSource = TextEditingController();

  /// The configured column names, one field per line of the mapping group.
  ///
  /// Five fields, and not seven: the title is found by Notion's own mark (a
  /// real workspace whose title column is called something else proved that
  /// reading needs no name), and the author has no default to override - so a
  /// field for either would be a box that asks the reader to guess what the app
  /// already knows.
  final TextEditingController _columnDate = TextEditingController();
  final TextEditingController _columnTags = TextEditingController();
  final TextEditingController _columnStatus = TextEditingController();
  final TextEditingController _columnSummary = TextEditingController();
  final TextEditingController _columnSlug = TextEditingController();

  /// The column names that do not fit the table, one sentence per problem.
  ///
  /// A list rather than one joined string: these are read as a checklist while
  /// the reader is typing in the boxes above them, and a single paragraph of
  /// three sentences is a thing you have to re-read in order to act on.
  List<String> _mappingIssues = const <String>[];

  /// The column names as this device stored them when the screen loaded.
  ///
  /// The blank boxes are compared against this: it is the difference between "the
  /// reader cleared this" and "nobody ever typed here".
  Map<String, String> _savedColumns = const <String, String>{};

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
    _columnDate.dispose();
    _columnTags.dispose();
    _columnStatus.dispose();
    _columnSummary.dispose();
    _columnSlug.dispose();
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
    Map<String, String>? columns;
    final settings = _settings;
    if (settings != null) {
      try {
        dataSource = await settings.readDataSourceId();
        columns = await settings.readPropertyMap();
      } on Object catch (error) {
        AppLogger.debug('reading the Notion data source failed: $error');
      }
    }
    final active = _registry?.activeSource;
    if (!mounted) return;
    setState(() {
      _hasToken = hasToken;
      if (dataSource != null) _dataSource.text = dataSource;
      // Fields the device never configured stay empty rather than showing the
      // default: an empty box means "the app is using the name Notion's own
      // template uses", and a box prefilled with a name the reader never chose
      // reads as something they decided.
      if (columns != null) {
        _savedColumns = columns;
        _columnDate.text = columns['date'] ?? '';
        _columnTags.text = columns['tags'] ?? '';
        _columnStatus.text = columns['status'] ?? '';
        _columnSummary.text = columns['summary'] ?? '';
        _columnSlug.text = columns['slug'] ?? '';
      }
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

  /// Resolves the typed data source field, extracting and normalizing a Notion
  /// database URL into its canonical UUID when pasted.
  ///
  /// Returns `null` when the field is blank or contains a URL that does not
  /// carry a valid 32-hex Notion ID (already surfaced via [_say]). Short
  /// non-URL identifiers are returned trimmed so existing custom/test IDs keep
  /// working without friction.
  String? _resolveTypedDataSourceId() {
    final raw = _dataSource.text.trim();
    if (raw.isEmpty) {
      _say(context.l10n.notionSourceDataSourceMissing, isError: true);
      return null;
    }
    final parsed = parseNotionDataSourceId(raw);
    if (parsed.isValid) {
      final normalized = parsed.normalizedId!;
      if (normalized != raw) {
        _dataSource.value = TextEditingValue(
          text: normalized,
          selection: TextSelection.collapsed(offset: normalized.length),
        );
      }
      return normalized;
    }
    final lower = raw.toLowerCase();
    final looksLikeUrl =
        lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.contains('notion.so') ||
        lower.contains('notion.site');
    if (looksLikeUrl) {
      _say(context.l10n.notionSourceDataSourceInvalid, isError: true);
      return null;
    }
    return raw;
  }

  /// Auto-extracts a canonical Notion UUID the moment a user pastes a full
  /// Notion database link into the data source field.
  void _onDataSourceChanged(String value) {
    final trimmed = value.trim();
    final lower = trimmed.toLowerCase();
    if (!lower.contains('notion.so') && !lower.contains('notion.site')) {
      return;
    }
    final parsed = parseNotionDataSourceId(trimmed);
    if (!parsed.isValid || !parsed.extractedFromUrl) return;
    final normalized = parsed.normalizedId!;
    if (normalized == trimmed) return;
    _dataSource.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
    _say(context.l10n.notionSourceDataSourceExtracted, isError: false);
  }

  /// Files the typed data source id in the app's own metadata.
  Future<void> _saveDataSource() async {
    final settings = _settings;
    final id = _resolveTypedDataSourceId();
    if (settings == null || id == null) {
      if (settings == null && id != null) {
        _say(context.l10n.notionSourceDataSourceMissing, isError: true);
      }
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

  /// The typed column names, with blanks kept.
  ///
  /// A blank is a decision here, not an absence: it turns that field off. A key
  /// that is not in the map at all would instead fall back to the default name,
  /// which is the difference [NotionSourceSettings] keeps apart on purpose.
  Map<String, String> get _mappingFields {
    final boxes = <String, TextEditingController>{
      'date': _columnDate,
      'tags': _columnTags,
      'status': _columnStatus,
      'summary': _columnSummary,
      'slug': _columnSlug,
    };
    final fields = <String, String>{};
    for (final box in boxes.entries) {
      final text = box.value.text.trim();
      if (text.isNotEmpty) {
        fields[box.key] = text;
        continue;
      }
      // A blank box keeps whatever this device already decided. A name that was
      // there and is now blank was cleared on purpose, and that is the field being
      // turned off; a box that was already blank was never configured, and writing
      // it would silently turn the field off just because the reader saved the
      // date. That is the same trap the store's absent-vs-empty split exists to
      // avoid, arriving from the form instead of the schema.
      if (_savedColumns.containsKey(box.key)) fields[box.key] = '';
    }
    return fields;
  }

  /// Saves the column names.
  Future<void> _saveMapping() async {
    final settings = _settings;
    if (settings == null) {
      _say(context.l10n.notionSourceNotConfigured, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final fields = _mappingFields;
      await settings.writePropertyMap(fields);
      if (!mounted) return;
      setState(() {
        _savedColumns = fields;
        _busy = false;
        _status = context.l10n.notionSourceMappingSaved;
        _statusIsError = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      AppLogger.error('saving the Notion column map failed', error: error);
      setState(() {
        _busy = false;
        _status = context.l10n.notionSourceDataSourceSaveFailed;
        _statusIsError = true;
      });
    }
  }

  /// Asks Notion what this table's columns are, and says where the names do not
  /// match.
  ///
  /// The check reads the names **as typed**, not as saved: the point of asking
  /// is to find out before committing to a configuration, and a screen that
  /// saved what it was about to validate would turn a question into a write.
  /// Nothing is invented when the schema cannot be read. The failure line says
  /// so, because "I could not check" and "everything is fine" look identical
  /// from an empty list of problems, and only one of them is true.
  Future<void> _checkMapping() async {
    final l10n = context.l10n;
    final id = _dataSource.text.trim();
    if (id.isEmpty) {
      _say(l10n.notionSourceMappingNoDataSource, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final columns = await _fetchColumns(id);
      final issues = checkNotionPropertyMap(
        columnTypes: columns,
        map: notionPropertyMapFromFields(_mappingFields),
      );
      if (!mounted) return;
      // The wording lives in one file, because the list page reports the same
      // problems with the same sentence and a reader has to be able to tell the
      // two reports are the one fact (ADR 0016).
      final lines = [
        for (final issue in issues) notionIssueSentence(l10n, issue),
      ];
      setState(() {
        _busy = false;
        _statusIsError = lines.isNotEmpty;
        _status = lines.isEmpty
            ? l10n.notionSourceMappingOk(columns.length)
            : l10n.notionSourceMappingIssues(lines.length);
        _mappingIssues = lines;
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
      AppLogger.error('reading the Notion columns failed', error: error);
      setState(() {
        _busy = false;
        _status = l10n.notionSourceMappingFailed;
        _statusIsError = true;
      });
    }
  }

  /// The table's columns, from Notion or from a test.
  Future<Map<String, String>> _fetchColumns(String dataSourceId) async {
    final provided = widget.checkColumns;
    if (provided != null) return provided(dataSourceId);
    final credentials = _credentials;
    final client = NotionClient(
      baseUrl: Uri.parse(kNotionApiOrigin),
      readToken: () async => credentials?.readToken(),
    );
    try {
      // One request describes the table, and this check only asks which kind
      // each column is. The words a selecting column offers ride along in the
      // same answer (`NotionPropertySchema.optionWords`): asking for them
      // separately would be a second moment at which the table could change.
      final schema = await client.readPropertyColumns(
        dataSourceId: dataSourceId,
      );
      return schema.types;
    } finally {
      // A check runs on its own transport: it must not hold the workspace's
      // shared quota after the answer is on the screen.
      client.close();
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
      _status = localizedSourceSwitchOutcome(context.l10n, outcome);
      _statusIsError = outcome != SourceSwitchOutcome.switched;
    });
  }

  /// Points the app back at the backend (or the Local library when this build
  /// has no no-wave backend).
  ///
  /// The no-wave session is still there: the reader was never signed out of
  /// it, and going back is a source switch rather than a sign-in.
  Future<void> _useBackend() async {
    final switcher = _switcher;
    if (switcher == null) {
      _say(context.l10n.notionSourceBackendUnavailable, isError: true);
      return;
    }
    final fallbackTarget =
        _registry?.source(ContentSourceId.nowave)?.target ??
        ContentSourceTarget.local;
    // What the screen said before the switch. A switch that did not happen
    // leaves the app exactly where it was, and the screen has to say so too:
    // a screen that claimed the backend was in use while the workspace still
    // was would offer the wrong button.
    final wasActive = _workspaceIsActive;
    setState(() => _busy = true);
    final outcome = await switcher.switchTo(fallbackTarget);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _workspaceIsActive = outcome == SourceSwitchOutcome.switched
          ? false
          : wasActive;
      _status = localizedSourceSwitchOutcome(context.l10n, outcome);
      _statusIsError = outcome != SourceSwitchOutcome.switched;
    });
  }

  /// The outcome sentences now come from `localizedSourceSwitchOutcome`.
  ///
  /// The four answers a switch can give have to read the same on the settings
  /// page and on the sheet the feed offers - two copies of one mapping is where
  /// "nothing changed" and "that source is not set up" start to disagree.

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
      // Any new message supersedes the last diagnosis: a stale list of column
      // problems under a fresh "saved" line would read as "saved, and it is
      // wrong".
      _mappingIssues = const <String>[];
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
                        onChanged: _onDataSourceChanged,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceDataSourceLabel,
                          hintText: l10n.notionSourceDataSourceInputHint,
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
                    title: l10n.notionSourceMappingHeading,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: NoWaveSpacing.small,
                          bottom: NoWaveSpacing.medium,
                        ),
                        child: Text(
                          l10n.notionSourceMappingIntro,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      TextField(
                        key: const Key('notion-source-column-date'),
                        controller: _columnDate,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceFieldDate,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      TextField(
                        key: const Key('notion-source-column-tags'),
                        controller: _columnTags,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceFieldTags,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      TextField(
                        key: const Key('notion-source-column-status'),
                        controller: _columnStatus,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceFieldStatus,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      TextField(
                        key: const Key('notion-source-column-summary'),
                        controller: _columnSummary,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceFieldSummary,
                        ),
                      ),
                      const SizedBox(height: NoWaveSpacing.medium),
                      TextField(
                        key: const Key('notion-source-column-slug'),
                        controller: _columnSlug,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.notionSourceFieldSlug,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(
                          top: NoWaveSpacing.small,
                          bottom: NoWaveSpacing.medium,
                        ),
                        child: Text(
                          l10n.notionSourceMappingHint,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: NoWaveButton(
                              key: const Key('notion-source-check-mapping'),
                              label: _busy
                                  ? l10n.notionSourceCheckingMapping
                                  : l10n.notionSourceCheckMapping,
                              isLoading: _busy,
                              onPressed: _busy ? null : _checkMapping,
                            ),
                          ),
                          const SizedBox(width: NoWaveSpacing.small),
                          Expanded(
                            child: NoWaveButton(
                              key: const Key('notion-source-save-mapping'),
                              label: l10n.notionSourceSaveMapping,
                              variant: NoWaveButtonVariant.secondary,
                              onPressed: _busy ? null : _saveMapping,
                            ),
                          ),
                        ],
                      ),
                      for (final issue in _mappingIssues)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: NoWaveSpacing.small,
                          ),
                          child: Text(
                            issue,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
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
                        label: _registry?.source(ContentSourceId.nowave) != null
                            ? l10n.notionSourceUseBackend
                            : l10n.feedSourceSheetOpenLocal,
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
