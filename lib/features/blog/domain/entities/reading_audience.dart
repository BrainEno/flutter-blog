/// Whose reading history a row belongs to.
///
/// The reading history is device-local: it never leaves the device and it is
/// never synced anywhere (issue #22). But every row still belongs to
/// *someone*, and there are two someones:
///
/// * the **account** that was signed in when the article was read, and
/// * the **device** itself, for the reads of a reader who was not signed in.
///
/// The device is an audience like any other, and it is deliberately not an
/// account: it has no session, no profile, and no way to be signed out of. A
/// row filed under it survives a sign-out, which is the point - the reads
/// happened on this device, and no account ever owned them.
///
/// Which of the two applies is the *source's* decision, not the reader's:
/// a source that keeps no history for a reader who is not signed in records
/// a guest read nowhere, and a source that keeps one files it under the
/// device.
///
/// The key is what the rows are filed under on disk, so it must not collide
/// with an account id. Account ids are server-issued; this one is a word no
/// server issues, and it sits in the same column as the account ids - so a
/// row under it is a device row and nothing else can be mistaken for it.
class ReadingAudience {
  const ReadingAudience._(this.key, this.isDevice);

  /// The audience of the account with [userId].
  ///
  /// An empty id is not an audience: it would file the rows under a key no
  /// reader can be shown again. Use [device] for "nobody is signed in".
  factory ReadingAudience.account(String userId) {
    if (userId.trim().isEmpty) {
      throw ArgumentError('An account audience needs an account id.');
    }
    return ReadingAudience._(userId, false);
  }

  /// The device's own audience: the reads of a reader who is not signed in.
  static const ReadingAudience device = ReadingAudience._(
    deviceAudienceKey,
    true,
  );

  /// The key the rows of this audience are filed under.
  final String key;

  /// Whether this audience is the device rather than an account.
  final bool isDevice;

  /// Whether this audience belongs to the account with [userId].
  bool isAccount(String userId) => !isDevice && key == userId;

  @override
  bool operator ==(Object other) =>
      other is ReadingAudience &&
      other.key == key &&
      other.isDevice == isDevice;

  @override
  int get hashCode => Object.hash(key, isDevice);

  @override
  String toString() =>
      isDevice ? 'ReadingAudience(device)' : 'ReadingAudience(account:$key)';
}

/// The key the device's own reads are filed under.
///
/// A word no server would issue as an account id, so a row under it can
/// never be confused with an account's row - and never with a row written
/// by a source that files its history under a different key.
const String deviceAudienceKey = '__device__';
