import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/presentation/viewer/article_copy_draft.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:fpdart/fpdart.dart';
import 'package:flutter_test/flutter_test.dart';

/// Copying another source's article into the device library (ADR 0014).
///
/// The plan is the whole feature: five cases decide whether a copy can be made,
/// whether it may write, and whether it must keep its hands off the reader's own
/// text. Everything here is pure Dart on purpose - `buildLocalArticleCopyPlan` is
/// where the promise lives, so it is where the promise is tested. The store behind
/// it is exercised on a real file in
/// `test/unit/storage/article_provenance_store_test.dart`.
void main() {
  final now = DateTime.utc(2026, 5, 4, 12);
  final earlier = DateTime.utc(2026, 5, 1, 9);
  final sourceStamp = DateTime.utc(2026, 5, 3, 18);

  ArticleRef originRef(String id) =>
      ArticleRef(source: ContentSourceId.notion, id: id);

  ArticleCopyDraft draftOf({
    String id = 'page-1',
    String title = '工作区文章',
    String body = '正文一',
    String summary = '',
    List<String> tags = const [],
    DateTime? authoredAt,
    int placeholderCount = 0,
    bool hasCover = false,
    bool hasAuthor = false,
    int categoryCount = 0,
    bool hadStructuredBody = false,
  }) {
    return ArticleCopyDraft(
      origin: originRef(id),
      originNamespace: 'notion:ds-1',
      title: title,
      body: body,
      summary: summary,
      tags: tags,
      originUpdatedAt: sourceStamp,
      authoredAt: authoredAt,
      placeholderCount: placeholderCount,
      hasCover: hasCover,
      hasAuthor: hasAuthor,
      categoryCount: categoryCount,
      hadStructuredBody: hadStructuredBody,
    );
  }

  LocalArticle rowOf({
    String id = 'local:aaaa',
    String title = '工作区文章',
    String body = '正文一',
    String summary = '',
    List<String> tags = const [],
    String? folder,
    DateTime? authoredAt,
    int revision = 0,
  }) {
    return LocalArticle(
      id: id,
      title: title,
      body: body,
      summary: summary,
      tags: tags,
      folder: folder,
      createdAt: earlier,
      updatedAt: earlier,
      authoredAt: authoredAt,
      revision: revision,
    );
  }

  /// The record as of the copy: [earlier] is when it happened, so the stamp it
  /// carries is the source as it looked then. Tests that mean "nothing has moved
  /// upstream" pass `originUpdatedAt: sourceStamp` - the draft's own stamp.
  ArticleProvenance recordOf({
    String row = 'local:aaaa',
    String originId = 'page-1',
    int localRevision = 0,
    DateTime? copiedAt,
    DateTime? originUpdatedAt,
  }) {
    return ArticleProvenance(
      localArticleId: row,
      origin: originRef(originId),
      originNamespace: 'notion:ds-1',
      originTitle: '工作区文章',
      copiedAt: copiedAt ?? earlier,
      originUpdatedAt: originUpdatedAt ?? earlier,
      localRevision: localRevision,
    );
  }

  LocalArticleCopyPlan planFor({
    ArticleCopyDraft? draft,
    ArticleProvenance? provenance,
    LocalArticle? existing,
    String? folder,
  }) {
    return buildLocalArticleCopyPlan(
      draft: draft ?? draftOf(),
      provenance: provenance,
      existing: existing,
      now: now,
      newId: () => 'local:ffff',
      folder: folder,
    );
  }

  group('the plan', () {
    test('a first copy creates a row', () {
      final plan = planFor();

      expect(plan.kind, LocalArticleCopyKind.create);
      expect(plan.proposed?.id, 'local:ffff');
      expect(plan.existing, isNull);
      expect(plan.writesAnything, isTrue);
    });

    test('the row belongs to this device, not to the source', () {
      final plan = planFor();

      // The device's clock, because that is when this device came to hold it;
      // the source's `updatedAt` belongs to the record, not to the row.
      expect(plan.proposed?.createdAt, now);
      expect(plan.proposed?.updatedAt, now);
      expect(plan.proposed?.revision, 0);
      expect(plan.proposed?.folder, isNull);
    });

    test('the text comes across whole', () {
      final authored = DateTime.utc(2024, 3, 1);
      final plan = planFor(
        draft: draftOf(
          title: '标题',
          body: '正文二',
          summary: '摘要',
          tags: const ['散文', '2026'],
          authoredAt: authored,
        ),
      );

      expect(plan.proposed?.title, '标题');
      expect(plan.proposed?.body, '正文二');
      expect(plan.proposed?.summary, '摘要');
      expect(plan.proposed?.tags, ['散文', '2026']);
      expect(plan.proposed?.authoredAt, authored);
    });

    test('a source with no authoring date leaves authoredAt null', () {
      final plan = planFor(draft: draftOf());

      expect(plan.proposed?.authoredAt, isNull);
    });

    test('upstream authoring date change refreshes an unedited copy', () {
      final updatedDate = DateTime.utc(2024, 4, 10);
      final plan = planFor(
        draft: draftOf(authoredAt: updatedDate),
        provenance: recordOf(localRevision: 1),
        existing: rowOf(revision: 1, authoredAt: DateTime.utc(2024, 3, 1)),
      );

      expect(plan.kind, LocalArticleCopyKind.refresh);
      expect(plan.proposed?.authoredAt, updatedDate);
    });

    test('upstream authoring date change conflicts with an edited copy', () {
      final plan = planFor(
        draft: draftOf(authoredAt: DateTime.utc(2024, 4, 10)),
        provenance: recordOf(localRevision: 1),
        existing: rowOf(revision: 2, authoredAt: DateTime.utc(2024, 3, 1)),
      );

      expect(plan.kind, LocalArticleCopyKind.conflict);
      expect(plan.proposed, isNull);
    });

    test('Notion mapper -> articleCopyDraft preserves explicit Date only', () {
      const mapper = NotionArticleMapper();
      final source = notionContentSource(dataSourceId: 'ds-1');

      final withDate = mapper.map(
        page: <String, dynamic>{
          'id': 'page-with-date',
          'object': 'page',
          'last_edited_time': '2026-12-01T00:00:00.000Z',
          'properties': <String, dynamic>{
            'Name': {
              'id': 'title',
              'type': 'title',
              'title': [
                {'plain_text': '有日期的文章', 'href': null},
              ],
            },
            'Published': {
              'id': 'published',
              'type': 'date',
              'date': {'start': '2024-03-01', 'end': null},
            },
          },
        },
      )!;
      final draftWithDate = articleCopyDraft(
        blog: withDate.article,
        source: source,
      );
      final planWithDate = planFor(draft: draftWithDate);
      expect(planWithDate.proposed?.authoredAt, DateTime.utc(2024, 3, 1));

      final withoutDate = mapper.map(
        page: <String, dynamic>{
          'id': 'page-without-date',
          'object': 'page',
          'last_edited_time': '2026-12-01T00:00:00.000Z',
          'properties': <String, dynamic>{
            'Name': {
              'id': 'title',
              'type': 'title',
              'title': [
                {'plain_text': '没有日期的文章', 'href': null},
              ],
            },
          },
        },
      )!;
      final draftWithoutDate = articleCopyDraft(
        blog: withoutDate.article,
        source: source,
      );
      final planWithoutDate = planFor(draft: draftWithoutDate);
      expect(planWithoutDate.proposed?.authoredAt, isNull);
    });

    test('a copy that carries nothing away says so', () {
      final plan = planFor();

      expect(plan.losses, isEmpty);
      expect(plan.hasLosses, isFalse);
    });

    test('every gap between the two shapes is named', () {
      final plan = planFor(
        draft: draftOf(
          hasAuthor: true,
          hasCover: true,
          placeholderCount: 2,
          categoryCount: 3,
          hadStructuredBody: true,
        ),
      );

      expect(
        plan.losses,
        containsAll(<String>[
          LocalArticleCopyLossCodes.author,
          LocalArticleCopyLossCodes.cover,
          LocalArticleCopyLossCodes.placeholders,
          LocalArticleCopyLossCodes.categories,
          LocalArticleCopyLossCodes.structuredBody,
        ]),
      );
      expect(plan.placeholderCount, 2);
      expect(plan.categoryCount, 3);
    });

    test('an untouched copy of the same text writes nothing', () {
      final plan = planFor(provenance: recordOf(), existing: rowOf());

      expect(plan.kind, LocalArticleCopyKind.unchanged);
      expect(plan.proposed, isNull);
      expect(plan.writesAnything, isFalse);
    });

    test('the source moved and the copy did not: refresh', () {
      final plan = planFor(
        draft: draftOf(body: '上游改了'),
        provenance: recordOf(localRevision: 2),
        existing: rowOf(revision: 2),
      );

      expect(plan.kind, LocalArticleCopyKind.refresh);
      // The refresh keeps the reader's identity: same row, same birth date,
      // same folder - and the revision the write will be fenced against.
      expect(plan.proposed?.id, 'local:aaaa');
      expect(plan.proposed?.createdAt, earlier);
      expect(plan.proposed?.revision, 2);
      expect(plan.proposed?.body, '上游改了');
    });

    test('a folder given at the prompt beats the stored one', () {
      final kept = planFor(
        draft: draftOf(body: '新'),
        provenance: recordOf(),
        existing: rowOf(folder: 'essays'),
      );
      final moved = planFor(
        draft: draftOf(body: '新'),
        provenance: recordOf(),
        existing: rowOf(folder: 'essays'),
        folder: 'inbox',
      );

      expect(kept.proposed?.folder, 'essays');
      expect(moved.proposed?.folder, 'inbox');
    });

    test('tags count as text', () {
      final plan = planFor(
        draft: draftOf(tags: const ['新增']),
        provenance: recordOf(),
        existing: rowOf(),
      );

      expect(plan.kind, LocalArticleCopyKind.refresh);
    });

    test('an edited copy is never overwritten', () {
      final plan = planFor(
        draft: draftOf(body: '上游改了'),
        provenance: recordOf(localRevision: 2),
        // The row is on revision 4: someone saved here after the copy.
        existing: rowOf(revision: 4, body: '我改过的'),
      );

      expect(plan.kind, LocalArticleCopyKind.conflict);
      expect(plan.proposed, isNull);
      expect(plan.writesAnything, isFalse);
      expect(plan.existing?.body, '我改过的');
    });

    test('an edited copy with nothing new upstream stays as it is', () {
      final plan = planFor(
        provenance: recordOf(localRevision: 2, originUpdatedAt: sourceStamp),
        existing: rowOf(revision: 4, body: '我改过的'),
      );

      // Unchanged, not conflict: the source has not spoken since the copy, so
      // there is nothing to disagree about. Calling this a conflict would tell
      // the reader two sides moved when only one ever did.
      expect(plan.kind, LocalArticleCopyKind.unchanged);
      expect(plan.proposed, isNull);
      expect(plan.writesAnything, isFalse);
      expect(plan.existing?.body, '我改过的');
    });

    test('a record whose row is gone makes a new row', () {
      final plan = planFor(provenance: recordOf());

      expect(plan.kind, LocalArticleCopyKind.recreate);
      expect(plan.proposed?.id, 'local:ffff');
      expect(plan.provenance, isNotNull);
    });
  });

  group('the write', () {
    test('a create records where the row came from', () async {
      final repository = _FakeRepository();
      final provenance = _FakeProvenanceStore();
      final draft = draftOf();

      final report = await applyLocalArticleCopy(
        plan: planFor(draft: draft),
        repository: repository,
        provenance: provenance,
        draft: draft,
        now: now,
      );

      expect(report.kind, LocalArticleCopyKind.create);
      expect(repository.created, hasLength(1));
      expect(provenance.recorded, hasLength(1));
      expect(provenance.recorded.single.localArticleId, 'local:ffff');
      expect(provenance.recorded.single.originNamespace, 'notion:ds-1');
      // The revision the row actually landed with, so the next copy can tell an
      // edit from no edit. The fake bumps a create to 1.
      expect(provenance.recorded.single.localRevision, 1);
      expect(provenance.recorded.single.copiedAt, now);
      expect(provenance.recorded.single.originUpdatedAt, sourceStamp);
    });

    test('a refused create records nothing', () async {
      final repository = _FakeRepository(refuseCreateWith: 'local.conflict');
      final provenance = _FakeProvenanceStore();
      final draft = draftOf();

      final report = await applyLocalArticleCopy(
        plan: planFor(draft: draft),
        repository: repository,
        provenance: provenance,
        draft: draft,
        now: now,
      );

      // A record for a row that was not written would tell the next copy it had
      // already happened.
      expect(provenance.recorded, isEmpty);
      expect(report.failureCode, 'local.conflict');
      expect(report.articleId, isNull);
    });

    test('a refresh commits against the revision the preview saw', () async {
      final repository = _FakeRepository();
      final provenance = _FakeProvenanceStore();
      final draft = draftOf(body: '上游改了');
      final plan = planFor(
        draft: draft,
        provenance: recordOf(localRevision: 2, copiedAt: earlier),
        existing: rowOf(revision: 2),
      );

      await applyLocalArticleCopy(
        plan: plan,
        repository: repository,
        provenance: provenance,
        draft: draft,
        now: now,
      );

      expect(repository.committed, hasLength(1));
      expect(repository.commitFences.single, 2);
      // Only buffers older than the original copy are absorbed: unsaved text
      // typed after it is newer than anything this refresh knows about.
      expect(repository.absorbed.single, earlier);
      expect(provenance.recorded.single.copiedAt, earlier);
    });

    test('a refresh that lost the race says so and keeps its record', () async {
      final repository = _FakeRepository(refuseCommitWith: 'local.conflict');
      final provenance = _FakeProvenanceStore();
      final draft = draftOf(body: '上游改了');
      final plan = planFor(
        draft: draft,
        provenance: recordOf(localRevision: 2),
        existing: rowOf(revision: 2),
      );

      final report = await applyLocalArticleCopy(
        plan: plan,
        repository: repository,
        provenance: provenance,
        draft: draft,
        now: now,
      );

      expect(report.failureCode, 'local.conflict');
      expect(report.articleId, 'local:aaaa');
      expect(provenance.recorded, isEmpty);
    });

    test('a conflict writes nothing and says why', () async {
      final repository = _FakeRepository();
      final provenance = _FakeProvenanceStore();
      final draft = draftOf(body: '上游改了');
      final plan = planFor(
        draft: draft,
        provenance: recordOf(localRevision: 2),
        existing: rowOf(revision: 4, body: '我改过的'),
      );

      final report = await applyLocalArticleCopy(
        plan: plan,
        repository: repository,
        provenance: provenance,
        draft: draft,
        now: now,
      );

      expect(repository.created, isEmpty);
      expect(repository.committed, isEmpty);
      expect(provenance.recorded, isEmpty);
      expect(report.kind, LocalArticleCopyKind.conflict);
      expect(
        report.refusalCode,
        LocalArticleCopyRefusalCodes.conflict,
        reason: '屏幕要能说出「是你改过」而不是「复制失败」',
      );
      expect(report.articleId, 'local:aaaa');
    });

    test('an unchanged copy touches neither table', () async {
      final repository = _FakeRepository();
      final provenance = _FakeProvenanceStore();
      final draft = draftOf();
      final plan = planFor(
        draft: draft,
        provenance: recordOf(),
        existing: rowOf(),
      );

      final report = await applyLocalArticleCopy(
        plan: plan,
        repository: repository,
        provenance: provenance,
        draft: draft,
        now: now,
      );

      expect(repository.calls, isEmpty);
      expect(report.wrote, isFalse);
      expect(report.refusalCode, isNull);
    });
  });
}

