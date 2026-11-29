import 'package:belog/core/error/failures.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

/// The source manager: switching, persistence and isolation.
///
/// The acceptance criteria that live here are A (the device works with no
/// account), and the "one source's failure is its own" rule: a source that
/// throws, is unconfigured, or needs authorization must not stop the others
/// from reporting or make [select] fail.
void main() {
  late AppDatabase database;

  setUp(() => database = AppDatabase(NativeDatabase.memory()));
  tearDown(() => database.close());

  ArticleSourceManager build({
    ArticleSource? nowave,
    ArticleSource? notion,
    ArticleSourceId defaultSource = ArticleSourceId.local,
  }) {
    final local = _FakeSource(ArticleSourceId.local);
    return ArticleSourceManager(
      database: database,
      defaultSource: defaultSource,
      sources: {
        ArticleSourceId.local: local,
        // Null-aware map elements: the lint (`use_null_aware_elements`)
        // prefers `?value` to an `if (x != null)` entry, and so does the
        // analyzer gate.
        ArticleSourceId.nowave: ?nowave,
        ArticleSourceId.notion: ?notion,
      },
    );
  }

  test('starts on the device and lists the sources in display order', () async {
    final manager = build(nowave: _FakeSource(ArticleSourceId.nowave));
    await manager.restore();
    expect(manager.activeId, ArticleSourceId.local);
    expect(manager.available, [ArticleSourceId.local, ArticleSourceId.nowave]);
  });

  test('a choice is written and restored by a new manager', () async {
    final first = build(nowave: _FakeSource(ArticleSourceId.nowave));
    await first.restore();
    final switched = await first.select(ArticleSourceId.nowave);
    expect(switched.isRight(), isTrue);
    expect(first.activeId, ArticleSourceId.nowave);

    final second = build(nowave: _FakeSource(ArticleSourceId.nowave));
    await second.restore();
    expect(second.activeId, ArticleSourceId.nowave);
  });

  test(
    'selecting a source this build lacks fails without changing state',
    () async {
      final manager = build();
      await manager.restore();
      final result = await manager.select(ArticleSourceId.notion);
      expect(result.isLeft(), isTrue);
      expect(result.getLeft().toNullable()?.code, 'source.unavailable');
      expect(manager.activeId, ArticleSourceId.local);
    },
  );

  test(
    'a remembered source this build lacks falls back to the device',
    () async {
      await database.writeContentSourceChoice('notion');
      final manager = build();
      await manager.restore();
      expect(manager.activeId, ArticleSourceId.local);
    },
  );

  test('a corrupt preference falls back instead of throwing', () async {
    await database.writeContentSourceChoice('something-else');
    final manager = build();
    await manager.restore();
    expect(manager.activeId, ArticleSourceId.local);
  });

  test(
    'a source that throws reports itself unavailable, not the app',
    () async {
      final manager = build(
        nowave: _ThrowingSource(ArticleSourceId.nowave),
        notion: _FakeSource(ArticleSourceId.notion),
      );
      final statuses = await manager.statuses();
      expect(statuses, hasLength(3));
      final nowave = statuses.firstWhere(
        (status) => status.source == ArticleSourceId.nowave,
      );
      expect(nowave.availability, ArticleSourceAvailability.unavailable);
      final notion = statuses.firstWhere(
        (status) => status.source == ArticleSourceId.notion,
      );
      expect(notion.availability, ArticleSourceAvailability.ready);
    },
  );

  test(
    'switching to the device makes no request to any remote source',
    () async {
      final nowave = _CountingSource(ArticleSourceId.nowave);
      final manager = ArticleSourceManager(
        database: database,
        sources: {
          ArticleSourceId.local: _FakeSource(ArticleSourceId.local),
          ArticleSourceId.nowave: nowave,
        },
      );
      await manager.restore();
      await manager.select(ArticleSourceId.local);
      // A source switch is a preference write: it must not probe credentials or
      // the network (acceptance criterion: no token refresh entering Local).
      expect(nowave.calls, 0);
    },
  );

  test('ensureRestored runs once and never resets a fresh choice', () async {
    final manager = build(nowave: _FakeSource(ArticleSourceId.nowave));
    await manager.ensureRestored();
    await manager.select(ArticleSourceId.nowave);
    await manager.ensureRestored();
    expect(manager.activeId, ArticleSourceId.nowave);
  });

  test(
    'an unknown default source is ignored in favour of the device',
    () async {
      final manager = build(defaultSource: ArticleSourceId.notion);
      await manager.restore();
      expect(manager.activeId, ArticleSourceId.local);
    },
  );
}

class _FakeSource implements ArticleSource {
  _FakeSource(this.id);

  @override
  final ArticleSourceId id;

  @override
  ArticleSourceCapabilities get capabilities => id == ArticleSourceId.local
      ? ArticleSourceCapabilities.local
      : ArticleSourceCapabilities.nowave;

  @override
  Future<ArticleSourceStatus> status() async => ArticleSourceStatus(
    source: id,
    availability: ArticleSourceAvailability.ready,
    capabilities: capabilities,
  );

  @override
  Future<Either<Failure, ArticlePage>> list(ArticleQuery query) async =>
      right(const ArticlePage(items: [], isComplete: true));

  @override
  Future<Either<Failure, Article>> get(ArticleRef ref) async =>
      left(Failure.unknown());

  @override
  Future<Either<Failure, Article>> create(ArticleDraft draft) async =>
      left(Failure.unknown());

  @override
  Future<Either<Failure, Article>> update(ArticleUpdate update) async =>
      left(Failure.unknown());

  @override
  Future<Either<Failure, bool>> delete(ArticleRef ref) async =>
      left(Failure.unknown());

  @override
  Future<Either<Failure, Article>> refresh(ArticleRef ref) async =>
      left(Failure.unknown());
}

class _ThrowingSource extends _FakeSource {
  _ThrowingSource(super.id);

  @override
  Future<ArticleSourceStatus> status() async => throw StateError('boom');
}

class _CountingSource extends _FakeSource {
  _CountingSource(super.id);

  int calls = 0;

  @override
  Future<ArticleSourceStatus> status() async {
    calls += 1;
    return super.status();
  }
}
