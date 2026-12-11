import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/feed_kind.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:flutter_test/flutter_test.dart';

/// ADR 0003's rule, in one place: what a source can do is *data*, and the
/// UI reads it instead of naming a source.
///
/// The properties worth pinning are the ones a second source would break:
/// the device source offers none of the shared entry points, the remote
/// source offers all of them, and a source with no public page has no share
/// entry to offer.
void main() {
  group('capabilities', () {
    test('the device source offers none of the shared entry points', () {
      const capabilities = ContentSourceCapabilities.none;

      expect(capabilities.comments, isFalse);
      expect(capabilities.likes, isFalse);
      expect(capabilities.search, isFalse);
      expect(capabilities.upload, isFalse);
      expect(capabilities.share, isFalse);
      expect(capabilities.readingHistory, isFalse);
      expect(capabilities.relatedArticles, isFalse);
      expect(capabilities.profile, isFalse);
      expect(capabilities.publish, isFalse);
      expect(capabilities.authors, isFalse);
      expect(capabilities.tags, isFalse);
      expect(capabilities.categories, isFalse);
      expect(capabilities.notifications, isFalse);
      expect(capabilities.messages, isFalse);
      expect(capabilities.guestReadingHistory, isFalse);
      expect(capabilities.feedKinds, isEmpty);
    });

    test('the remote source offers every shared entry point', () {
      const capabilities = ContentSourceCapabilities.nowave;

      expect(capabilities.comments, isTrue);
      expect(capabilities.likes, isTrue);
      expect(capabilities.search, isTrue);
      expect(capabilities.upload, isTrue);
      expect(capabilities.share, isTrue);
      expect(capabilities.readingHistory, isTrue);
      expect(capabilities.relatedArticles, isTrue);
      expect(capabilities.profile, isTrue);
      expect(capabilities.publish, isTrue);
      expect(capabilities.authors, isTrue);
      expect(capabilities.tags, isTrue);
      expect(capabilities.categories, isTrue);
      expect(capabilities.notifications, isTrue);
      expect(capabilities.messages, isTrue);
      expect(capabilities.guestReadingHistory, isTrue);
      expect(capabilities.feedKinds, BlogFeedKind.values.toSet());
    });

    test('a source that cannot do something says so', () {
      const capabilities = ContentSourceCapabilities(
        sessionRestoreAtBoot: true,
        remoteRoutes: true,
        comments: true,
      );

      expect(capabilities.comments, isTrue);
      expect(capabilities.likes, isFalse);
      expect(capabilities.share, isFalse);
    });

    test('the Notion source says what it can and cannot do', () {
      const capabilities = ContentSourceCapabilities.notionReadOnly;

      // A Notion database has pages to read and nothing else the app knows
      // how to ask it for: no thread, no likes, no account, no publishing.
      expect(capabilities.search, isTrue);
      expect(capabilities.comments, isFalse);
      expect(capabilities.likes, isFalse);
      expect(capabilities.upload, isFalse);
      expect(capabilities.share, isFalse);
      expect(capabilities.relatedArticles, isFalse);
      expect(capabilities.profile, isFalse);
      expect(capabilities.publish, isFalse);
      // A workspace has no directory of authors, no tags and no categories:
      // the names in an article are names, not destinations.
      expect(capabilities.authors, isFalse);
      expect(capabilities.tags, isFalse);
      expect(capabilities.categories, isFalse);
      // No account means no inbox and no conversations.
      expect(capabilities.notifications, isFalse);
      expect(capabilities.messages, isFalse);
      // An integration token is not an account with a rotating session, so
      // the boot must not wait for one.
      expect(capabilities.sessionRestoreAtBoot, isFalse);
      expect(capabilities.remoteRoutes, isTrue);
    });

    test('the Notion source keeps the device\'s own reading history', () {
      const capabilities = ContentSourceCapabilities.notionReadOnly;

      // The workspace has no account, so the only history it can keep is the
      // device's: a reader who is not signed in still read something.
      expect(capabilities.readingHistory, isTrue);
      expect(capabilities.guestReadingHistory, isTrue);
    });

    test('the backend keeps a guest\'s read under the device', () {
      const capabilities = ContentSourceCapabilities.nowave;

      // The history is device-local either way. A guest has no account to
      // own a row, so the row belongs to the device - and the device's rows
      // survive the sign-out that takes the account's with it.
      expect(capabilities.readingHistory, isTrue);
      expect(capabilities.guestReadingHistory, isTrue);
    });

    test('a source offers only the feed orders it can answer', () {
      const capabilities = ContentSourceCapabilities.notionReadOnly;

      // A workspace has a list; it has no popularity and nobody to follow.
      expect(capabilities.feedKinds, {BlogFeedKind.latest});
      expect(capabilities.feedKinds, isNot(contains(BlogFeedKind.popular)));
    });
  });

  group('the registry', () {
    test('a local-only launch answers none for every shared entry point', () {
      final registry = ContentSourceRegistry.forLaunch(apiOrigin: null);

      expect(registry.activeSource.id, ContentSourceId.local);
      expect(registry.capabilitiesFor(ContentSourceId.local).search, isFalse);
      expect(
        registry.capabilitiesFor(ContentSourceId.nowave).search,
        isFalse,
        reason: 'a source the launch does not have answers nothing',
      );
    });

    test('a launch with an origin answers the remote source', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );

      expect(registry.activeSource.id, ContentSourceId.nowave);
      expect(registry.capabilitiesFor(ContentSourceId.nowave).comments, isTrue);
      // The device source is still there - it is not a remote one.
      expect(registry.capabilitiesFor(ContentSourceId.local).comments, isFalse);
    });

    test('the source owns its public shape and its probe path', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
        webBaseUrl: Uri.parse('https://blog.example.com'),
      );
      final source = registry.source(ContentSourceId.nowave)!;

      // The no-wave shape is written down once, by the source that owns it.
      expect(source.probePath, kNowaveHealthProbePath);
      expect(source.publicLink, isNotNull);
      expect(source.publicLink!.hasWebPage, isTrue);
      expect(
        source.publicLink!.articleUrl('poetry-1a2b').toString(),
        'https://blog.example.com/articles/poetry-1a2b',
      );
    });

    test('without a web deployment the source has a link but no page', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      final source = registry.source(ContentSourceId.nowave)!;

      // The custom scheme still opens the reader...
      expect(source.publicLink, isNotNull);
      expect(source.publicLink!.hasWebPage, isFalse);
      expect(source.publicLink!.articleUrl('poetry-1a2b'), isNull);
      // ...but there is nothing to share.
      expect(
        source.publicLink!.deepLink('poetry-1a2b').toString(),
        'nowave://article/poetry-1a2b',
      );
    });
  });
}
