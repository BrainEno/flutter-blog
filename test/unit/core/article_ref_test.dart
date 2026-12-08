import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:flutter_test/flutter_test.dart';

/// The one answer to "which article is this" (ADR 0012's identity work).
///
/// Before it, a remote article was its slug, a device article was a
/// `local:`-prefixed id, and the reading history kept a bare `blog_id` -
/// three names for one question, none of which travelled together.
void main() {
  group('ArticleRef', () {
    test('the pair is the identity, and it never collides', () {
      final remote = ArticleRef(source: ContentSourceId.nowave, id: 'a-slug');
      final device = ArticleRef(source: ContentSourceId.local, id: 'a-slug');

      // The same id in two sources is two articles.
      expect(remote == device, isFalse);
      expect(remote.matches(device), isFalse);
      expect(remote.key, 'nowave:a-slug');
      expect(device.key, 'local:a-slug');
    });

    test('the key is reversible enough to be a storage key', () {
      final ref = ArticleRef(source: ContentSourceId.nowave, id: 'poetry-1a2b');
      expect(ref.key, contains(':'));
      expect(ref.key.split(':').last, ref.id);
    });

    test('equality is the logical identity, not the edition', () {
      final a = ArticleRef(
        source: ContentSourceId.nowave,
        id: 'x',
        serverId: 'uuid-1',
        revision: '7',
      );
      final b = ArticleRef(
        source: ContentSourceId.nowave,
        id: 'x',
        serverId: 'uuid-1',
        revision: '7',
      );
      // A newer edition of the same article is the same article.
      final c = a.copyWith(revision: '8');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, c);
      expect(a.hashCode, c.hashCode);
      // The edition is still available for a conditional write.
      expect(a.sameEdition(c), isFalse);
      expect(a.sameEdition(b), isTrue);
    });

    test('the write facets are preserved by copyWith', () {
      final a = ArticleRef(
        source: ContentSourceId.nowave,
        id: 'x',
        serverId: 'uuid-1',
        revision: '7',
      );

      final moved = a.copyWith(serverId: 'uuid-2', revision: '8');
      expect(moved.source, ContentSourceId.nowave);
      expect(moved.id, 'x');
      expect(moved.serverId, 'uuid-2');
      expect(moved.revision, '8');
    });
  });

  group('the entities answer with their own ref', () {
    test('a remote article is its public slug', () {
      final blog = Blog(
        id: 'poetry-1a2b',
        title: 'Poem',
        content: 'body',
        posterId: 'u1',
        imageUrl: '',
        tags: const [],
        updatedAt: DateTime.utc(2026),
      );

      expect(blog.ref.source, ContentSourceId.nowave);
      expect(blog.ref.id, 'poetry-1a2b');
      // The base entity cannot prove a server id or a revision.
      expect(blog.ref.serverId, isNull);
      expect(blog.ref.revision, isNull);
    });

    test('a device article is its local id, with its own revision', () {
      final article = LocalArticle(
        id: 'local:abc123',
        title: 'Note',
        body: 'text',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        revision: 3,
      );

      expect(article.ref.source, ContentSourceId.local);
      expect(article.ref.id, 'local:abc123');
      expect(article.ref.revision, '3');
      // There is no server here, so there is no server id.
      expect(article.ref.serverId, isNull);
    });
  });
}
