import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The Notion integration token, and where it lives.
///
/// The token is a credential, so it does not go into the compiled app, into
/// `--dart-define`, into `env.json` or into the plain SQLite database. It
/// lives in the platform secure storage - the iOS Keychain, the Android
/// Keystore-backed encrypted storage and the equivalent vaults on desktop -
/// which is where the no-wave session tokens already live.
///
/// Only the token is here. The data source id the token reads is not a
/// secret: it is a document id that appears in the workspace's own URLs, and
/// it is configuration rather than credential.
class NotionCredentialStore {
  const NotionCredentialStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  /// The slot the token is filed under.
  ///
  /// Its own name, not the no-wave session's: the two credentials belong to
  /// two different servers, and one slot that held both would be a slot whose
  /// clearing takes the wrong one with it.
  static const String storageKey = 'notion_token_v1';

  final FlutterSecureStorage _storage;

  /// The token, or null when none is stored.
  ///
  /// A blank string counts as no token: it is what a half-typed paste leaves
  /// behind, and a request with it would fail in a way that reads like a
  /// wrong token rather than an empty one.
  Future<String?> readToken() async {
    final raw = await _storage.read(key: storageKey);
    final token = raw?.trim();
    if (token == null || token.isEmpty) return null;
    return token;
  }

  /// Stores [token], replacing whatever was there.
  Future<void> writeToken(String token) =>
      _storage.write(key: storageKey, value: token.trim());

  /// Forgets the token.
  ///
  /// This is what "revoke the integration" means on the device: the token is
  /// gone from here, and the workspace owner can revoke it on Notion's side.
  /// The two are separate acts, and the app can only do its half.
  Future<void> clear() => _storage.delete(key: storageKey);
}