class _FakeRepository implements LocalArticleRepository {
  _FakeRepository({this.refuseCreateWith, this.refuseCommitWith});

  final String? refuseCreateWith;
  final String? refuseCommitWith;

  final created = <LocalArticle>[];
  final committed = <LocalArticle>[];
  final commitFences = <int>[];
  final absorbed = <DateTime?>[];
  final calls = <String>[];

  int _nextRevision = 1;

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async {
    calls.add('create');
    created.add(article);
    if (refuseCreateWith != null) {
      return Left(Failure('冲突', code: refuseCreateWith));
    }
    return Right(article.copyWith(revision: _nextRevision++));
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    calls.add('commit');
    committed.add(article);
    commitFences.add(expectedRevision);
    absorbed.add(absorbsAutosaveSavedAtOrBefore);
    if (refuseCommitWith != null) {
      return Left(Failure('冲突', code: refuseCommitWith));
    }
    return Right(article.copyWith(revision: expectedRevision + 1));
  }

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) async {
    calls.add('list');
    return Right(const []);
  }

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) async {
    calls.add('get:$id');
    return Right(null);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async =>
      Right(null);

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) async =>
      Right(null);

  @override
  Future<Either<Failure, void>> delete(String id) async {
    calls.add('delete:$id');
    return Right(null);
  }
}

class _FakeProvenanceStore implements ArticleProvenanceStore {
  final recorded = <ArticleProvenance>[];
  ArticleProvenance? found;

  @override
  Future<ArticleProvenance?> copyRecordOf({
    required ArticleRef origin,
    required String originNamespace,
  }) async => found;

  @override
  Future<ArticleProvenance?> copyRecordOfLocalArticle(
    String localArticleId,
  ) async => found?.localArticleId == localArticleId ? found : null;

  @override
  Future<void> record(ArticleProvenance provenance) async {
    recorded.add(provenance);
    found = provenance;
  }
}
