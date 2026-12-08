import 'dart:async';

import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/viewer/reading_marks.dart';
import 'package:flutter_test/flutter_test.dart';

/// One article's identity, as the store files it.
///
/// The source is part of the key: a device article and a remote article may
/// carry the same string, and one reader's position in the first says nothing
/// about the second (ADR 0003's identity rule).
ArticleRef _ref(String id, [ContentSourceId source = ContentSourceId.nowave]) =>
    ArticleRef(source: source, id: id);

/// A history in memory, per account, that can hold back its next `list`.
class _History implements ReadingHistoryStore, UnattributedHistoryMaintenance {
  final progress = <String, Map<ArticleRef, double?>>{};
  Completer<void>? gate;
  bool failList = false;
  bool unattributed = true;

  @override
  Future<void> record({required String userId, required Blog blog}) async {
    progress.putIfAbsent(userId, () => {}).putIfAbsent(blog.ref, () => null);
  }

  @override
  Future<List<ReadingHistoryEntry>> list({
    required String userId,
    int limit = 200,
  }) async {
    final wait = gate;
    if (wait != null) await wait.future;
    if (failList) throw StateError('disk');
    return [
      for (final MapEntry(:key, :value) in (progress[userId] ?? {}).entries)
        ReadingHistoryEntry(
          source: key.source,
          blogId: key.id,
          title: key.id,
          posterName: '',
          imageUrl: '',
          readAt: DateTime.utc(2025),
          progress: value,
        ),
    ];
  }

  @override
  Future<void> saveProgress({
    required String userId,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    final entries = this.progress[userId];
    final ref = _ref(blogId, source);
    if (entries != null && entries.containsKey(ref)) {
      entries[ref] = progress;
    }
  }

  @override
  Future<double?> progressOf({
    required String userId,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async => progress[userId]?[_ref(blogId, source)];

  @override
  Future<void> remove({
    required String userId,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    progress[userId]?.remove(_ref(blogId, source));
  }

  @override
  Future<void> clear({required String userId}) async {
    progress.remove(userId);
  }

  @override
  Future<bool> hasUnattributedHistory() async => unattributed;

  @override
  Future<void> clearUnattributedHistory() async {
    unattributed = false;
  }
}

void main() {
  late _History history;
  late DeviceIdentity identity;
  late ReadingMarks marks;
  ReadingMarks? started;
  late int notified;

  setUp(() {
    history = _History()
      ..progress['ann'] = {
        _ref('night-city'): 0.42,
        _ref('rain'): 0.99,
        _ref('opened'): null,
      }
      ..progress['bo'] = {_ref('harbour'): 0.6};
    identity = DeviceIdentity();
    notified = 0;
  });

  tearDown(() async {
    started?.dispose();
    started = null;
    identity.dispose();
  });

  void start() {
    marks = ReadingMarks(history, identity: identity)
      ..addListener(() => notified++);
    started = marks;
  }

  test(
    "reads the signed-in reader's history once, and a guest has none",
    () async {
      start();
      await pumpEventQueue();
      expect(marks.progressFor('night-city'), isNull);

      identity.publish('ann');
      await pumpEventQueue();
      expect(marks.progressFor('night-city'), 0.42);
      expect(marks.progressFor('rain'), 0.99);
      // Opened but never measured: nothing to mark.
      expect(marks.progressFor('opened'), isNull);
      expect(notified, 1);
    },
  );

  test(
    'a saved position moves the mark; the same percentage is silent',
    () async {
      identity.publish('ann');
      start();
      await pumpEventQueue();
      notified = 0;

      await marks.saveProgress(
        userId: 'ann',
        blogId: 'night-city',
        progress: 0.5,
      );
      expect(marks.progressFor('night-city'), 0.5);
      expect(history.progress['ann']![_ref('night-city')], 0.5);
      expect(notified, 1);

      await marks.saveProgress(
        userId: 'ann',
        blogId: 'night-city',
        progress: 0.501,
      );
      expect(marks.progressFor('night-city'), 0.501);
      expect(notified, 1, reason: 'still "50% read"');

      // Past the end mark every position reads "Finished".
      await marks.saveProgress(userId: 'ann', blogId: 'rain', progress: 0.97);
      expect(notified, 1);
    },
  );

  test("another account's write never marks this reader's lists", () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();
    notified = 0;

    await marks.saveProgress(userId: 'bo', blogId: 'harbour', progress: 0.9);
    expect(marks.progressFor('harbour'), isNull);
    expect(notified, 0);
  });

  test(
    'switching accounts drops the marks at once and reads the new ones',
    () async {
      identity.publish('ann');
      start();
      await pumpEventQueue();

      history.gate = Completer<void>();
      identity.publish('bo');
      await pumpEventQueue();
      expect(marks.progressFor('night-city'), isNull);
      expect(marks.progressFor('harbour'), isNull);

      history.gate!.complete();
      history.gate = null;
      await pumpEventQueue();
      expect(marks.progressFor('harbour'), 0.6);

      identity.publish(null);
      await pumpEventQueue();
      expect(marks.progressFor('harbour'), isNull);
    },
  );

  test('a slow read for the previous account is thrown away', () async {
    history.gate = Completer<void>();
    identity.publish('ann');
    start();
    await pumpEventQueue();

    identity.publish('bo');
    final gate = history.gate!;
    history.gate = null;
    await pumpEventQueue();
    gate.complete();
    await pumpEventQueue();

    expect(marks.progressFor('night-city'), isNull);
    expect(marks.progressFor('harbour'), 0.6);
  });

  test('a profile update for the same reader keeps the marks', () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();
    notified = 0;

    identity.publish('ann');
    await pumpEventQueue();
    expect(marks.progressFor('night-city'), 0.42);
    expect(notified, 0);
  });

  test('a position saved while the history loads is not overwritten', () async {
    history.gate = Completer<void>();
    identity.publish('ann');
    start();
    await pumpEventQueue();

    await marks.saveProgress(
      userId: 'ann',
      blogId: 'night-city',
      progress: 0.7,
    );
    history.gate!.complete();
    await pumpEventQueue();

    expect(marks.progressFor('night-city'), 0.7);
  });

  test('removing an entry or clearing the history removes the marks', () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();

    await marks.remove(userId: 'ann', blogId: 'night-city');
    expect(marks.progressFor('night-city'), isNull);
    expect(marks.progressFor('rain'), 0.99);

    await marks.clear(userId: 'ann');
    expect(marks.progressFor('rain'), isNull);
    expect(history.progress['ann'], isNull);
  });

  test('a history that cannot be read leaves the lists unmarked', () async {
    history.failList = true;
    identity.publish('ann');
    start();
    await pumpEventQueue();

    expect(marks.progressFor('night-city'), isNull);
    expect(notified, 0);
  });

  test('reads and pre-account maintenance pass straight through', () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();

    expect(await marks.progressOf(userId: 'ann', blogId: 'night-city'), 0.42);
    expect(await marks.list(userId: 'bo'), hasLength(1));
    expect(await marks.hasUnattributedHistory(), isTrue);
    await marks.clearUnattributedHistory();
    expect(await marks.hasUnattributedHistory(), isFalse);
  });

