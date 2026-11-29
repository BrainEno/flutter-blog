import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';

/// How a cross-source write should relate the two articles.
enum PublishMode {
  /// Create an independent copy; later edits do not follow it.
  copy,

  /// Publish and remember the target as this article's remote, so publishing
  /// again updates that article instead of creating a second one.
  publishLinked,
}

/// What a cross-source publish did.
class PublishResult {
  const PublishResult({
    required this.target,
    required this.remote,
    required this.updatedExisting,
    required this.article,
    this.contentLoss = ContentLoss.none,
  });

  final ArticleSourceId target;

  /// Where the copy lives in [target].
  final ArticleRemoteLink remote;

  /// True when an earlier publish was found and updated (the idempotent path).
  final bool updatedExisting;

  /// The article as the target stored it.
  final Article article;

  /// What the conversion to the target dropped. Shown to the author.
  final ContentLoss contentLoss;
}

/// Moves articles between sources: Local -> no-wave, Local -> Notion,
/// Notion -> Local, no-wave -> Local.
///
/// The rules this class exists to keep:
///
/// * **the source article is never touched on failure.** Every write goes to
///   the target first; the local row is only updated after a target write
///   succeeded, and even then only its publication link. A failed publish
///   leaves the local text byte-for-byte identical, which is acceptance
///   criterion F;
/// * **a repeated publish updates, it does not duplicate.** For a local
///   article, the link row is looked up before anything is created; when it
///   exists the target article is updated through the port (with the remote
///   revision captured at that publish as its expected revision). For a copy
///   the author explicitly asked for (`PublishMode.copy`), a new article is
///   the point and no link is recorded, so the next publish is a new copy
///   again;
/// * **a remote change is detected before it is overwritten.** When the target
///   article's revision moved past the one recorded at the last publish, the
///   caller is asked to confirm; without confirmation the publish stops with
///   [PublishConflict] and nothing is written.
class ArticlePublisher {
  ArticlePublisher({required this.sources, required this.localStore});

  final ArticleSourceManager sources;
  final SqliteLocalArticleStore localStore;

  /// The sources a local article can be published to, as far as this build is
  /// concerned. Local itself is excluded: "publish to the device" is a save.
  List<ArticleSourceId> get publishTargets => [
    for (final id in sources.available)
      if (id != ArticleSourceId.local && sources.capabilitiesOf(id).canPublishTo)
        id,
  ];

  /// Publishes [article] (which must be the device's own) to [target].
  ///
  /// [confirmedOverwrite] must be true only after the author was shown the
  /// remote change and chose to replace it; see [checkTarget].
  Future<Either<Failure, PublishResult>> publishLocal({
    required Article article,
    required ArticleSourceId target,
    PublishMode mode = PublishMode.publishLinked,
    bool confirmedOverwrite = false,
  }) async {
    if (article.ref.source != ArticleSourceId.local) {
      return left(sourceNotLocal(article.ref.source));
    }
    if (!sources.has(target) || target == ArticleSourceId.local) {
      return left(
        Failure(
          '无法发布到该来源',
          kind: FailureKind.validation,
          code: 'publish.target_unavailable',
        ),
      );
    }
    final targetSource = sources.source(target);
    if (!targetSource.capabilities.canPublishTo) {
      return left(unsupportedBySource(target, '发布'));
    }
    final status = await targetSource.status();
    if (!status.isReady) {
      return left(
        Failure(
          '目标来源尚未连接',
          kind: FailureKind.auth,
          code: 'publish.target_not_ready',
        ),
      );
    }

    final draft = ArticleDraft(
      title: article.title,
      body: article.body,
      summary: article.summary,
      tags: article.tags,
      folder: article.folder,
      isDraft: article.isDraft,
      coverUrl: article.coverUrl,
      contentFormat: article.contentFormat,
      contentLoss: article.contentLoss,
    );

    try {
      if (mode == PublishMode.publishLinked) {
        final existing = await localStore.publication(article.ref.id, target);
        if (existing != null) {
          // A link exists: this is the idempotent path. Detect a remote change
          // first so an update cannot silently replace an edit made in Notion.
          final remote = await targetSource.get(existing.ref);
          if (remote.isLeft()) {
            final failure = remote.getLeft().toNullable();
            // A deleted remote copy is not a conflict: republishing creates a
            // fresh article and replaces the stale link.
            if (failure?.code != 'source.not_found' &&
                failure?.code != 'notion.not_found') {
              return left(failure ?? Failure.unknown());
            }
          } else {
            final current = remote.getRight().toNullable()!;
            final changedRemotely =
                existing.revision != null &&
                current.remote?.revision != null &&
                current.remote!.revision != existing.revision;
            if (changedRemotely && !confirmedOverwrite) {
              return left(
                Failure(
                  '目标文章已被修改，需要确认覆盖',
                  kind: FailureKind.validation,
                  code: 'publish.conflict',
                  cause: current,
                ),
              );
            }
            final updated = await targetSource.update(
              ArticleUpdate(
                ref: existing.ref,
                draft: draft,
                expectedRevision:
                    current.remote?.revision ?? existing.revision,
              ),
            );
            return updated.match(
              (failure) => left(failure),
              (stored) async {
                final link = ArticleRemoteLink(
                  source: target,
                  id: stored.ref.id,
                  url: stored.remote?.url,
                  revision: stored.remote?.revision,
                );
                await localStore.recordPublication(
                  localId: article.ref.id,
                  remote: link,
                  sync: ArticleSyncState.synced,
                  contentLoss: stored.contentLoss,
                  publishedAt: DateTime.now().toUtc(),
                );
                return right(
                  PublishResult(
                    target: target,
                    remote: link,
                    updatedExisting: true,
                    article: stored,
                    contentLoss: stored.contentLoss,
                  ),
                );
              },
            );
          }
        }
      }

      // First publish (or an explicit copy): create. A `copy` records no link,
      // which is what makes a later copy a copy rather than an update.
      final created = await targetSource.create(draft);
      return created.match(
        (failure) async {
          // The local article is untouched: nothing was written to it yet, so a
          // failed publish cannot have changed it, and no publication link is
          // recorded - an empty remote id would make the next publish look for
          // an article that does not exist.
          return left(failure);
        },
        (stored) async {
          final link = ArticleRemoteLink(
            source: target,
            id: stored.ref.id,
            url: stored.remote?.url,
            revision: stored.remote?.revision,
          );
          if (mode == PublishMode.publishLinked) {
            await localStore.recordPublication(
              localId: article.ref.id,
              remote: link,
              sync: ArticleSyncState.synced,
              contentLoss: stored.contentLoss,
              publishedAt: DateTime.now().toUtc(),
            );
          }
          return right(
            PublishResult(
              target: target,
              remote: link,
              updatedExisting: false,
              article: stored,
              contentLoss: stored.contentLoss,
            ),
          );
        },
      );
    } on Object catch (error) {
      return left(Failure.unknown(cause: error));
    }
  }

