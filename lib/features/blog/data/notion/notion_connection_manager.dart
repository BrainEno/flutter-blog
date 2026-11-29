import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/notion/notion_api_client.dart';
import 'package:belog/features/blog/data/notion/notion_token_store.dart';
import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:fpdart/fpdart.dart';

/// What the app knows about the Notion connection right now.
enum NotionConnectionState {
  /// No token, or the store could not be read.
  disconnected,

  /// A token exists. Whether it still works is only known after a call - use
  /// [NotionConnectionManager.status] to check.
  connected,

  /// Notion answered 401 for the stored token. The token is kept (so the
  /// author can see which workspace died) until they replace or disconnect it,
  /// but the source reports itself unusable.
  rejected,
}

/// Owns the Notion credential's lifecycle, separately from the no-wave
/// session.
///
/// Isolation is the whole point of this class:
///
/// * reading, refreshing and clearing a Notion token never touches the no-wave
///   session manager, the SQLite session copy, or the auth bloc;
/// * a failed read (locked keychain, corrupt blob) is *Notion's* problem and
///   leaves [NotionConnectionState.disconnected] - it can never make the local
///   source unusable or sign the user out of no-wave;
/// * a 401 from Notion is recorded here as [NotionConnectionState.rejected] and
///   never escalates: the app does not exit, and the other sources keep
///   working (acceptance criteria D).
///
/// It holds the token in memory for the lifetime of a request only; every
/// call that needs one asks [connect] first.
class NotionConnectionManager {
  NotionConnectionManager({required this.store});

  final NotionTokenStore store;

  NotionConnection? _connection;
  NotionConnectionState _state = NotionConnectionState.disconnected;
  Object? _lastError;
  final StreamController<NotionConnectionState> _changes =
      StreamController<NotionConnectionState>.broadcast();

  NotionConnection? get connection => _connection;

  NotionConnectionState get state => _state;

  /// Whether a token is stored, without asking the network.
  bool get hasToken => (_connection?.token ?? '').isNotEmpty;

  /// The failure of the last read, when there was one. Diagnostic only.
  Object? get lastError => _lastError;

  Stream<NotionConnectionState> get changes => _changes.stream;

  void dispose() => _changes.close();

  /// Loads the saved connection. Never throws; a broken store is reported as
  /// [NotionConnectionState.disconnected] plus [lastError].
  Future<void> restore() async {
    final result = await store.read();
    await result.match(
      (failure) async {
        _lastError = failure;
        _connection = null;
        _setState(NotionConnectionState.disconnected);
      },
      (connection) async {
        _lastError = null;
        _connection = connection;
        _setState(
          connection == null || connection.token.isEmpty
              ? NotionConnectionState.disconnected
              : NotionConnectionState.connected,
        );
      },
    );
  }

  /// The stored token, for a caller that builds its own client. Empty when
  /// nothing is connected.
  String get token => _connection?.token ?? '';

