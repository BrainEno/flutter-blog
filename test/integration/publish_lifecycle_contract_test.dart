import 'dart:io';
import 'dart:typed_data';

import 'package:belog/core/common/entities/image_upload.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/datasources/sqlite_publish_queue_store.dart';
import 'package:belog/features/blog/data/publish/publish_queue_runner.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/entities/publish_queue_entry.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_nowave_contract_server.dart';

class _MutableConnectionChecker implements ConnectionChecker {
  _MutableConnectionChecker({this.connected = true});

  bool connected;

  @override
  Future<bool> get isConnected async => connected;
}

class _MutableSessionIdentity implements NowaveSessionIdentity {
  _MutableSessionIdentity({
    required FakeNowaveContractServer server,
    String? userId,
    int generation = 1,
  }) : _server = server,
       _activeUserId = userId,
       _sessionGeneration = generation {
    _syncServer();
  }

  final FakeNowaveContractServer _server;
  String? _activeUserId;
  int _sessionGeneration;

  @override
  String? get activeUserId => _activeUserId;

  @override
  String? accessToken = 'contract-test-token';

  @override
  int get sessionGeneration => _sessionGeneration;

  @override
  Stream<void> get identityChanges => const Stream<void>.empty();

  void switchTo(String? userId, {bool bumpGeneration = true}) {
    _activeUserId = userId;
    if (bumpGeneration) {
      _sessionGeneration++;
    }
    _syncServer();
  }

  void _syncServer() {
    _server.currentSessionUserId = _activeUserId;
    _server.currentSessionGeneration = _sessionGeneration;
  }
}

