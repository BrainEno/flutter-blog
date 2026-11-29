import 'dart:async';

import 'package:belog/core/common/widgets/no_wave_section_heading.dart';
import 'package:belog/core/common/widgets/no_wave_status.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_column.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_notice.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:belog/features/blog/presentation/blocs/notion_settings/notion_settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Notion's own settings: the integration token, which database to write into,
/// and which property holds which article field.
///
/// The token is typed by the author. There is no OAuth button, because a
/// public OAuth integration needs a client secret and a redirect endpoint this
/// app does not have - shipping a secret inside the bundle would hand it to
/// everybody who installs the app. An internal integration token keeps the
/// secret on Notion's side and lets the author decide which databases are
/// shared with it. See docs/unified-content-sources.md.
class NotionSettingsPage extends StatefulWidget {
  const NotionSettingsPage({super.key});

  @override
  State<NotionSettingsPage> createState() => _NotionSettingsPageState();
}

class _NotionSettingsPageState extends State<NotionSettingsPage> {
  late final NotionSettingsCubit _cubit = context.read<NotionSettingsCubit>();
  final TextEditingController _token = TextEditingController();
  bool _tokenVisible = false;

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<NotionSettingsCubit, NotionSettingsState>(
      listenWhen: (previous, current) => previous.failure != current.failure,
      listener: (context, state) {
        final failure = state.failure;
        if (failure == null) return;
        showSnackBar(context, failure.message);
        _cubit.clearFailure();
      },
      builder: (context, state) => Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.notionSettingsTitle),
          actions: [
            if (state.isConnected || state.isRejected)
              IconButton(
                tooltip: context.l10n.actionDisconnect,
                onPressed: state.isBusy
                    ? null
                    : () => unawaited(_cubit.disconnect()),
                icon: const Icon(Icons.link_off),
              ),
            const SizedBox(width: NoWaveSpacing.small),
          ],
        ),
        body: SingleChildScrollView(
          child: NoWaveColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                NoWaveSpacing.page,
                NoWaveSpacing.large,
                NoWaveSpacing.page,
                NoWaveSpacing.section,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NoWaveSectionHeading(title: context.l10n.notionSettingsTitle),
                  const SizedBox(height: NoWaveSpacing.medium),
                  if (state.isRejected)
                    NoWaveNotice(
                      message: context.l10n.notionTokenRejected,
                      tone: NoWaveNoticeTone.error,
                      isLive: true,
                      actionLabel: context.l10n.actionRetry,
                      onAction: () => unawaited(_cubit.verify()),
                    ),
                  _tokenSection(context, state),
                  if (state.isConnected) ...[
                    const SizedBox(height: NoWaveSpacing.section),
                    _databaseSection(context, state),
                    const SizedBox(height: NoWaveSpacing.section),
                    _mappingSection(context, state),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tokenSection(BuildContext context, NotionSettingsState state) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.notionTokenLabel, style: NoWaveTypography.metaLabel(context)),
        const SizedBox(height: NoWaveSpacing.xs),
        TextField(
          controller: _token,
          obscureText: !_tokenVisible,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: l10n.notionTokenHint,
            suffixIcon: IconButton(
              tooltip: _tokenVisible
                  ? l10n.passwordHideField(l10n.notionTokenLabel)
                  : l10n.passwordShowField(l10n.notionTokenLabel),
              onPressed: () => setState(() => _tokenVisible = !_tokenVisible),
              icon: Icon(
                _tokenVisible ? Icons.visibility_off : Icons.visibility,
              ),
            ),
          ),
        ),
        const SizedBox(height: NoWaveSpacing.small),
        Text(l10n.notionTokenHelp, style: NoWaveTypography.meta(context)),
        const SizedBox(height: NoWaveSpacing.small),
        if (state.workspaceName != null && state.isConnected)
          Text(
            l10n.notionConnectedAs(state.workspaceName!),
            style: NoWaveTypography.meta(context),
          ),
        const SizedBox(height: NoWaveSpacing.small),
        NoWaveButton(
          label: l10n.actionConnect,
          isLoading: state.isBusy,
          onPressed: state.isBusy
              ? null
              : () => unawaited(_connect(context)),
        ),
      ],
    );
  }

  Widget _databaseSection(BuildContext context, NotionSettingsState state) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NoWaveSectionHeading(title: l10n.notionDatabasesTitle),
        const SizedBox(height: NoWaveSpacing.small),
        if (state.dataSourceName != null)
          Text(
            l10n.notionDatabaseSelected(state.dataSourceName!),
            style: NoWaveTypography.meta(context),
          ),
        const SizedBox(height: NoWaveSpacing.small),
        if (state.isLoadingDatabases)
          NoWaveLoadingLabel(semanticLabel: l10n.notionDatabasesTitle)
        else if (state.databases.isEmpty)
          NoWaveStatus(
            message: l10n.notionDatabasesEmpty,
            actionLabel: l10n.actionRefresh,
            onAction: () => unawaited(_cubit.loadDatabases()),
          )
        else
          for (final database in state.databases)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(database.title),
              trailing: Icon(
                state.dataSourceId == database.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              selected: state.dataSourceId == database.id,
              onTap: () => unawaited(_cubit.selectDatabase(database)),
            ),
        const SizedBox(height: NoWaveSpacing.small),
        NoWaveButton(
          label: l10n.notionSchemaRefresh,
          variant: NoWaveButtonVariant.quiet,
          onPressed: state.isLoadingDatabases
              ? null
              : () => unawaited(_cubit.loadDatabases()),
        ),
      ],
    );
  }

  Widget _mappingSection(BuildContext context, NotionSettingsState state) {
    final l10n = context.l10n;
    final schema = state.schema;
    if (schema == null) {
      return state.isLoadingSchema
          ? NoWaveLoadingLabel(semanticLabel: l10n.notionMappingTitle)
          : NoWaveStatus(message: l10n.notionSchemaEmpty);
    }
    final mapping = state.mapping ?? NotionFieldMapping.suggest(schema);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NoWaveSectionHeading(title: l10n.notionMappingTitle),
        const SizedBox(height: NoWaveSpacing.small),
        Text(l10n.notionMappingIntro, style: NoWaveTypography.meta(context)),
        if (state.schemaChanged) ...[
          const SizedBox(height: NoWaveSpacing.small),
          NoWaveNotice(
            message: l10n.notionSchemaChanged,
            tone: NoWaveNoticeTone.warning,
          ),
        ],
        const SizedBox(height: NoWaveSpacing.medium),
        _fieldRow(
          context,
          state,
          schema,
          NotionFieldRole.title,
          l10n.notionMappingTitleRole,
          mapping.titleProperty,
          required: true,
        ),
        _fieldRow(
          context,
          state,
          schema,
          NotionFieldRole.summary,
          l10n.notionMappingSummaryRole,
          mapping.summaryProperty,
        ),
        _fieldRow(
          context,
          state,
          schema,
          NotionFieldRole.tags,
          l10n.notionMappingTagsRole,
          mapping.tagsProperty,
        ),
        _fieldRow(
          context,
          state,
          schema,
          NotionFieldRole.draft,
          l10n.notionMappingDraftRole,
          mapping.draftProperty,
        ),
        const SizedBox(height: NoWaveSpacing.medium),
        NoWaveButton(
          label: l10n.actionSave,
          onPressed: state.isBusy ? null : () => unawaited(_save(context)),
        ),
      ],
    );
  }

  Widget _fieldRow(
    BuildContext context,
    NotionSettingsState state,
    NotionDatabaseSchema schema,
    NotionFieldRole role,
    String label,
    String? selected, {
    bool required = false,
  }) {
    final l10n = context.l10n;
    // Only properties this field can actually hold are offered: a summary in a
    // `number` property, or a title in a `relation`, would be a mapping that
    // fails the first time it is written.
    final candidates = [
      for (final property in schema.properties)
        if (property.isWritable && property.type.holdsText) property,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: NoWaveSpacing.medium),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: NoWaveTypography.metaLabel(context),
            ),
          ),
          const SizedBox(width: NoWaveSpacing.small),
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              initialValue: selected,
              isExpanded: true,
              decoration: InputDecoration(
                errorText: required && (selected ?? '').isEmpty
                    ? l10n.notionMappingRequired
                    : null,
              ),
              hint: Text(l10n.notionMappingNone),
              items: [
                if (!required)
                  DropdownMenuItem(
                    value: null,
                    child: Text(l10n.notionMappingNone),
                  ),
                for (final property in candidates)
                  DropdownMenuItem(
                    value: property.name,
                    child: Text(
                      '${property.name} · ${property.type.wireName}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => _cubit.mapField(role, value),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _connect(BuildContext context) async {
    final ok = await _cubit.connect(_token.text);
    if (!mounted) return;
    if (ok) {
      _token.clear();
      showSnackBar(
        context,
        context.l10n.notionConnectedAs(_cubit.state.workspaceName ?? ''),
      );
    } else {
      showSnackBar(context, context.l10n.notionTokenRejected);
    }
  }

  Future<void> _save(BuildContext context) async {
    final ok = await _cubit.saveSelection();
    if (!mounted) return;
    if (ok) {
      showSnackBar(
        context,
        context.l10n.notionDatabaseSelected(
          _cubit.state.dataSourceName ?? '',
        ),
      );
    }
  }
}
