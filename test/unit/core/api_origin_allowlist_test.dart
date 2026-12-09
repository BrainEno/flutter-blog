import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:flutter_test/flutter_test.dart';

/// ADR 0012's allowlist: a released build may only be pointed at an origin
/// its publisher named, and the origin it starts with is always among them.
void main() {
  final primary = Uri.parse('https://api.example.com');

  group('parsing', () {
    test('an absent list means one origin: the one the build starts with', () {
      final allowlist = ApiOriginAllowlist.parse(
        raw: null,
        defaultOrigin: primary,
      );

      expect(allowlist.origins, [primary]);
      expect(allowlist.canSwitch, isFalse);
      expect(allowlist.allows(primary), isTrue);
    });

    test('an empty list means the same thing', () {
      final allowlist = ApiOriginAllowlist.parse(
        raw: '  ',
        defaultOrigin: primary,
      );

      expect(allowlist.origins, [primary]);
      expect(allowlist.canSwitch, isFalse);
    });

    test('a list of two is a choice', () {
      final other = Uri.parse('https://api-staging.example.com');
      final allowlist = ApiOriginAllowlist.parse(
        raw: 'https://api.example.com,https://api-staging.example.com',
        defaultOrigin: primary,
      );

      expect(allowlist.canSwitch, isTrue);
      expect(allowlist.allows(other), isTrue);
      expect(allowlist.allows(Uri.parse('https://evil.example.com')), isFalse);
    });

    test('the launch origin comes first, whatever the list order', () {
      final other = Uri.parse('https://api-staging.example.com');
      final allowlist = ApiOriginAllowlist.parse(
        raw: 'https://api-staging.example.com, https://api.example.com',
        defaultOrigin: primary,
      );

      expect(allowlist.origins.first, primary);
      expect(allowlist.origins, [primary, other]);
      expect(allowlist.defaultOrigin, primary);
    });

    test('a list without the launch origin is refused', () {
      expect(
        () => ApiOriginAllowlist.parse(
          raw: 'https://api-staging.example.com',
          defaultOrigin: primary,
        ),
        throwsA(isA<ArgumentError>()),
        reason:
            'a build that cannot reach its own origin is a mistake, '
            'not a mode',
      );
    });

    test('an entry that is not an origin is refused', () {
      for (final raw in [
        'not-a-url',
        'ftp://api.example.com',
        'https://user:pass@api.example.com',
        'https://api.example.com?x=1',
        'https://api.example.com#frag',
      ]) {
        expect(
          () => ApiOriginAllowlist.parse(raw: raw, defaultOrigin: primary),
          throwsA(isA<ArgumentError>()),
          reason: raw,
        );
      }
    });

    test('a repeated entry is one origin', () {
      final allowlist = ApiOriginAllowlist.parse(
        raw: 'https://api.example.com,https://api.example.com/',
        defaultOrigin: primary,
      );

      expect(allowlist.origins, hasLength(1));
    });

    test('a trailing slash is the same origin', () {
      final allowlist = ApiOriginAllowlist.parse(
        raw: 'https://api.example.com/',
        defaultOrigin: primary,
      );

      expect(allowlist.allows(Uri.parse('https://api.example.com')), isTrue);
    });
  });
}