void main() {
  late AppDatabase db;
  late Directory coversDir;
  late FakeNowaveContractServer server;
  late SqlitePublishQueueStore store;
  late _MutableConnectionChecker connection;
  late _MutableSessionIdentity identity;
  late PublishQueueRunner runner;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    coversDir = await Directory.systemTemp.createTemp('nowave-contract-pub-');
    server = FakeNowaveContractServer();
    store = SqlitePublishQueueStore(
      db,
      namespace: server.origin,
      directory: coversDir,
    );
    connection = _MutableConnectionChecker(connected: true);
    identity = _MutableSessionIdentity(server: server, userId: 'alice');
    runner = PublishQueueRunner(
      store: store,
      repository: server.blogRepository,
      identity: identity,
      connectionChecker: connection,
    );
  });

  tearDown(() async {
    await db.close();
    if (coversDir.existsSync()) {
      await coversDir.delete(recursive: true);
    }
  });

  group('Publish lifecycle contract (#364)', () {
    test(
      'response drop after server commit replays via Idempotency-Key with zero duplicates',
      () async {
        final queued = await store.enqueue(
          idempotencyKey: 'idem-key-1',
          userId: 'alice',
          title: 'Post-Harbor Essay',
          content: 'Long literary draft body.',
          tags: const ['essay', 'harbor'],
        );

        // Simulate response dropped after server has committed the article.
        server.dropNextCreateResponse = true;
        final firstSent = await runner.drain();
        expect(firstSent, 0);
        expect(server.articlesBySlug, hasLength(1));

        // Queue retains the entry for retry with the exact same idempotencyKey.
        final afterDrop = await store.entries(userId: 'alice');
        expect(afterDrop, hasLength(1));
        expect(afterDrop.first.id, queued.id);
        expect(afterDrop.first.idempotencyKey, queued.idempotencyKey);
        expect(afterDrop.first.attempts, 1);

        // Trigger immediate manual retry and drain again.
        await store.retry(queued.id);
        final secondSent = await runner.drain();
        expect(secondSent, 1);

        // Server received the same idempotency key twice and kept exactly 1 row.
        expect(server.createArticleCallCount, 2);
        expect(server.observedIdempotencyKeys, [
          queued.idempotencyKey,
          queued.idempotencyKey,
        ]);
        expect(server.articlesBySlug, hasLength(1));
        expect(await store.entries(userId: 'alice'), isEmpty);
      },
    );

    test(
      'persists uploaded cover URL across response drop and crash recovery with zero orphan media',
      () async {
        final coverBytes = Uint8List.fromList([
          0x89,
          0x50,
          0x4E,
          0x47,
          1,
          2,
          3,
        ]);
        final queued = await store.enqueue(
          idempotencyKey: 'idem-key-2',
          userId: 'alice',
          title: 'Illustrated Essay',
          content: 'Body with cover image.',
          tags: const ['visual'],
          cover: ImageUpload(bytes: coverBytes, mimeType: 'image/png'),
        );

        server.dropNextCreateResponse = true;
        expect(await runner.drain(), 0);

        // Cover was uploaded once and its URL is durably recorded on the queue row.
        expect(server.coverUploadCallCount, 1);
        expect(server.uploadedCovers, hasLength(1));
        final persisted = (await store.entries(userId: 'alice')).single;
        expect(persisted.coverUrl, server.uploadedCovers.single.url);

        // Simulate app restart / interrupted recovery before retry.
        await store.recoverInterrupted();
        await store.retry(queued.id);

        expect(await runner.drain(), 1);

        // Second attempt reused the persisted coverUrl: still only 1 upload, 0 orphans.
        expect(server.coverUploadCallCount, 1);
        expect(server.uploadedCovers, hasLength(1));
        expect(server.orphanCoverUrls, isEmpty);
        expect(
          server.articlesBySlug.values.single.coverUrl,
          server.uploadedCovers.single.url,
        );
      },
    );

    test(
      'enforces strict multi-account and multi-origin queue isolation',
      () async {
        await store.enqueue(
          idempotencyKey: 'idem-key-3',
          userId: 'alice',
          title: 'Alice Private Essay',
          content: 'Alice body',
          tags: const ['alice'],
        );

        // Another origin sharing the same SQLite DB must never see Alice's queue.
        final otherOriginStore = SqlitePublishQueueStore(
          db,
          namespace: 'https://other-origin.invalid',
          directory: coversDir,
        );
        expect(await otherOriginStore.entries(userId: 'alice'), isEmpty);

        // Switching to Bob must leave Alice's queued entry untouched.
        identity.switchTo('bob');
        expect(await runner.drain(), 0);
        expect(server.articlesBySlug, isEmpty);
        expect(await store.entries(userId: 'alice'), hasLength(1));

        // Switching back to Alice drains her queue cleanly.
        identity.switchTo('alice');
        expect(await runner.drain(), 1);
        expect(server.articlesBySlug, hasLength(1));
        expect(server.articlesBySlug.values.single.posterId, 'alice');
      },
    );

    test(
      'preserves categoryIds, summary, and draft publish flag across SQLite round-trip',
      () async {
        await store.enqueue(
          idempotencyKey: 'idem-key-4',
          userId: 'alice',
          title: 'Unpublished Draft',
          content: 'Work in progress.',
          tags: const ['draft'],
          categoryIds: const ['cat-1', 'cat-2'],
          summary: 'Concise editorial summary.',
          publish: false,
        );

        expect(await runner.drain(), 1);
        final saved = server.articlesBySlug.values.single;
        expect(saved.published, isFalse);
        expect(saved.categoryIds, ['cat-1', 'cat-2']);
        expect(saved.summary, 'Concise editorial summary.');
      },
    );

    test(
      'rejects stale expectedRevision edits with 409 conflict without clobbering server text',
      () async {
        server.seedArticle(
          slug: 'harbor-notes',
          posterId: 'alice',
          title: 'Server Newer Title',
          content: 'Server revision 5 content',
          revision: 5,
        );

        await store.enqueue(
          idempotencyKey: 'idem-key-5',
          userId: 'alice',
          kind: PublishQueueKind.edit,
          targetId: 'harbor-notes',
          expectedRevision: ArticleRevision.parse('3'),
          title: 'Stale Client Title',
          content: 'Stale client body',
          tags: const ['notes'],
        );

        expect(await runner.drain(), 0);

        // Server content remains intact at revision 5.
        final remote = server.articlesBySlug['harbor-notes']!;
        expect(remote.revision, 5);
        expect(remote.title, 'Server Newer Title');

        // Queue entry is marked failed awaiting author conflict resolution.
        final remaining = await store.entries(userId: 'alice');
        expect(remaining, hasLength(1));
        expect(remaining.first.status, PublishQueueStatus.failed);
      },
    );

    test(
      'succeeds on edit when expectedRevision matches server revision',
      () async {
        server.seedArticle(
          slug: 'harbor-notes',
          posterId: 'alice',
          title: 'Original Title',
          content: 'Rev 2 body',
          revision: 2,
        );

        await store.enqueue(
          idempotencyKey: 'idem-key-6',
          userId: 'alice',
          kind: PublishQueueKind.edit,
          targetId: 'harbor-notes',
          expectedRevision: ArticleRevision.parse('2'),
          title: 'Revised Title',
          content: 'Rev 3 body',
          tags: const ['notes', 'revised'],
        );

        expect(await runner.drain(), 1);
        final remote = server.articlesBySlug['harbor-notes']!;
        expect(remote.revision, 3);
        expect(remote.title, 'Revised Title');
        expect(remote.content, 'Rev 3 body');
      },
    );

    test(
      'halts immediately on client validation error without spending retry budget',
      () async {
        await store.enqueue(
          idempotencyKey: 'idem-key-7',
          userId: 'alice',
          title: 'Rejected Article',
          content: 'Body',
          tags: const [],
        );

        server.failNextCreateWithValidation = true;
        expect(await runner.drain(), 0);

        final remaining = await store.entries(userId: 'alice');
        expect(remaining, hasLength(1));
        expect(remaining.first.status, PublishQueueStatus.failed);
        expect(remaining.first.lastErrorCode, 'client.validation');
      },
    );

    test(
      'pauses cleanly while offline and drains once connectivity returns',
      () async {
        await store.enqueue(
          idempotencyKey: 'idem-key-8',
          userId: 'alice',
          title: 'Offline Draft',
          content: 'Written on the train.',
          tags: const ['travel'],
        );

        connection.connected = false;
        expect(await runner.drain(), 0);
        expect(server.createArticleCallCount, 0);

        final queued = await store.entries(userId: 'alice');
        expect(queued, hasLength(1));
        expect(queued.first.attempts, 0);

        connection.connected = true;
        expect(await runner.drain(), 1);
        expect(server.articlesBySlug, hasLength(1));
      },
    );
  });
}
