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
        ContentSourceRegistry.forLaunch(
          apiOrigin: second,
        ).source(ContentSourceId.nowave)!.namespace,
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

  group('namespaces', () {
    test('a remote source without an origin is refused, not defaulted', () {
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

    test(
      'the Notion source is addressed by its data source, not an origin',
      () {
        // Every Notion workspace answers on the same API origin, so an
        // origin-shaped namespace would file two workspaces' rows under one
        // key - and the second workspace would read the first one's articles.
        expect(
          () => contentSourceNamespaceFor(
            id: ContentSourceId.notion,
            origin: Uri.parse('https://api.notion.com'),
          ),
          throwsA(isA<ArgumentError>()),
          reason: '按 origin 派生会把两个工作区混成一份数据',
        );
        expect(
          notionNamespaceFor('ds-1'),
          'notion:ds-1',
          reason: '身份是 data source，前缀让它永远撞不上 origin 形状的命名空间',
        );
        expect(notionNamespaceFor('ds-1'), isNot(notionNamespaceFor('ds-2')));
      },
    );

    test('a Notion source needs a data source id', () {
      expect(() => notionNamespaceFor('  '), throwsA(isA<ArgumentError>()));
    });

    test('the Notion source derives its own entry', () {
      final source = notionContentSource(dataSourceId: 'ds-1');

      expect(source.id, ContentSourceId.notion);
      expect(source.namespace, 'notion:ds-1');
      expect(source.capabilities, ContentSourceCapabilities.notionReadOnly);
      expect(source.probePath, kNotionMeProbePath);
      // There is no public page to share, so the share entry stays hidden.
      expect(source.publicLink, isNull);
    });
  });

  group('ContentSourceId wire names', () {
    test('every id round-trips through its wire name', () {
      for (final id in ContentSourceId.values) {
        expect(contentSourceIdFromWire(id.wireName), id);
      }
    });

    test('an unknown or absent name is null, never a default source', () {
      // A name from a build that carried a source this one does not, or a
      // typo in a manifest, must not silently mean "Local".
      expect(contentSourceIdFromWire('unknown-source'), isNull);
      expect(contentSourceIdFromWire('NOWAVE'), isNull);
      expect(contentSourceIdFromWire(''), isNull);
      expect(contentSourceIdFromWire(null), isNull);
    });

    test('the Notion source has a wire name of its own', () {
      // It used to be the example of a name nothing meant. It is a source
      // now, and the name that used to mean "unknown" means "Notion" - which
      // is the point of a lookup instead of a default.
      expect(contentSourceIdFromWire('notion'), ContentSourceId.notion);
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

    test('the active source is named apart from the backend', () {
      // The backend is wired and signed in whether or not it is what the app
      // is reading, so "which backend is this" and "what is the app reading"
      // are two questions with two answers.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
      registry.activate(ContentSourceTarget.notion('ds-1'));

      final status = ContentSourceStatus.of(registry);

      expect(
        status.remoteNamespace,
        backendKeyOf(Uri.parse('https://api.example.com')),
      );
      expect(status.activeSourceId, ContentSourceId.notion);
      expect(status.activeNamespace, 'notion:ds-1');
      expect(status.readsNotion, isTrue);
      expect(status.readsBackend, isFalse);
    });
  });

  group('several sources, one of them active', () {
    test('a launch holds the backend and the device library', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );

      expect(registry.sources.map((source) => source.id.wireName).toList(), [
        'nowave',
        'local',
      ]);
      // The launch starts on the backend it was built for.
      expect(registry.activeSource.id, ContentSourceId.nowave);
    });

    test('a workspace joins the launch without moving the backend', () {
      // Two servers, two credentials: the backend stays wired and stays
      // signed in while a workspace is the source the app reads.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );

      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));

      expect(registry.sources.map((source) => source.id.wireName).toList(), [
        'nowave',
        'notion',
        'local',
      ]);
      expect(registry.source(ContentSourceId.nowave), isNotNull);
      expect(registry.source(ContentSourceId.notion), isNotNull);
      // Adding a source is not activating it.
      expect(registry.activeSource.id, ContentSourceId.nowave);
    });

    test('a second workspace replaces the first', () {
      // A reconfigured workspace is the same source with a new data source,
      // not two sources - and the old one must not keep its rows' namespace.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));

      registry.addSource(notionContentSource(dataSourceId: 'ds-2'));

      expect(
        registry.sources.where((source) => source.id == ContentSourceId.notion),
        hasLength(1),
      );
      expect(registry.source(ContentSourceId.notion)!.namespace, 'notion:ds-2');
    });

    test('a replacement keeps the place of the source it replaces', () {
      // The order of the list is what the screen prints, so a source that is
      // reconfigured must not move: the workspace stays where the workspace
      // was, and the backend stays in front of it.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));

      registry.addSource(notionContentSource(dataSourceId: 'ds-2'));

      expect(registry.sources.map((source) => source.id.wireName).toList(), [
        'nowave',
        'notion',
        'local',
      ]);
    });

    test('a new source joins in front of the device library', () {
      // The Local library is not a peer of the servers the app reads from:
      // it is the fallback it falls back to, so it is listed last. A launch
      // that only has the device library and then gains a workspace lists the
      // workspace first.
      final localOnly = ContentSourceRegistry.forLaunch(apiOrigin: null);
      expect(localOnly.sources.map((source) => source.id.wireName).toList(), [
        'local',
      ]);

      localOnly.addSource(notionContentSource(dataSourceId: 'ds-1'));

      expect(localOnly.sources.map((source) => source.id.wireName).toList(), [
        'notion',
        'local',
      ]);
      // The device source is still the device source: the Notion one has an
      // origin of its own, so "has an origin" cannot be what says "off the
      // device".
      expect(localOnly.source(ContentSourceId.local)!.isDevice, isTrue);
      expect(localOnly.source(ContentSourceId.notion)!.isDevice, isFalse);
    });

    test('the active target names the source and the identity', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));

      registry.activate(ContentSourceTarget.notion('ds-1'));

      expect(registry.activeTarget, ContentSourceTarget.notion('ds-1'));
      expect(registry.activeSource.id, ContentSourceId.notion);
      expect(registry.activeSource.namespace, 'notion:ds-1');
    });

    test('a target this launch does not hold is refused', () {
      // Activating a source that is not there would leave the app reading
      // from one place while believing it reads from another.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );

      expect(
        () => registry.activate(ContentSourceTarget.notion('ds-1')),
        throwsA(isA<StateError>()),
      );
      expect(registry.activeSource.id, ContentSourceId.nowave);
    });

    test('the namespaces of two sources never collide', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));

      expect(registry.namespaces.toSet(), hasLength(3));
      expect(registry.namespaces, contains('notion:ds-1'));
      // The workspace's namespace is not origin-shaped, so it can never be
      // mistaken for a backend's rows.
      expect(Uri.parse('notion:ds-1').hasAuthority, isFalse);
    });

    test('a backend switch moves the active target with the origin', () {
      // After a switch the app is on the new backend, and a target that
      // still named the old one would point at a source this registry no
      // longer holds.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );

      registry.replaceRemoteOrigin(
        apiOrigin: Uri.parse('https://api-staging.example.com'),
      );

      expect(
        registry.activeTarget,
        ContentSourceTarget.nowave(
          Uri.parse('https://api-staging.example.com'),
        ),
      );
      expect(registry.activeSource.id, ContentSourceId.nowave);
    });

    test('a workspace stays the active source across a backend switch', () {
      // The backend changing is not the workspace changing: the reader is
      // still reading the workspace, and the workspace's rows are still
      // filed under the workspace's namespace.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
      registry.activate(ContentSourceTarget.notion('ds-1'));

      registry.replaceRemoteOrigin(
        apiOrigin: Uri.parse('https://api-staging.example.com'),
      );

      expect(registry.activeSource.id, ContentSourceId.notion);
      expect(registry.activeSource.namespace, 'notion:ds-1');
    });
  });

  group('the active source is announced', () {
    test('a change is announced once', () {
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
      var announced = 0;
      registry.activeSourceChanges.addListener(() => announced++);

      registry.activate(ContentSourceTarget.notion('ds-1'));

      expect(announced, 1);
    });

    test('naming the source that is already active says nothing', () {
      // The switch wiring names the target before the tree is rebuilt, so
      // the rebuilt router captures the new capabilities; the switch
      // coordinator names it again once the switch is done. One switch, one
      // announcement: a second one would clear the reading marks twice and
      // read the history twice.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
      var announced = 0;
      registry.activeSourceChanges.addListener(() => announced++);

      registry.activate(ContentSourceTarget.notion('ds-1'));
      registry.activate(ContentSourceTarget.notion('ds-1'));

      expect(announced, 1);
      expect(registry.activeSource.id, ContentSourceId.notion);
    });

    test('a source that is replaced while it is active is announced', () {
      // The workspace is reconfigured: the same source with a new data
      // source. The app reads from it, so the rows it files under change
      // and the readers that follow the active source have to hear about it.
      final registry = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      registry.addSource(notionContentSource(dataSourceId: 'ds-1'));
      registry.activate(ContentSourceTarget.notion('ds-1'));
      var announced = 0;
      registry.activeSourceChanges.addListener(() => announced++);

      registry.addSource(notionContentSource(dataSourceId: 'ds-2'));

      expect(announced, 1);
    });
  });
}