  /// Copies a remote article onto this device (Notion -> Local,
  /// no-wave -> Local).
  ///
  /// Idempotent the same way publishing is: if a local article already
  /// records [article]'s remote as its source, that article is returned with
  /// `created: false` instead of a second copy being made. [replaceExisting]
  /// forces a fresh copy for an author who wants one.
  Future<Either<Failure, LocalCopyResult>> copyToLocal(
    Article article, {
    bool replaceExisting = false,
  }) async {
    if (article.ref.source == ArticleSourceId.local) {
      return left(sourceNotLocal(ArticleSourceId.local));
    }
    final source = sources.source(article.ref.source);
    // Read the article fresh: a list row carries no body, and a copy of an
    // empty body would be worse than a failure.
    final fresh = await source.get(article.ref);
    final resolved = fresh.getRight().toNullable() ?? article;
    if (!replaceExisting) {
      final existing = await localStore.findByRemote(
        resolved.ref.source,
        resolved.ref.id,
      );
      if (existing != null) {
        return right(LocalCopyResult(article: existing, created: false));
      }
    }
    final inserted = await localStore.insertImported(
      title: resolved.title,
      body: resolved.body,
      summary: resolved.summary,
      tags: resolved.tags,
      folder: resolved.folder,
      isDraft: resolved.isDraft,
      contentFormat: resolved.contentFormat,
      contentLoss: resolved.contentLoss,
      remote: ArticleRemoteLink(
        source: resolved.ref.source,
        id: resolved.ref.id,
        url: resolved.remote?.url,
        revision: resolved.remote?.revision,
      ),
      sync: ArticleSyncState.synced,
    );
    return inserted.map(
      (local) => LocalCopyResult(article: local, created: true),
    );
  }

  /// Checks whether publishing [local] to [target] would overwrite a remote
  /// change. Returns the remote article when it would, and null when there is
  /// nothing to warn about (no link yet, or nothing changed).
  Future<Either<Failure, Article?>> checkTarget({
    required Article local,
    required ArticleSourceId target,
  }) async {
    if (local.ref.source != ArticleSourceId.local) {
      return left(sourceNotLocal(local.ref.source));
    }
    if (!sources.has(target) || target == ArticleSourceId.local) return right(null);
    final link = await localStore.publication(local.ref.id, target);
    if (link == null || link.id.isEmpty) return right(null);
    final remote = await sources.source(target).get(link.ref);
    return remote.match(
      (failure) => right(null),
      (current) async {
        final changed =
            link.revision != null &&
            current.remote?.revision != null &&
            current.remote!.revision != link.revision;
        return right<Failure, Article?>(changed ? current : null);
      },
    );
  }

  static Failure sourceNotLocal(ArticleSourceId source) => Failure(
    '只能发布本机文章',
    kind: FailureKind.validation,
    code: 'publish.source_not_local',
    cause: source.wireName,
  );
}

class LocalCopyResult {
  const LocalCopyResult({required this.article, required this.created});

  final Article article;

  /// False when the article was already on the device (an earlier copy).
  final bool created;
}
