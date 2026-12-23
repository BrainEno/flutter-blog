import 'package:belog/core/utils/article_deep_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// Exhaustive URL/URI parsing matrix for custom-scheme (`nowave://article/<slug>`)
/// and canonical HTTPS App Links / Universal Links (advancing #367 client-side
/// verification). Real-device OS domain association still requires hosted
/// `assetlinks.json` and `apple-app-site-association`.
void main() {
  const canonicalOrigin = 'https://nowave.example.org';

  group('articleLocationFromDeepLink — custom scheme matrix', () {
    test(
      'accepts standard ASCII slugs and normalizes uppercase scheme/host',
      () {
        expect(
          articleLocationFromDeepLink(
            Uri.parse('nowave://article/hello-world'),
          ),
          '/view/hello-world',
        );
        expect(
          articleLocationFromDeepLink(Uri.parse('NOWAVE://ARTICLE/essay-2026')),
          '/view/essay-2026',
        );
      },
    );

    test('preserves percent-encoded CJK and Unicode slugs round-trip', () {
      final encoded = Uri.encodeComponent('无浪潮-随笔');
      final result = articleLocationFromDeepLink(
        Uri.parse('nowave://article/$encoded'),
      );
      expect(result, '/view/$encoded');
    });

    test(
      'strips query parameters and fragments when extracting article slug',
      () {
        expect(
          articleLocationFromDeepLink(
            Uri.parse('nowave://article/my-slug?utm_source=share#section-2'),
          ),
          '/view/my-slug',
        );
      },
    );

    test(
      'rejects wrong scheme, wrong host, missing slug, or extra path segments',
      () {
        final rejected = [
          'http://article/my-slug',
          'javascript://article/my-slug',
          'nowave://articles/my-slug',
          'nowave://profile/my-slug',
          'nowave://article/',
          'nowave://article',
          'nowave://article/a/b',
        ];
        for (final raw in rejected) {
          expect(
            articleLocationFromDeepLink(Uri.parse(raw)),
            isNull,
            reason: 'Expected $raw to be rejected',
          );
        }
      },
    );
  });

  group('articleLocationFromDeepLink — canonical HTTPS matrix', () {
    test('accepts matching canonical origin with /articles/<slug>', () {
      expect(
        articleLocationFromDeepLink(
          Uri.parse('$canonicalOrigin/articles/beckett-notes'),
          webBaseUrl: canonicalOrigin,
        ),
        '/view/beckett-notes',
      );
    });

    test('accepts canonical HTTPS link with query string and fragment', () {
      expect(
        articleLocationFromDeepLink(
          Uri.parse('$canonicalOrigin/articles/essay-1?ref=web#top'),
          webBaseUrl: canonicalOrigin,
        ),
        '/view/essay-1',
      );
    });

    test('accepts percent-encoded CJK slug on canonical HTTPS origin', () {
      final encoded = Uri.encodeComponent('严肃文学');
      expect(
        articleLocationFromDeepLink(
          Uri.parse('$canonicalOrigin/articles/$encoded'),
          webBaseUrl: canonicalOrigin,
        ),
        '/view/$encoded',
      );
    });

    test(
      'rejects foreign hosts, subdomain spoofing, and non-article paths',
      () {
        final rejected = [
          'https://evil.example.com/articles/essay-1',
          'https://nowave.example.org.evil.com/articles/essay-1',
          'https://sub.nowave.example.org/articles/essay-1',
          'ftp://nowave.example.org/articles/essay-1',
          '$canonicalOrigin/authors/beckett',
          '$canonicalOrigin/articles/',
          '$canonicalOrigin/articles/a/b/c',
        ];
        for (final raw in rejected) {
          expect(
            articleLocationFromDeepLink(
              Uri.parse(raw),
              webBaseUrl: canonicalOrigin,
            ),
            isNull,
            reason: 'Expected $raw to be rejected',
          );
        }
      },
    );

    test('rejects HTTPS links when webBaseUrl is not configured', () {
      expect(
        articleLocationFromDeepLink(
          Uri.parse('$canonicalOrigin/articles/essay-1'),
          webBaseUrl: '',
        ),
        isNull,
      );
    });
  });

  group('initialLocationForRoute — cold-start route resolution', () {
    test('maps empty, null, root, and malformed routes safely to /', () {
      expect(initialLocationForRoute(null), '/');
      expect(initialLocationForRoute(''), '/');
      expect(initialLocationForRoute('   '), '/');
      expect(initialLocationForRoute('/'), '/');
      expect(initialLocationForRoute('http://[::1'), '/');
      expect(initialLocationForRoute('unknown://something'), '/');
    });

    test(
      'maps valid custom-scheme cold-start route directly to /view/<slug>',
      () {
        expect(
          initialLocationForRoute('nowave://article/cold-start-slug'),
          '/view/cold-start-slug',
        );
      },
    );

    test('preserves valid in-app leading-slash routes', () {
      expect(
        initialLocationForRoute('/view/existing-slug'),
        '/view/existing-slug',
      );
      expect(initialLocationForRoute('/profile'), '/profile');
    });
  });
}