  test('the history holds the two sources apart', () async {
    // A remote article and a device article with the same id are two rows,
    // and the marks are two. The store files them under the source as well
    // as the id, so a position in one does not answer for the other.
    history.progress['ann'] = {
      _ref('shared-id'): 0.5,
      _ref('shared-id', ContentSourceId.local): 0.25,
    };
    identity.publish('ann');
    start();
    await pumpEventQueue();

    expect(marks.progressFor('shared-id'), 0.5);
    expect(
      marks.progressFor('shared-id', source: ContentSourceId.local),
      0.25,
    );
  });

  test('the same id in two sources is two marks', () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();

    await marks.saveProgress(
      userId: 'ann',
      blogId: 'shared-id',
      progress: 0.5,
      source: ContentSourceId.nowave,
    );

    // The device library's article with the same id is a different article,
    // so the remote mark must not answer for it.
    expect(marks.progressFor('shared-id'), 0.5);
    expect(
      marks.progressFor('shared-id', source: ContentSourceId.local),
      isNull,
    );
  });

  test('the stages a position stands for', () {
    expect(ReadingProgress.stageOf(null), ReadingStage.unstarted);
    expect(ReadingProgress.stageOf(0.04), ReadingStage.unstarted);
    expect(ReadingProgress.stageOf(0.05), ReadingStage.partway);
    expect(ReadingProgress.stageOf(0.94), ReadingStage.partway);
    expect(ReadingProgress.stageOf(0.95), ReadingStage.finished);
    expect(ReadingProgress.stageOf(1), ReadingStage.finished);
  });
}
