import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// What one refresh learned about a local article with a remote copy.
enum SyncFinding {
  /// Nothing has changed anywhere since the last publish.
  upToDate,

  /// The remote copy changed and this device did not: the local article can
  /// take the remote text without a decision from the author.
  remoteOnly,

  /// This device changed and the remote copy did not: the author can push.
  localOnly,

  /// Both changed. Someone has to choose; nothing is overwritten until they
  /// do. This is acceptance criterion H.
  conflict,
}

/// The evidence a conflict screen shows: the two texts, and when each changed.
class SyncReport {
  const SyncReport({
    required this.article,
    required this.finding,
    this.remote,
    this.target,
  });

  /// The local article as it is on this device.
  final Article article;

  final SyncFinding finding;

  /// The remote copy, when it could be read.
  final Article? remote;

  /// The source the remote copy is in.
  final ArticleSourceId? target;

  bool get hasConflict => finding == SyncFinding.conflict;
}

/// How an author resolved a conflict.
enum ConflictResolution {
  /// Keep the text on this device (and push it to the remote on the next
  /// publish, which then needs no confirmation because the author chose it).
  keepLocal,

  /// Replace this device's text with the remote copy.
  keepRemote,

  /// Keep both: the remote text becomes a second local article, the device's
  /// text stays where it is. Published as two independent articles from then
  /// on, which is stated in the UI.
  keepBoth,
}

/// Refreshes remote copies and resolves the three-way decision between this
/// device and the copy it published.
///
/// There is no background sync and no polling here: an article is checked when
/// the author asks (opening it, opening the local library, pressing refresh).
/// Notion offers webhooks, but a webhook needs a server this app does not have;
/// pretending otherwise would be the "fake real-time" the brief forbids.
class ArticleSyncService {
  ArticleSyncService({required this.sources, required this.localStore});

  final ArticleSourceManager sources;
  final SqliteLocalArticleStore localStore;

  /// Compares the device's copy of [local] with its publication in [target].
  Future<Either<Failure, SyncReport>> inspect(
    Article local, {
    ArticleSourceId? target,
  }) async {
    final publication = target != null
        ? await localStore.publication(local.ref.id, target)
        : local.remote;
    if (publication == null || publication.id.isEmpty) {
      return right(
        SyncReport(article: local, finding: SyncFinding.localOnly),
      );
    }
    final sourceId = publication.source;
    if (!sources.has(sourceId)) {
      return right(SyncReport(article: local, finding: SyncFinding.localOnly));
    }
    final remote = await sources.source(sourceId).get(publication.ref);
    if (remote.isLeft()) {
      final failure = remote.getLeft().toNullable();
      // A remote copy that no longer exists is "only local" now: the author
      // can publish again to create it.
      if (failure?.kind == FailureKind.validation) {
        return right(
          SyncReport(article: local, finding: SyncFinding.localOnly),
        );
      }
      return left(failure ?? Failure.unknown());
    }
    final remoteArticle = remote.getRight().toNullable()!;
    final remoteChanged = publication.revision != null &&
        remoteArticle.remote?.revision != null &&
        publication.revision != remoteArticle.remote!.revision;
    // "Local changed" means this article's text is newer than the moment it was
    // last published. The store keeps the publication time; the row keeps the
    // edit time.
    final lastPublished = await localStore.lastPublishedMicros(
      local.ref.id,
      sourceId,
    );
    final localChanged =
        local.updatedAt.isAfter(
          DateTime.fromMicrosecondsSinceEpoch(lastPublished, isUtc: true),
        );
    final finding = switch ((remoteChanged, localChanged)) {
      (false, false) => SyncFinding.upToDate,
      (true, false) => SyncFinding.remoteOnly,
      (false, true) => SyncFinding.localOnly,
      (true, true) => SyncFinding.conflict,
    };
    return right(
      SyncReport(
        article: local,
        finding: finding,
        remote: remoteArticle,
        target: sourceId,
      ),
    );
  }

  /// Applies [resolution] to [report].
  ///
  /// Every branch writes only after it has everything it needs:
  ///
  /// * [ConflictResolution.keepLocal] changes nothing on this device; it
  ///   records the decision so the next publish is not treated as an
  ///   overwrite;
  /// * [ConflictResolution.keepRemote] replaces the device's text with the
  ///   remote article and resets the link to the remote revision;
  /// * [ConflictResolution.keepBoth] inserts the remote text as a second local
  ///   article and leaves the original untouched - the original keeps its link,
  ///   so a later publish still targets the same remote article.
  Future<Either<Failure, Article>> resolve({
    required SyncReport report,
    required ConflictResolution resolution,
  }) async {
    final local = report.article;
    final remote = report.remote;
    if (remote == null) {
      return right(local);
    }
    switch (resolution) {
      case ConflictResolution.keepLocal:
        final link = await localStore.publication(
          local.ref.id,
          remote.ref.source,
        );
        if (link != null) {
          await localStore.recordPublication(
            localId: local.ref.id,
            remote: ArticleRemoteLink(
              source: remote.ref.source,
              id: link.id,
              url: link.url,
              // The device's text no longer matches the remote revision; the
              // next publish has to write it.
              revision: link.revision,
            ),
            sync: ArticleSyncState.pending,
            publishedAt: DateTime.now().toUtc(),
          );
        }
        return right(local.withSync(ArticleSyncState.pending));
      case ConflictResolution.keepRemote:
        final saved = await localStore.save(
          id: local.ref.id,
          draft: ArticleDraft(
            title: remote.title,
            body: remote.body,
            summary: remote.summary,
            tags: remote.tags,
            folder: local.folder,
            isDraft: remote.isDraft,
            coverUrl: remote.coverUrl,
            contentFormat: remote.contentFormat,
            contentLoss: remote.contentLoss,
          ),
          // The remote's own timestamp, so the row does not claim an edit
          // happened here just now.
          updatedAt: remote.updatedAt,
        );
        return saved.match(
          (failure) => left(failure),
          (article) async {
            await localStore.recordPublication(
              localId: local.ref.id,
              remote: ArticleRemoteLink(
                source: remote.ref.source,
                id: remote.ref.id,
                url: remote.remote?.url,
                revision: remote.remote?.revision,
              ),
              sync: ArticleSyncState.synced,
              contentLoss: remote.contentLoss,
              publishedAt: DateTime.now().toUtc(),
            );
            return right(article.withSync(ArticleSyncState.synced));
          },
        );
      case ConflictResolution.keepBoth:
        final inserted = await localStore.insertImported(
          title: remote.title,
          body: remote.body,
          summary: remote.summary,
          tags: remote.tags,
          folder: local.folder,
          isDraft: true,
          contentFormat: remote.contentFormat,
          contentLoss: remote.contentLoss,
          remote: ArticleRemoteLink(
            source: remote.ref.source,
            id: remote.ref.id,
            url: remote.remote?.url,
            revision: remote.remote?.revision,
          ),
          sync: ArticleSyncState.synced,
        );
        // The original keeps its own link; only the *copy's* text is new. That
        // is why this returns the original, still marked as needing a push.
        return inserted.match(
          (failure) => left(failure),
          (_) async {
            final link = await localStore.publication(
              local.ref.id,
              remote.ref.source,
            );
            if (link != null) {
              await localStore.recordPublication(
                localId: local.ref.id,
                remote: link,
                sync: ArticleSyncState.pending,
                publishedAt: DateTime.now().toUtc(),
              );
            }
            return right(local.withSync(ArticleSyncState.pending));
          },
        );
    }
  }
}
