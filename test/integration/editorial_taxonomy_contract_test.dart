import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/features/blog/domain/entities/taxonomy_draft.dart';
import 'package:belog/features/blog/domain/repositories/featured_shelf_repository.dart';
import 'package:belog/features/blog/domain/repositories/taxonomy_admin_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_nowave_contract_server.dart';

void main() {
  late FakeNowaveContractServer server;

  setUp(() {
    server = FakeNowaveContractServer(editorUserIds: {'editor-1'});
    server.currentSessionUserId = 'editor-1';
    server.currentSessionGeneration = 1;
  });

  group('Featured shelf editorial contract (#454)', () {
    test(
      'curates, persists, and isolates featured shelf order per locale',
      () async {
        final a1 = server.seedArticle(
          slug: 'zh-one',
          posterId: 'author-1',
          title: '中文第一篇',
          locale: 'zh-CN',
        );
        final a2 = server.seedArticle(
          slug: 'zh-two',
          posterId: 'author-2',
          title: '中文第二篇',
          locale: 'zh-CN',
        );
        final en1 = server.seedArticle(
          slug: 'en-one',
          posterId: 'author-3',
          title: 'English Essay',
          locale: 'en',
        );

        const fence = NowaveSessionFence(userId: 'editor-1', generation: 1);
        final saveRes = await server.featuredShelfRepository.save(
          fence: fence,
          locale: 'zh-CN',
          articleIds: [a2.articleId, a1.articleId],
        );

        expect(saveRes.isRight(), isTrue);
        final result = saveRes.getRight().toNullable()!;
        expect(result.outcome, FeaturedShelfSave.stored);
        expect(result.storedIds, [a2.articleId, a1.articleId]);

        final zhLoaded = (await server.featuredShelfRepository.load(
          locale: 'zh-CN',
        )).getRight().toNullable()!;
        expect(zhLoaded.map((e) => e.slug), ['zh-two', 'zh-one']);

        final enLoaded = (await server.featuredShelfRepository.load(
          locale: 'en',
        )).getRight().toNullable()!;
        expect(enLoaded.map((e) => e.slug), [en1.slug]);
      },
    );

    test('returns refused (403) for non-editor accounts', () async {
      final a1 = server.seedArticle(
        slug: 'essay-1',
        posterId: 'author-1',
        title: 'Essay 1',
      );

      server.currentSessionUserId = 'reader-99';
      const readerFence = NowaveSessionFence(
        userId: 'reader-99',
        generation: 1,
      );

      final res = await server.featuredShelfRepository.save(
        fence: readerFence,
        locale: 'zh-CN',
        articleIds: [a1.articleId],
      );

      expect(res.isRight(), isTrue);
      expect(res.getRight().toNullable()!.outcome, FeaturedShelfSave.refused);
    });

    test(
      'returns unavailable (404/405) when deployment lacks shelf curation',
      () async {
        server.featuredShelfUnavailable = true;
        const fence = NowaveSessionFence(userId: 'editor-1', generation: 1);

        final res = await server.featuredShelfRepository.save(
          fence: fence,
          locale: 'zh-CN',
          articleIds: const [],
        );

        expect(res.isRight(), isTrue);
        expect(
          res.getRight().toNullable()!.outcome,
          FeaturedShelfSave.unavailable,
        );
      },
    );

    test(
      'rejects duplicate ids and over-capacity lists before touching state',
      () async {
        const fence = NowaveSessionFence(userId: 'editor-1', generation: 1);

        final dupRes = await server.featuredShelfRepository.save(
          fence: fence,
          locale: 'zh-CN',
          articleIds: const ['art-1', 'art-1'],
        );
        expect(dupRes.isLeft(), isTrue);
        expect(dupRes.getLeft().toNullable()!.code, 'featured.duplicate');

        final tooManyIds = List<String>.generate(
          AppLimits.featuredShelfCapacity + 1,
          (i) => 'art-$i',
        );
        final capRes = await server.featuredShelfRepository.save(
          fence: fence,
          locale: 'zh-CN',
          articleIds: tooManyIds,
        );
        expect(capRes.isLeft(), isTrue);
        expect(capRes.getLeft().toNullable()!.code, 'featured.tooMany');
      },
    );

    test('fails closed when session generation changed before write', () async {
      const staleFence = NowaveSessionFence(userId: 'editor-1', generation: 1);
      server.currentSessionGeneration = 2;

      final res = await server.featuredShelfRepository.save(
        fence: staleFence,
        locale: 'zh-CN',
        articleIds: const [],
      );

      expect(res.isLeft(), isTrue);
      expect(res.getLeft().toNullable()!.kind, FailureKind.auth);
    });
  });

  group('Taxonomy administration contract (#454)', () {
    test(
      'creates, lists, and deletes categories with idempotent notRemoved receipt',
      () async {
        const fence = NowaveSessionFence(userId: 'editor-1', generation: 1);

        final createRes = await server.taxonomyAdminRepository.create(
          fence: fence,
          draft: const TaxonomyDraft(
            name: 'Criticism',
            slug: 'criticism',
            description: 'Long-form literary criticism.',
          ),
        );
        expect(createRes.getRight().toNullable(), TaxonomyWrite.done);

        final listAfterCreate =
            (await server.taxonomyAdminRepository.catalogue())
                .getRight()
                .toNullable()!;
        expect(listAfterCreate, hasLength(1));
        expect(listAfterCreate.single.slug, 'criticism');

        final createdId = listAfterCreate.single.id;
        final firstRemove = await server.taxonomyAdminRepository.remove(
          fence: fence,
          id: createdId,
        );
        expect(firstRemove.getRight().toNullable(), TaxonomyWrite.done);

        // Second delete on the same id reports notRemoved (`deleted: false`).
        final secondRemove = await server.taxonomyAdminRepository.remove(
          fence: fence,
          id: createdId,
        );
        expect(secondRemove.getRight().toNullable(), TaxonomyWrite.notRemoved);
      },
    );

    test(
      'validates blank name, unreadable slug, and overlong description client-side',
      () async {
        const fence = NowaveSessionFence(userId: 'editor-1', generation: 1);

        final blankName = await server.taxonomyAdminRepository.create(
          fence: fence,
          draft: const TaxonomyDraft(name: '   ', slug: 'valid-slug'),
        );
        expect(blankName.getLeft().toNullable()!.code, 'taxonomy.nameBlank');

        final badSlug = await server.taxonomyAdminRepository.create(
          fence: fence,
          draft: const TaxonomyDraft(name: 'Valid', slug: '..'),
        );
        expect(badSlug.getLeft().toNullable()!.code, 'taxonomy.slugUnreadable');

        final longDesc = await server.taxonomyAdminRepository.create(
          fence: fence,
          draft: TaxonomyDraft(
            name: 'Valid',
            slug: 'valid',
            description: 'a' * (AppLimits.taxonomyDescriptionMaxLength + 1),
          ),
        );
        expect(
          longDesc.getLeft().toNullable()!.code,
          'taxonomy.descriptionTooLong',
        );
      },
    );

    test(
      'enforces editor role (403) and unavailable route (404/405)',
      () async {
        server.currentSessionUserId = 'reader-1';
        const readerFence = NowaveSessionFence(
          userId: 'reader-1',
          generation: 1,
        );

        final refused = await server.taxonomyAdminRepository.create(
          fence: readerFence,
          draft: const TaxonomyDraft(name: 'Poetry', slug: 'poetry'),
        );
        expect(refused.getRight().toNullable(), TaxonomyWrite.refused);

        server.currentSessionUserId = 'editor-1';
        server.taxonomyUnavailable = true;
        const editorFence = NowaveSessionFence(
          userId: 'editor-1',
          generation: 1,
        );

        final unavail = await server.taxonomyAdminRepository.create(
          fence: editorFence,
          draft: const TaxonomyDraft(name: 'Poetry', slug: 'poetry'),
        );
        expect(unavail.getRight().toNullable(), TaxonomyWrite.unavailable);
      },
    );
  });
}
