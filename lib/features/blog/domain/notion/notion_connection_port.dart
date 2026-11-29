import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:belog/features/blog/domain/notion/notion_wire.dart';
import 'package:fpdart/fpdart.dart';

/// The saved Notion connection: the token plus what the author chose for it.
///
/// Lives in the domain because the settings screen's state is built from it,
/// and a presentation cubit may not import `data/`
/// (`scripts/tests/test_platform_configs.py`). It is a value, not a client: no
/// HTTP, no secure storage, no side effect.
class NotionConnection {
  const NotionConnection({
    required this.token,
    this.workspaceName = '',
    this.dataSourceId,
    this.dataSourceName,
    this.databaseId,
    this.mapping,
    this.schemaSignature,
    this.connectedAt,
  });

  /// The integration token. Never logged, never written to a file, never put
  /// in an article or a backup.
  final String token;
  final String workspaceName;
  final String? dataSourceId;
  final String? dataSourceName;
  final String? databaseId;
  final NotionFieldMapping? mapping;

  /// The schema signature at the time the mapping was chosen, so a later read
  /// that differs can say "the fields changed" instead of silently re-mapping.
  final String? schemaSignature;
  final DateTime? connectedAt;

  NotionConnection withWorkspace(String name) => NotionConnection(
    token: token,
    workspaceName: name,
    dataSourceId: dataSourceId,
    dataSourceName: dataSourceName,
    databaseId: databaseId,
    mapping: mapping,
    schemaSignature: schemaSignature,
    connectedAt: connectedAt,
  );

  NotionConnection withDatabase({
    required String dataSourceId,
    required String dataSourceName,
    String? databaseId,
    required NotionFieldMapping mapping,
    required String schemaSignature,
  }) => NotionConnection(
    token: token,
    workspaceName: workspaceName,
    dataSourceId: dataSourceId,
    dataSourceName: dataSourceName,
    databaseId: databaseId,
    mapping: mapping,
    schemaSignature: schemaSignature,
    connectedAt: connectedAt,
  );
}

/// Where the connection is, as far as the app knows.
enum NotionConnectionState {
  /// No token, or the store could not be read.
  disconnected,

  /// A token exists. Whether it still works is only known after a call.
  connected,

  /// Notion answered 401 for the stored token. The token is kept (so the
  /// author can see which workspace died) until they replace or disconnect it,
  /// but the source reports itself unusable.
  rejected,
}

/// One Notion client, as the settings screen uses it.
///
/// The screen needs four calls: who the token acts as, which data sources the
/// integration can see, one data source's schema, and a close. Narrowing them
/// here means the cubit does not import the HTTP client at all.
abstract interface class NotionSchemaGateway {
  /// Which workspace the token belongs to. Throws [NotionApiException] (a
  /// domain type, see `notion_wire.dart`) on any protocol failure.
  Future<NotionIdentity> me();

  /// The data sources this integration can see.
  Future<List<NotionDataSourceRef>> searchDataSources();

  /// The properties of one data source, for proposing a field mapping.
  Future<NotionDatabaseSchema> dataSourceSchema(String dataSourceId);

  /// Releases the underlying HTTP connection.
  void close();
}

/// The Notion connection store and its credential lifecycle, as the settings
/// screen uses it.
///
/// The implementation (`NotionConnectionManager` in `data/`) owns the secure
/// storage and the client factory; this port is what the cubit may know about.
abstract interface class NotionConnections {
  /// The saved connection, if any.
  NotionConnection? get connection;

  /// Where the connection stands right now.
  NotionConnectionState get state;

  /// Notifies when [state] changes.
  Stream<NotionConnectionState> get changes;

  /// Loads the saved connection. Never throws; a broken store reads as
  /// [NotionConnectionState.disconnected].
  Future<void> restore();

  /// Checks [token] with one identity call and stores it when it works.
  Future<Either<Failure, NotionConnection>> connect(
    String token, {
    required NotionSchemaGateway Function(String token) buildClient,
  });

  /// Re-checks the stored token. Returns who it acts as.
  Future<Either<Failure, NotionIdentity>> verify({
    required NotionSchemaGateway Function(String token) buildClient,
  });

  /// Saves the chosen data source, its schema and the field mapping.
  Future<Either<Failure, Unit>> selectDatabase({
    required NotionDataSourceRef dataSource,
    required NotionDatabaseSchema schema,
    required NotionFieldMapping mapping,
  });

  /// Records a 401 from Notion for the stored token without escalating it.
  void markRejected(Object error);

  /// Forgets the token. Touches only the Notion slot.
  Future<Either<Failure, Unit>> disconnect();
}
