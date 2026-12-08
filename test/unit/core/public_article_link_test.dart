import 'package:belog/core/content_source/public_article_link.dart';
import 'package:belog/core/utils/article_deep_link.dart';
import 'package:belog/core/utils/article_share.dart';
import 'package:flutter_test/flutter_test.dart';

/// A source's public shape, and the two places that used to know the no-wave
/// one by heart: the share sheet and the deep-link parser.
///
/// The point of these tests is that a *second* source can have an article
/// page of its own without either of them growing a branch.
void main() {
  final link = PublicArticleLink.nowave(Uri.parse('https://blog.example.com'));

  group('the public URL', () {
    test('is built from the source\'s own web origin', () {
      expect(
        link.articleUrl('poetry-1a2b').toString(),
        'https://blog.example.com/articles/poetry-1a2b',
      );
    });

    test('keeps a base path under the origin', () {
      final based = PublicArticleLink.nowave(
        Uri.parse('https://blog.example.com/app'),
      );

      expect(
        based.articleUrl('poetry-1a2b').toString(),
        'https://blog.example.com/app/articles/poetry-1a2b',
      );
    });

    test('is null when the source has no public page', () {
      final pageLess = PublicArticleLink.nowave(null);

      expect(pageLess.articleUrl('poetry-1a2b'), isNull);
    });

    test('is null for an unusable id', () {
      expect(link.articleUrl(''), isNull);
      expect(link.articleUrl('   '), isNull);
    });
  });

  group('the deep link', () {
    test('is the custom scheme with the source\'s host', () {
      expect(
        link.deepLink('poetry-1a2b').toString(),
        'nowave://article/poetry-1a2b',
      );
    });

    test('a source with a scheme of its own gets a link of its own', () {
      final other = PublicArticleLink(
        webBaseUrl: Uri.parse('https://other.example.com'),
        pathSegment: 'posts',
        deepLinkScheme: 'other',
        deepLinkHost: 'post',
      );

      expect(
        other.deepLink('p1').toString(),
        'other://post/p1',
      );
      expect(
        other.articleUrl('p1').toString(),
        'https://other.example.com/posts/p1',
      );
      // The no-wave parser does not understand the other source's link.
      expect(other.articleIdFrom(Uri.parse('other://post/p1')), 'p1');
      expect(
        link.articleIdFrom(Uri.parse('other://post/p1')),
        isNull,
      );
    });
  });

  group('parsing an incoming link', () {
    test('the custom scheme opens the reader', () {
      expect(link.articleIdFrom(Uri.parse('nowave://article/poetry-1a2b')),
          'poetry-1a2b');
    });

    test('the empty-host form is understood too', () {
      expect(link.articleIdFrom(Uri.parse('nowave:///article/poetry-1a2b')),
          'poetry-1a2b');
    });

    test('the canonical web URL opens the reader', () {
      expect(
        link.articleIdFrom(Uri.parse('https://blog.example.com/articles/p-1')),
        'p-1',
      );
    });

    test('a foreign host is not this source\'s article', () {
      expect(
        link.articleIdFrom(Uri.parse('https://elsewhere.example.com/articles/p-1')),
        isNull,
      );
    });

    test('another source\'s path segment is not this source\'s article', () {
      expect(
        link.articleIdFrom(Uri.parse('https://blog.example.com/posts/p-1')),
        isNull,
      );
    });
  });

  group('the app-level helpers still answer for the no-wave source', () {
    test('the share URL is unchanged', () {
      expect(
        articleWebUrl('my-slug', webBaseUrl: 'https://bot-thk.example'),
        'https://bot-thk.example/articles/my-slug',
      );
      expect(
        articleWebUrl('my-slug', webBaseUrl: null),
        isNull,
      );
    });

    test('the deep link resolves to the reader', () {
      expect(
        articleLocationFromDeepLink(Uri.parse('nowave://article/poetry-1a2b')),
        '/view/poetry-1a2b',
      );
    });

    test('the no-wave constants are the ones the source declares', () {
      expect(kArticleDeepLinkScheme, kNowaveDeepLinkScheme);
      expect(kArticleDeepLinkHost, kNowaveDeepLinkHost);
      expect(kArticleWebPathSegment, kNowaveArticlePathSegment);
    });
  });
}
