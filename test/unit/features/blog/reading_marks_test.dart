import 'dart:async';

import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/viewer/reading_marks.dart';
import 'package:flutter_test/flutter_test.dart';

/// The account audiences these tests file their rows under.
final _ann = ReadingAudience.account('ann');
final _bo = ReadingAudience.account('bo');

/// The backend these tests read from, and the workspace they can switch to.
///
/// The registry is what the marks follow: it says which source the app reads
/// from and what that source can do, and the rows are filed under the
/// namespace of the source that is active.
ContentSourceRegistry _launch({
  List<ContentSource> extra = const [],
  ContentSourceCapabilities? backend,
}) {
  final origin = Uri.parse('https://api.example.com');
  return ContentSourceRegistry(
    sources: [
      ContentSource(
        target: ContentSourceTarget.nowave(origin),
        capabilities: backend ?? ContentSourceCapabilities.nowave,
        origin: origin,
      ),
      ...extra,
    ],
    activeTarget: ContentSourceTarget.nowave(origin),
  );
}

/// The workspace these tests switch to.
ContentSource _workspace() => notionContentSource(dataSourceId: 'ds-1');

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
  Future<void> record({
    required ReadingAudience audience,
    required Blog blog,
  }) async {
    progress
        .putIfAbsent(audience.key, () => {})
        .putIfAbsent(blog.ref, () => null);
  }

  @override
  Future<List<ReadingHistoryEntry>> list({
    required ReadingAudience audience,
    int limit = 200,
  }) async {
    final wait = gate;
    if (wait != null) await wait.future;
    if (failList) throw StateError('disk');
    return [
      for (final MapEntry(:key, :value)
          in (progress[audience.key] ?? {}).entries)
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
    required ReadingAudience audience,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    final entries = this.progress[audience.key];
    final ref = _ref(blogId, source);
    if (entries != null && entries.containsKey(ref)) {
      entries[ref] = progress;
    }
  }

  @override
  Future<double?> progressOf({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async => progress[audience.key]?[_ref(blogId, source)];

  @override
  Future<void> remove({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    progress[audience.key]?.remove(_ref(blogId, source));
  }

  @override
  Future<void> clear({required ReadingAudience audience}) async {
    progress.remove(audience.key);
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
  late ContentSourceRegistry registry;
  ReadingMarks? started;
  late int notified;

  setUp(() {
    history = _History()
      ..progress['ann'] = {
        _ref('night-city'): 0.42,
        _ref('rain'): 0.99,
        _ref('opened'): null,
      }
      ..progress['bo'] = {_ref('harbour'): 0.6}
      // The device's own rows: the reads of a reader who is not signed in.
      ..progress[deviceAudienceKey] = {_ref('street'): 0.3};
    identity = DeviceIdentity();
    registry = _launch();
    notified = 0;
  });

  tearDown(() async {
    started?.dispose();
    started = null;
    identity.dispose();
  });

  void start() {
    marks = ReadingMarks(history, identity: identity, sources: registry)
      ..addListener(() => notified++);
    started = marks;
  }

  test("reads the signed-in reader's history once, and a guest reads the "
      "device's own", () async {
    start();
    await pumpEventQueue();
    // Nobody is signed in: the marks are the device's, not an account's.
    expect(marks.progressFor('street'), 0.3);
    expect(marks.progressFor('night-city'), isNull);

    identity.publish('ann');
    await pumpEventQueue();
    expect(marks.progressFor('night-city'), 0.42);
    expect(marks.progressFor('rain'), 0.99);
    // Opened but never measured: nothing to mark.
    expect(marks.progressFor('opened'), isNull);
    // The device's marks belong to the device: an account's reader does
    // not inherit them.
    expect(marks.progressFor('street'), isNull);
    expect(notified, greaterThan(0));
  });

  test('signing out returns the marks to the device\'s own', () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();
    expect(marks.progressFor('night-city'), 0.42);

    identity.publish(null);
    await pumpEventQueue();
    expect(marks.progressFor('night-city'), isNull);
    expect(marks.progressFor('street'), 0.3);
  });

  test(
    'a saved position moves the mark; the same percentage is silent',
    () async {
      identity.publish('ann');
      start();
      await pumpEventQueue();
      notified = 0;

      await marks.saveProgress(
        audience: _ann,
        blogId: 'night-city',
        progress: 0.5,
      );
      expect(marks.progressFor('night-city'), 0.5);
      expect(history.progress['ann']![_ref('night-city')], 0.5);
      expect(notified, 1);

      await marks.saveProgress(
        audience: _ann,
        blogId: 'night-city',
        progress: 0.501,
      );
      expect(marks.progressFor('night-city'), 0.501);
      expect(notified, 1, reason: 'still "50% read"');

      // Past the end mark every position reads "Finished".
      await marks.saveProgress(audience: _ann, blogId: 'rain', progress: 0.97);
      expect(notified, 1);
    },
  );

  test("another account's write never marks this reader's lists", () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();
    notified = 0;

    await marks.saveProgress(audience: _bo, blogId: 'harbour', progress: 0.9);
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
      audience: _ann,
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

    await marks.remove(audience: _ann, blogId: 'night-city');
    expect(marks.progressFor('night-city'), isNull);
    expect(marks.progressFor('rain'), 0.99);

    await marks.clear(audience: _ann);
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

    expect(await marks.progressOf(audience: _ann, blogId: 'night-city'), 0.42);
    expect(await marks.list(audience: _bo), hasLength(1));
    expect(await marks.hasUnattributedHistory(), isTrue);
    await marks.clearUnattributedHistory();
    expect(await marks.hasUnattributedHistory(), isFalse);
  });

  test('the history holds the two sources apart', () async {
    // A remote article and a device article with the same id are two rows,
    // and the marks are two. The store files them under the source as well
    // as the id, so a position in one does not answer for the other.
    //
    // ReadingMarks keeps only the active source's marks in memory: while
    // the backend is active, only its mark is loaded, and the device
    // library's mark for the same id stays apart.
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
      isNull,
    );
  });

  test('the same id in two sources is two marks', () async {
    identity.publish('ann');
    start();
    await pumpEventQueue();

    await marks.saveProgress(
      audience: _ann,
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

  group('the source decides whose rows exist', () {
    test('a source with no guest history leaves a guest unmarked', () async {
      // The source keeps a history - for an account - but not for a reader
      // who is not signed in. The device's rows exist on disk from an
      // earlier launch; the lists must not show them.
      registry = _launch(
        backend: const ContentSourceCapabilities(
          sessionRestoreAtBoot: true,
          remoteRoutes: true,
          readingHistory: true,
          // No guest history: a guest's read belongs nowhere.
          guestReadingHistory: false,
        ),
      );
      start();
      await pumpEventQueue();

      expect(marks.progressFor('street'), isNull);
      expect(notified, 0);
    });

    test('a source with no history leaves every list unmarked', () async {
      registry = _launch(
        backend: const ContentSourceCapabilities(
          sessionRestoreAtBoot: true,
          remoteRoutes: true,
        ),
      );
      identity.publish('ann');
      start();
      await pumpEventQueue();

      expect(marks.progressFor('night-city'), isNull);
      expect(notified, 0);
    });

    test('a signed-in reader is marked without guest history', () async {
      registry = _launch(
        backend: const ContentSourceCapabilities(
          sessionRestoreAtBoot: true,
          remoteRoutes: true,
          readingHistory: true,
        ),
      );
      identity.publish('ann');
      start();
      await pumpEventQueue();

      // The account's rows are the source's business; only the guest's are
      // in question.
      expect(marks.progressFor('night-city'), 0.42);
    });

    test('the marks follow the source the app reads from', () async {
      registry = _launch(extra: [_workspace()]);
      identity.publish('ann');
      start();
      await pumpEventQueue();
      expect(marks.progressFor('night-city'), 0.42);

      // The workspace becomes the source. The rows are filed under its
      // namespace now, so the backend's marks must not answer for it - and
      // the lists have to hear that the marks went away.
      registry.activate(ContentSourceTarget.notion('ds-1'));
      await pumpEventQueue();

      expect(marks.progressFor('night-city'), isNull);
      expect(notified, greaterThan(0));
    });

    test('a write for the source that is active marks it', () async {
      registry = _launch(extra: [_workspace()]);
      identity.publish('ann');
      start();
      await pumpEventQueue();

      registry.activate(ContentSourceTarget.notion('ds-1'));
      await pumpEventQueue();

      await marks.saveProgress(
        audience: _ann,
        blogId: 'night-city',
        progress: 0.8,
        source: ContentSourceId.notion,
      );
      expect(
        marks.progressFor('night-city', source: ContentSourceId.notion),
        0.8,
      );
      // The backend's article is not marked by the workspace's position: the
      // same id in two sources is two articles.
      expect(marks.progressFor('night-city'), isNull);
    });
  });
}
