import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/storage/backend_key.dart';
import 'package:flutter_test/flutter_test.dart';

/// The source layer `docs/multi-source-program.md` recorded as missing. These
/// tests pin the two properties that make it worth having rather than its
/// shape: the namespace it reports is the one already on disk, and a launch
/// without a remote origin reports a remote source to nobody.
void main() {
  group('ContentSourceRegistry.forLaunch', () {
    test('no origin means the Local source and nothing else', () {
      final localOnly = ContentSourceRegistry.forLaunch(apiOrigin: null);

      expect(localOnly.namespaces, [localSourceNamespace]);
      expect(localOnly.source(ContentSourceId.local), isNotNull);
      expect(localOnly.source(ContentSourceId.nowave), isNull);
      // The two boot-time questions both answer "no", which is what replaced the
      // `mode == StartupMode.localOnly` comparisons.
      expect(localOnly.requiresSessionRestore, isFalse);
      expect(localOnly.providesRemoteRoutes, isFalse);
    });

    test('an origin adds the remote source in front', () {
      final origin = Uri.parse('https://api.example.com/base');
      final registry = ContentSourceRegistry.forLaunch(apiOrigin: origin);

      expect(registry.sources.map((source) => source.id.wireName).toList(), [
        'nowave',
        'local',
      ]);
      expect(registry.requiresSessionRestore, isTrue);
      expect(registry.providesRemoteRoutes, isTrue);
      expect(registry.source(ContentSourceId.nowave)!.isRemote, isTrue);
      expect(registry.source(ContentSourceId.local)!.isRemote, isFalse);
    });

    test('the remote namespace is exactly the value rows already carry', () {
      // The storage layer calls `backendKeyOf` on the API origin itself. Until
      // it takes its namespace from here instead, this equality is what stops
      // "the registry says X, the rows say Y" - and it is the value a later
      // migration would have to preserve, so pin the string, not the algorithm.
      for (final raw in [
        'https://api.example.com',
        'https://api.example.com/',
        'https://api.example.com:8443/base',
        'http://localhost:8080',
      ]) {
        final origin = Uri.parse(raw);
        expect(
          ContentSourceRegistry.forLaunch(
            apiOrigin: origin,
          ).source(ContentSourceId.nowave)!.namespace,
          backendKeyOf(origin),
          reason: raw,
        );
      }
    });

    test('the two namespaces can never collide', () {
      // `backendKeyOf` only ever returns a scheme-and-authority string, and it
      // throws for anything else - so no origin can produce `local`, and a row
      // in the Local namespace can never be read as backend-scoped data.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.invalid'),
      );
      expect(registry.namespaces.toSet(), hasLength(2));
      expect(registry.namespaces, contains(localSourceNamespace));
      expect(Uri.parse(localSourceNamespace).hasAuthority, isFalse);
      expect(
        () => backendKeyOf(Uri.parse(localSourceNamespace)),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('describe() lists each source with its namespace', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      final line = registry.describe();

      expect(line, contains('nowave -> https://api.example.com (remote)'));
      expect(line, contains('local -> local (device)'));
      // Origins only: never a token, never URL user-info.
      expect(line, isNot(contains('bearer')));
    });
  });

  group('the remote entry', () {
    test('a runtime switch replaces it, and the device sources stay', () {
      // ADR 0012: a switch changes what the app talks to, so the remote
      // entry has to change with it - and the derivation is the same one the
      // launch used, so the namespace the source line prints is the
      // namespace the new stores are filed under.
      final first = Uri.parse('https://api.example.com');
      final second = Uri.parse('https://api-staging.example.com');
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: first,
        webBaseUrl: Uri.parse('https://blog.example.com'),
      );

      registry.replaceRemoteOrigin(
        apiOrigin: second,
        webBaseUrl: Uri.parse('https://blog.example.com'),
      );

      final remote = registry.source(ContentSourceId.nowave)!;
      expect(remote.origin, second);
      expect(remote.namespace, backendKeyOf(second));
      expect(
        remote.namespace,
        ContentSourceRegistry.forLaunch(apiOrigin: second)
            .source(ContentSourceId.nowave)!
            .namespace,
      );
      // The capabilities come from the same declaration, so the routes do
      // not have to know which origin they are talking to.
      expect(remote.capabilities, ContentSourceCapabilities.nowave);
      // The device sources do not move: the Local library holds the same
      // rows whichever backend the app talks to.
      expect(registry.source(ContentSourceId.local), isNotNull);
      expect(registry.namespaces, hasLength(2));
      expect(registry.activeSource.origin, second);
    });

    test('the local-only registry has no remote entry to replace', () {
      final registry = ContentSourceRegistry.localOnlyLaunch;
      expect(registry.source(ContentSourceId.nowave), isNull);
      expect(registry.namespaces, [localSourceNamespace]);
    });
  });

  group('namespaces', () {    test('a remote source without an origin is refused, not defaulted', () {
      expect(
        () =>
            contentSourceNamespaceFor(id: ContentSourceId.nowave, origin: null),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('the Local source refuses to carry an origin', () {
      expect(
        () => contentSourceNamespaceFor(
          id: ContentSourceId.local,
          origin: Uri.parse('https://api.example.com'),
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        contentSourceNamespaceFor(id: ContentSourceId.local, origin: null),
        localSourceNamespace,
      );
    });
  });

  group('ContentSourceId wire names', () {
    test('every id round-trips through its wire name', () {
      for (final id in ContentSourceId.values) {
        expect(contentSourceIdFromWire(id.wireName), id);
      }
    });

    test('an unknown or absent name is null, never a default source', () {
      // A persisted `notion` from a build that dropped the source, or a typo in
      // a manifest, must not silently mean "Local".
      expect(contentSourceIdFromWire('notion'), isNull);
      expect(contentSourceIdFromWire('NOWAVE'), isNull);
      expect(contentSourceIdFromWire(''), isNull);
      expect(contentSourceIdFromWire(null), isNull);
    });
  });
  group('ContentSourceStatus', () {
    test('a launch with a remote source names it by its namespace', () {
      final origin = Uri.parse('https://blog.example.com/api');
      final status = ContentSourceStatus.of(
        ContentSourceRegistry.forLaunch(apiOrigin: origin),
      );

      expect(status.hasRemote, isTrue);
      // Not a display name: the same string the cached rows are keyed by, so
      // the screen and the storage layer cannot tell different stories.
      expect(status.remoteNamespace, backendKeyOf(origin));
    });

    test('a local-only launch has nothing to name', () {
      final status = ContentSourceStatus.of(
        ContentSourceRegistry.forLaunch(apiOrigin: null),
      );

      expect(status.hasRemote, isFalse);
      expect(status.remoteNamespace, isNull);
    });

    test('the deviceOnly constant matches what a local launch derives', () {
      expect(
        ContentSourceStatus.of(
          ContentSourceRegistry.forLaunch(apiOrigin: null),
        ).remoteNamespace,
        ContentSourceStatus.deviceOnly.remoteNamespace,
      );
    });
  });
}
