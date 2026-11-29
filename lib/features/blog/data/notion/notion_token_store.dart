import 'dart:convert';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fpdart/fpdart.dart';

/// The saved Notion connection: the token plus what the author chose for it.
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

/// Persistence for the Notion token and choices.
///
/// Two independent slots in platform secure storage, deliberately not the
/// no-wave session's:
///
/// * the token, under its own key, because the two credentials have different
///   lifetimes and revoking one must not touch the other;
/// * the non-secret choices (workspace name, chosen data source, field
///   mapping) in the same JSON blob - they are not secrets, but keeping them
///   next to the token means one read decides whether Notion is connected.
///
/// A secure-storage failure is reported as a failure and never falls back to a
/// plain file: silently writing a Notion token to disk would make the secure
/// storage pointless. The local and no-wave sources do not read this store at
/// all, so a broken keychain here cannot break them.
abstract interface class NotionTokenStore {
  Future<Either<Failure, NotionConnection?>> read();

  Future<Either<Failure, Unit>> save(NotionConnection connection);

  Future<Either<Failure, Unit>> clear();
}

class SecureNotionTokenStore implements NotionTokenStore {
  SecureNotionTokenStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
    this.key = defaultKey,
  }) : _storage = storage;

  /// Named for what it holds, so a keychain inspection (and a future migration)
  /// can tell it from the no-wave session key.
  static const defaultKey = 'notion_connection_v1';

  final FlutterSecureStorage _storage;
  final String key;

  @override
  Future<Either<Failure, NotionConnection?>> read() async {
    try {
      final raw = await _storage.read(key: key);
      if (raw == null || raw.isEmpty) return right(null);
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return right(null);
      return right(_decode(decoded.cast<String, Object?>()));
    } on Object catch (error) {
      return left(
        Failure(
          '无法读取已保存的 Notion 令牌',
          kind: FailureKind.storage,
          code: 'notion.storage_read_failed',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Either<Failure, Unit>> save(NotionConnection connection) async {
    try {
      await _storage.write(key: key, value: jsonEncode(_encode(connection)));
      return right(unit);
    } on Object catch (error) {
      return left(
        Failure(
          '无法安全保存 Notion 令牌',
          kind: FailureKind.storage,
          code: 'notion.secure_storage_failed',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Either<Failure, Unit>> clear() async {
    try {
      await _storage.delete(key: key);
      return right(unit);
    } on Object catch (error) {
      return left(
        Failure(
          '无法删除 Notion 令牌',
          kind: FailureKind.storage,
          code: 'notion.secure_storage_failed',
          cause: error,
        ),
      );
    }
  }

  static Map<String, Object?> _encode(NotionConnection connection) => {
    'token': connection.token,
    'workspace': connection.workspaceName,
    if (connection.dataSourceId != null)
      'dataSourceId': connection.dataSourceId,
    if (connection.dataSourceName != null)
      'dataSourceName': connection.dataSourceName,
    if (connection.databaseId != null) 'databaseId': connection.databaseId,
    if (connection.mapping != null) 'mapping': connection.mapping!.toJson(),
    if (connection.schemaSignature != null)
      'schemaSignature': connection.schemaSignature,
    if (connection.connectedAt != null)
      'connectedAt': connection.connectedAt!.toUtc().toIso8601String(),
  };

  static NotionConnection _decode(Map<String, Object?> json) {
    final dataSourceId = json['dataSourceId'] as String?;
    final mappingRaw = json['mapping'];
    return NotionConnection(
      token: json['token'] as String? ?? '',
      workspaceName: json['workspace'] as String? ?? '',
      dataSourceId: dataSourceId,
      dataSourceName: json['dataSourceName'] as String?,
      databaseId: json['databaseId'] as String?,
      mapping: mappingRaw is Map && dataSourceId != null
          ? NotionFieldMapping.fromJson(
              dataSourceId,
              mappingRaw.cast<String, Object?>(),
            )
          : null,
      schemaSignature: json['schemaSignature'] as String?,
      connectedAt: DateTime.tryParse(json['connectedAt'] as String? ?? ''),
    );
  }
}

/// An in-memory store for tests and for a session that must not persist a
/// token (a widget test, a demo build).
class MemoryNotionTokenStore implements NotionTokenStore {
  MemoryNotionTokenStore([this.connection]);

  NotionConnection? connection;

  @override
  Future<Either<Failure, NotionConnection?>> read() async => right(connection);

  @override
  Future<Either<Failure, Unit>> save(NotionConnection connection) async {
    this.connection = connection;
    return right(unit);
  }

  @override
  Future<Either<Failure, Unit>> clear() async {
    connection = null;
    return right(unit);
  }
}

/// A store whose medium always fails - the shape a locked keychain takes on a
/// device that has never been unlocked since boot.
///
/// Used by tests to prove the app degrades to "Notion unavailable" without
/// touching the other sources.
class UnavailableNotionTokenStore implements NotionTokenStore {
  const UnavailableNotionTokenStore();

  static const failure = Failure(
    '无法读取已保存的 Notion 令牌',
    kind: FailureKind.storage,
    code: 'notion.storage_read_failed',
  );

  @override
  Future<Either<Failure, NotionConnection?>> read() async => left(failure);

  @override
  Future<Either<Failure, Unit>> save(NotionConnection connection) async =>
      left(failure);

  @override
  Future<Either<Failure, Unit>> clear() async => left(failure);
}
