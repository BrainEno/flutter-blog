import 'package:belog/features/blog/domain/entities/article_source.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:belog/features/blog/domain/mappers/local_article_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

/// The one-way view that lets the shared article rendering show a local row -
/// and nothing more.
void main() {
  final article = LocalArticle(
    id: LocalArticleId.generate(),
    title: '山中的三日',
    content: '第一天在赶路。\n\n## 山路',
    tags: const ['游记', '山'],
    createdAt: DateTime.utc(2026, 1, 1, 9),
    updatedAt: DateTime.utc(2026, 1, 1, 11),
    revision: 3,
  );

  test('the fields the reader shows carry over unchanged', () {
    final blog = localArticleToBlog(article);

    expect(blog.id, article.id.value);
    expect(blog.title, '山中的三日');
    expect(blog.content, article.content);
    expect(blog.tags, ['游记', '山']);
    expect(blog.updatedAt, DateTime.utc(2026, 1, 1, 11));
    expect(blog.isDraft, isTrue);
    expect(blog.summary, isEmpty);
  });

  test('a mapped local article can never authorize a no-wave write', () {
    final blog = localArticleToBlog(article);

    // These two are what an edit is conditioned on. Null means "no server row
    // is behind this", so a mapped local article cannot be aimed at the
    // backend even by a caller that forgot where it came from.
    expect(blog.authoringArticleId, isNull);
    expect(blog.authoringRevision, isNull);
    expect(blog.document, isNull);
  });

  test('the body stays editable in the shared markdown dialect', () {
    final body = localArticleToBlog(article).editableBody;

    expect(body, isNotNull, reason: '纯 Markdown 正文应当可以继续在编辑器里改');
    expect(body!.markdown, article.content);
    expect(body.coverUrl, isEmpty);
  });

  test('the source is named, not inferred', () {
    expect(LocalArticle.source, ArticleSource.local);
    expect(LocalArticle.source.wireName, 'local');
    expect(ArticleSource.noWave.wireName, 'no-wave');
  });

  test(
    'a local id is a UUID: never a server slug, never derived from the title',
    () {
      expect(LocalArticleId.isWellFormed(article.id.value), isTrue);
      expect(LocalArticleId.isWellFormed('山中'), isFalse);
      expect(LocalArticleId.isWellFormed('a-slug-from-the-server'), isFalse);
      expect(
        () => LocalArticleId.parse('NOT-A-UUID'),
        throwsA(isA<FormatException>()),
      );
      expect(
        {
          for (final _ in [0, 1, 2]) LocalArticleId.generate().value,
        }.length,
        3,
        reason: '连续生成的编号不得相同',
      );
    },
  );
}
