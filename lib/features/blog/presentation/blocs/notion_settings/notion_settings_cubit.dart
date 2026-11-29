import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_connection_port.dart';
import 'package:belog/features/blog/domain/notion/notion_error.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:belog/features/blog/domain/notion/notion_wire.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Connect, choose a database, and map its fields onto the article model.
///
/// Nothing here touches the no-wave session: the token is typed by the author,
/// checked with one `GET /v1/users/me`, and stored in secure storage by
/// [NotionConnections]. Disconnecting clears only the Notion slot.
class NotionSettingsCubit extends Cubit<NotionSettingsState> {
  NotionSettingsCubit({
    required this.connections,
    required this.clientBuilder,
  }) : super(const NotionSettingsState());

  final NotionConnections connections;

  /// Builds one client per call from a token. Injected so a test can supply a
  /// client backed by a mock HTTP client.
  final NotionSchemaGateway Function(String token) clientBuilder;

  /// Restores a stored connection and, when one exists, its data source.
  Future<void> load() async {
    emit(state.copyWith(isBusy: true, clearFailure: true));
    await connections.restore();
    final connection = connections.connection;
    emit(
      state.copyWith(
        isBusy: false,
        state: connections.state,
        workspaceName: connection?.workspaceName,
        dataSourceId: connection?.dataSourceId,
        dataSourceName: connection?.dataSourceName,
        mapping: connection?.mapping,
      ),
    );
    if (connection != null && connection.token.isNotEmpty) {
      await loadDatabases();
    }
  }

  /// Verifies and stores [token].
  Future<bool> connect(String token) async {
    emit(state.copyWith(isBusy: true, clearFailure: true));
    final result = await connections.connect(
      token,
      buildClient: clientBuilder,
    );
    if (isClosed) return false;
    final failure = result.fold((failure) => failure, (_) => null);
    final connection = result.getRight().toNullable();
    emit(
      state.copyWith(
        isBusy: false,
        state: connections.state,
        workspaceName: connection?.workspaceName,
        failure: failure,
      ),
    );
    if (failure != null) return false;
    await loadDatabases();
    return true;
  }

  /// Re-checks the stored token (the "reconnect" path after a rejection).
  Future<bool> verify() async {
    emit(state.copyWith(isBusy: true, clearFailure: true));
    final result = await connections.verify(buildClient: clientBuilder);
    if (isClosed) return false;
    final failure = result.fold((failure) => failure, (_) => null);
    emit(
      state.copyWith(
        isBusy: false,
        state: connections.state,
        workspaceName: result.getRight().toNullable()?.workspaceName ??
            state.workspaceName,
        failure: failure,
      ),
    );
    return failure == null;
  }

  /// Lists the data sources the integration can see, plus the schema of the
  /// currently selected one.
  Future<void> loadDatabases() async {
    final connection = connections.connection;
    if (connection == null || connection.token.isEmpty) return;
    emit(state.copyWith(isLoadingDatabases: true, clearFailure: true));
    final client = clientBuilder(connection.token);
    try {
      final databases = await client.searchDataSources();
      if (isClosed) return;
      emit(
        state.copyWith(
          isLoadingDatabases: false,
          databases: databases,
        ),
      );
      final selected = state.dataSourceId;
      if (selected != null && selected.isNotEmpty) {
        await loadSchema(selected);
      }
    } on NotionApiException catch (error) {
      if (error.code == NotionErrorCode.unauthorized) {
        connections.markRejected(error);
      }
      if (isClosed) return;
      emit(
        state.copyWith(
          isLoadingDatabases: false,
          state: connections.state,
          failure: notionFailureFor(error),
        ),
      );
    } finally {
      client.close();
    }
  }

  /// Reads one data source's properties and proposes a mapping.
  Future<void> selectDatabase(NotionDataSourceRef dataSource) async {
    emit(
      state.copyWith(
        dataSourceId: dataSource.id,
        dataSourceName: dataSource.title,
      ),
    );
    await loadSchema(dataSource.id);
  }

  Future<void> loadSchema(String dataSourceId) async {
    final connection = connections.connection;
    if (connection == null || connection.token.isEmpty) return;
    emit(state.copyWith(isLoadingSchema: true, clearFailure: true));
    final client = clientBuilder(connection.token);
    try {
      final schema = await client.dataSourceSchema(dataSourceId);
      if (isClosed) return;
      final previous = state.mapping;
      // The mapping the author chose before, re-resolved against the schema just
      // read: a renamed property keeps its role, a changed type loses it and is
      // reported, and nothing is silently written to the wrong field.
      final mapping = previous == null ||
              previous.dataSourceId != dataSourceId ||
              !previous.isUsable
          ? NotionFieldMapping.suggest(schema)
          : previous.remap(schema);
      final drifted = connection.schemaSignature != null &&
          connection.schemaSignature != schema.signature;
      emit(
        state.copyWith(
          isLoadingSchema: false,
          schema: schema,
          mapping: mapping,
          schemaChanged: drifted,
        ),
      );
    } on NotionApiException catch (error) {
      if (error.code == NotionErrorCode.unauthorized) {
        connections.markRejected(error);
      }
      if (isClosed) return;
      emit(
        state.copyWith(
          isLoadingSchema: false,
          state: connections.state,
          failure: notionFailureFor(error),
        ),
      );
    } finally {
      client.close();
    }
  }

