import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/storage/app_database.dart';

/// Which content source the app was last pointed at.
///
/// The *active target* is the one fact about "where does this app read
/// from" that has to survive a restart: the reader pointed the app at a
/// Notion workspace, and the next launch is expected to come up there
/// rather than silently back on the backend.
///
/// It is a preference, not a secret, so it lives in the app's own metadata
/// table. Two rules keep it honest:
///
/// * it names a **target** - a source and an identity inside it - and not an
///   origin. An origin cannot say which Notion workspace it means, so a
///   persisted origin would come back as "the same origin, whichever
///   workspace that is";
/// * it names no credential. The Notion token lives in the platform's secure
///   storage and is never written here, so a reader who copies this app's
///   database off the device gets no key with it.
///
/// A stored target that names a source this launch does not hold is not an
/// error to be raised at the reader: it is a target for a source that is not
/// configured here, and [read] answers null so the launch falls back to the
/// source it was built for.
class ContentSourceTargetStore {
  const ContentSourceTargetStore(this.database);

  /// The metadata key the target is filed under.
  static const String storageKey = 'active_content_source';

  final AppDatabase database;

  /// The stored target, or null when there is none to use.
  ///
  /// Null for a stored name this build cannot make sense of - a source it
  /// does not have, or a name that is not a target at all. The launch then
  /// starts on the source it was built for, which is a working app rather
  /// than a crash.
  Future<ContentSourceTarget?> read() async {
    final raw = await database.readMetadata(storageKey);
    if (raw == null) return null;
    return ContentSourceTarget.fromWire(raw);
  }

  /// Files [target] as the active one.
  Future<void> write(ContentSourceTarget target) =>
      database.writeMetadata(storageKey, target.wireName);

  /// Forgets the active target.
  Future<void> clear() => database.deleteMetadata(storageKey);
}
