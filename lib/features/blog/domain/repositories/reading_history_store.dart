import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';

/// One entry of the device-local reading history (issue #22).
///
/// Pure Dart value object; display fields are snapshots taken when the
/// article was read, so the list stays presentable even after the article
/// drops out of the bounded blog cache.
class ReadingHistoryEntry {
  /// The source the article came from.
  ///
  /// The history is scoped per account *and* per backend namespace, and the
  /// source says which of the two named the article inside it. A device
  /// article and a remote article are different entries even when their ids
  /// happen to look alike.
  final ContentSourceId source;

  /// The article's id in [source].
  final String blogId;

  final String title;
  final String posterName;
  final String imageUrl;
  final DateTime readAt;

  /// How far into the article the reader last was, from 0 to 1; null when
  /// it was never measured (see [ReadingHistoryStore.saveProgress]).
  final double? progress;

  const ReadingHistoryEntry({
    required this.blogId,
    required this.title,
    required this.posterName,
    required this.imageUrl,
    required this.readAt,
    this.progress,
    this.source = ContentSourceId.nowave,
  });

  /// The article's identity, as one value.
  ArticleRef get ref => ArticleRef(source: source, id: blogId);
}

/// How far a reader got with an article, as the history and the article
/// lists name it.
enum ReadingStage {
  /// Never measured, or barely begun: nothing worth saying.
  unstarted,

  /// Somewhere in the text: worth a percentage.
  partway,

  /// The end mark was in sight.
  finished,
}

/// Where a saved reading position starts to mean something.
abstract final class ReadingProgress {
  /// Below this the reader had barely begun: no offer to go back, and no
  /// percentage in the history.
  static const started = 0.05;

  /// From here the text is behind the reader - the end mark is in sight -
  /// and the article counts as read.
  static const finished = 0.95;

  /// The stage a saved [progress] stands for.
  static ReadingStage stageOf(double? progress) => switch (progress) {
    null => ReadingStage.unstarted,
    < started => ReadingStage.unstarted,
    >= finished => ReadingStage.finished,
    _ => ReadingStage.partway,
  };
}

/// Device-local reading history, scoped per audience.
///
/// The audience is the account that was signed in when the article was read,
/// or the device itself when nobody was signed in - see [ReadingAudience].
/// Which one applies is the source's decision, and the source says so with
/// its `guestReadingHistory` capability.
///
/// The history is never synced anywhere; signing out clears the *account's*
/// rows (see `AuthRepositoryImpl.logout`) and leaves the device's own rows
/// alone - the reads happened on this device and no account owned them. The
/// user can delete single entries or the whole list from the history page.
abstract class ReadingHistoryStore {
  /// Records (or re-records) [blog] as just read by [audience]: the
  /// composite primary key deduplicates re-reads and bumps
  /// [ReadingHistoryEntry.readAt].
  ///
  /// The row is filed under the article's own source, so a device article
  /// and a remote article are two entries even when their ids look alike.
  Future<void> record({required ReadingAudience audience, required Blog blog});

  /// The audience's most recent reads, newest first.
  Future<List<ReadingHistoryEntry>> list({
    required ReadingAudience audience,
    int limit = AppLimits.readingHistoryPageSize,
  });

  /// Remembers where [audience] left the article, as a share of the
  /// article's text from 0 to 1, so the reader can pick up there next time.
  /// Only an article already in the history is updated: the position belongs
  /// to its entry and goes when the entry does.
  Future<void> saveProgress({
    required ReadingAudience audience,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  });

  /// Where [audience] last left the article, or null when unknown.
  Future<double?> progressOf({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  });

  /// Deletes one entry.
  Future<void> remove({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  });

  /// Deletes every entry of [audience].
  Future<void> clear({required ReadingAudience audience});
}

/// Optional device-wide maintenance for pre-backend history. These rows cannot
/// be attributed to any account or server and must never be returned as normal
/// history. Deletion is explicit and affects the entire unattributed namespace.
abstract interface class UnattributedHistoryMaintenance {
  Future<bool> hasUnattributedHistory();
  Future<void> clearUnattributedHistory();
}