  /// Records one field of the mapping, keeping the rest.
  void mapField(NotionFieldRole role, String? property) {
    final current = state.mapping ?? NotionFieldMapping.none;
    final next = switch (role) {
      NotionFieldRole.title => NotionFieldMapping(
        dataSourceId: current.dataSourceId,
        titleProperty: property ?? '',
        summaryProperty: current.summaryProperty,
        tagsProperty: current.tagsProperty,
        folderProperty: current.folderProperty,
        draftProperty: current.draftProperty,
      ),
      NotionFieldRole.summary => NotionFieldMapping(
        dataSourceId: current.dataSourceId,
        titleProperty: current.titleProperty,
        summaryProperty: property,
        tagsProperty: current.tagsProperty,
        folderProperty: current.folderProperty,
        draftProperty: current.draftProperty,
      ),
      NotionFieldRole.tags => NotionFieldMapping(
        dataSourceId: current.dataSourceId,
        titleProperty: current.titleProperty,
        summaryProperty: current.summaryProperty,
        tagsProperty: property,
        folderProperty: current.folderProperty,
        draftProperty: current.draftProperty,
      ),
      NotionFieldRole.draft => NotionFieldMapping(
        dataSourceId: current.dataSourceId,
        titleProperty: current.titleProperty,
        summaryProperty: current.summaryProperty,
        tagsProperty: current.tagsProperty,
        folderProperty: current.folderProperty,
        draftProperty: property,
      ),
    };
    emit(state.copyWith(mapping: next));
  }

  /// Saves the data source and mapping. Requires a title property: a database
  /// whose title cannot be written is not usable, and saying so here is better
  /// than a failed publish later.
  Future<bool> saveSelection() async {
    final schema = state.schema;
    final mapping = state.mapping;
    final dataSourceId = state.dataSourceId;
    if (schema == null || mapping == null || !mapping.isUsable ||
        dataSourceId == null) {
      emit(
        state.copyWith(
          failure: const Failure(
            '请先选择一个标题字段',
            kind: FailureKind.validation,
            code: 'notion.mapping_incomplete',
          ),
        ),
      );
      return false;
    }
    final result = await connections.selectDatabase(
      dataSource: NotionDataSourceRef(
        id: dataSourceId,
        title: state.dataSourceName ?? schema.title,
        databaseId: connections.connection?.databaseId,
      ),
      schema: schema,
      mapping: mapping,
    );
    if (isClosed) return false;
    return result.match(
      (failure) {
        emit(state.copyWith(failure: failure));
        return false;
      },
      (_) {
        emit(state.copyWith(schemaChanged: false));
        return true;
      },
    );
  }

  Future<void> disconnect() async {
    await connections.disconnect();
    if (isClosed) return;
    emit(
      const NotionSettingsState(),
    );
  }

  void clearFailure() => emit(state.copyWith(clearFailure: true));
}

/// The four article fields a Notion database can carry.
enum NotionFieldRole { title, summary, tags, draft }

class NotionSettingsState extends Equatable {
  const NotionSettingsState({
    this.state = NotionConnectionState.disconnected,
    this.workspaceName,
    this.dataSourceId,
    this.dataSourceName,
    this.databases = const [],
    this.schema,
    this.mapping,
    this.schemaChanged = false,
    this.isBusy = false,
    this.isLoadingDatabases = false,
    this.isLoadingSchema = false,
    this.failure,
  });

  final NotionConnectionState state;
  final String? workspaceName;
  final String? dataSourceId;
  final String? dataSourceName;
  final List<NotionDataSourceRef> databases;
  final NotionDatabaseSchema? schema;
  final NotionFieldMapping? mapping;

  /// True when the stored mapping was chosen against a different schema than
  /// the one just read.
  final bool schemaChanged;
  final bool isBusy;
  final bool isLoadingDatabases;
  final bool isLoadingSchema;
  final Failure? failure;

  bool get isConnected => state == NotionConnectionState.connected;
  bool get isRejected => state == NotionConnectionState.rejected;

  NotionSettingsState copyWith({
    NotionConnectionState? state,
    String? workspaceName,
    String? dataSourceId,
    String? dataSourceName,
    List<NotionDataSourceRef>? databases,
    NotionDatabaseSchema? schema,
    NotionFieldMapping? mapping,
    bool? schemaChanged,
    bool? isBusy,
    bool? isLoadingDatabases,
    bool? isLoadingSchema,
    Failure? failure,
    bool clearFailure = false,
  }) => NotionSettingsState(
    state: state ?? this.state,
    workspaceName: workspaceName ?? this.workspaceName,
    dataSourceId: dataSourceId ?? this.dataSourceId,
    dataSourceName: dataSourceName ?? this.dataSourceName,
    databases: databases ?? this.databases,
    schema: schema ?? this.schema,
    mapping: mapping ?? this.mapping,
    schemaChanged: schemaChanged ?? this.schemaChanged,
    isBusy: isBusy ?? this.isBusy,
    isLoadingDatabases: isLoadingDatabases ?? this.isLoadingDatabases,
    isLoadingSchema: isLoadingSchema ?? this.isLoadingSchema,
    failure: clearFailure ? null : (failure ?? this.failure),
  );

  @override
  List<Object?> get props => [
    state,
    workspaceName,
    dataSourceId,
    dataSourceName,
    databases,
    schema,
    mapping,
    schemaChanged,
    isBusy,
    isLoadingDatabases,
    isLoadingSchema,
    failure,
  ];
}
