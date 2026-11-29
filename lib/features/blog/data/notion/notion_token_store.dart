import 'dart:convert';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_connection_port.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fpdart/fpdart.dart';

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