  /// Stores a new token and checks it against `GET /v1/users/me`.
  ///
  /// The token is only saved after the server accepted it, so a typo does not
  /// leave a broken connection behind - and a token that cannot be stored
  /// securely is refused rather than downgraded to a file.
  Future<Either<Failure, NotionConnection>> connect(
    String token, {
    required NotionApiClient Function(String token) buildClient,
  }) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      return left(
        const Failure(
          '请先填写 Notion 令牌',
          kind: FailureKind.validation,
          code: 'notion.token_empty',
        ),
      );
    }
    if (!looksLikeNotionToken(trimmed)) {
      return left(
        const Failure(
          '这不是有效的 Notion 令牌',
          kind: FailureKind.validation,
          code: 'notion.token_invalid',
        ),
      );
    }
    final client = buildClient(trimmed);
    try {
      final identity = await client.me();
      final connection = NotionConnection(
        token: trimmed,
        workspaceName: identity.workspaceName,
        connectedAt: DateTime.now().toUtc(),
      );
      final saved = await store.save(connection);
      return saved.match(
        (failure) => left(failure),
        (_) {
          _connection = connection;
          _lastError = null;
          _setState(NotionConnectionState.connected);
          return right(connection);
        },
      );
    } on NotionApiException catch (error) {
      final failure = notionFailure(error);
      if (failure.kind == FailureKind.auth) {
        _setState(NotionConnectionState.rejected);
      }
      return left(failure);
    } finally {
      client.close();
    }
  }

  /// Checks the stored token with a cheap request and records the outcome.
  Future<Either<Failure, NotionIdentity>> verify({
    required NotionApiClient Function(String token) buildClient,
  }) async {
    final token = _connection?.token ?? '';
    if (token.isEmpty) {
      return left(
        const Failure(
          '尚未连接 Notion',
          kind: FailureKind.auth,
          code: 'notion.unauthorized',
        ),
      );
    }
    final client = buildClient(token);
    try {
      final identity = await client.me();
      _setState(NotionConnectionState.connected);
      if (identity.workspaceName.isNotEmpty &&
          identity.workspaceName != _connection?.workspaceName) {
        _connection = _connection!.withWorkspace(identity.workspaceName);
        await store.save(_connection!);
      }
      return right(identity);
    } on NotionApiException catch (error) {
      final failure = notionFailure(error);
      if (failure.kind == FailureKind.auth) {
        _setState(NotionConnectionState.rejected);
      }
      return left(failure);
    } finally {
      client.close();
    }
  }

  /// Remembers the chosen data source and its field mapping.
  Future<Either<Failure, Unit>> selectDatabase({
    required NotionDataSourceRef dataSource,
    required NotionDatabaseSchema schema,
    required NotionFieldMapping mapping,
  }) async {
    final current = _connection;
    if (current == null || current.token.isEmpty) {
      return left(
        const Failure(
          '尚未连接 Notion',
          kind: FailureKind.auth,
          code: 'notion.unauthorized',
        ),
      );
    }
    final updated = current.withDatabase(
      dataSourceId: dataSource.id,
      dataSourceName: dataSource.title,
      databaseId: dataSource.databaseId,
      mapping: mapping,
      schemaSignature: schema.signature,
    );
    final saved = await store.save(updated);
    return saved.match(
      (failure) => left(failure),
      (_) {
        _connection = updated;
        _setState(NotionConnectionState.connected);
        return right(unit);
      },
    );
  }

  /// Replaces the field mapping only (a schema change the author accepted).
  Future<Either<Failure, Unit>> updateMapping({
    required NotionFieldMapping mapping,
    required String schemaSignature,
  }) async {
    final current = _connection;
    if (current == null) {
      return left(
        const Failure(
          '尚未连接 Notion',
          kind: FailureKind.auth,
          code: 'notion.unauthorized',
        ),
      );
    }
    final updated = current.withDatabase(
      dataSourceId: mapping.dataSourceId,
      dataSourceName: current.dataSourceName ?? '',
      databaseId: current.databaseId,
      mapping: mapping,
      schemaSignature: schemaSignature,
    );
    final saved = await store.save(updated);
    return saved.match(
      (failure) => left(failure),
      (_) {
        _connection = updated;
        return right(unit);
      },
    );
  }

  /// Forgets the connection. Local articles and no-wave stay exactly as they
  /// are; only the Notion slot is cleared.
  Future<Either<Failure, Unit>> disconnect() async {
    final cleared = await store.clear();
    _connection = null;
    _setState(NotionConnectionState.disconnected);
    return cleared;
  }

  /// Records that the server rejected the stored token.
  ///
  /// Called by the source when a request answers 401. It changes only this
  /// manager's state: the token is not deleted (the author may want to see
  /// which workspace it was) and nothing else in the app is told to sign out.
  void markRejected(Object error) {
    _lastError = error;
    _setState(NotionConnectionState.rejected);
  }

  void _setState(NotionConnectionState state) {
    if (_state == state) return;
    _state = state;
    if (!_changes.isClosed) _changes.add(state);
  }

  /// Whether a string *looks* like a Notion secret.
  ///
  /// Only a shape check, for a fast, offline "that cannot be right" message.
  /// The server has the final word. Accepts both spellings Notion has used
  /// (`secret_…` and the current `ntn_…`).
  static bool looksLikeNotionToken(String token) {
    final trimmed = token.trim();
    if (trimmed.length < 20 || trimmed.contains(RegExp(r'\s'))) return false;
    return trimmed.startsWith('secret_') || trimmed.startsWith('ntn_');
  }

  /// One classified [Failure] for every Notion error, with the stable code the
  /// UI localizes.
  static Failure notionFailure(NotionApiException error) {
    switch (error.code) {
      case NotionErrorCode.unauthorized:
        return Failure(
          'Notion 授权已失效',
          kind: FailureKind.auth,
          code: error.code,
          cause: error,
        );
      case NotionErrorCode.notFound:
        return Failure(
          '该页面或数据库未分享给此 integration',
          kind: FailureKind.validation,
          code: error.code,
          cause: error,
        );
      case NotionErrorCode.rateLimited:
        return Failure(
          'Notion 请求频率受限，请稍后重试',
          kind: FailureKind.server,
          code: error.code,
          cause: error,
        );
      case NotionErrorCode.offline:
        return Failure.networkOffline(cause: error);
      case NotionErrorCode.timeout:
        return Failure.timeout(cause: error);
      case NotionErrorCode.network:
        return Failure.networkOffline(cause: error);
      case NotionErrorCode.conflict:
        return Failure(
          'Notion 页面在此期间被修改',
          kind: FailureKind.validation,
          code: error.code,
          cause: error,
        );
      case NotionErrorCode.invalidRequest:
        return Failure(
          'Notion 拒绝了这次请求',
          kind: FailureKind.validation,
          code: error.code,
          cause: error,
        );
      default:
        return Failure(
          'Notion 请求失败',
          kind: FailureKind.server,
          code: error.code,
          cause: error,
        );
    }
  }
}

