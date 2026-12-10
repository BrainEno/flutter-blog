import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/storage/backend_key.dart';
import 'package:flutter_test/flutter_test.dart';

/// The target: **which** source, and **which one of it**.
///
/// The second half is the part a single origin could not say. Every Notion
/// workspace in the world answers on `api.notion.com`, so an origin is not
/// an identity - and a target that could only name an origin would file two
/// workspaces' rows under one key, which is the bug ADR 0002 is about.
void main() {
  group('ContentSourceTarget', () {
    test('the no-wave target is named by its own origin namespace', () {
      final origin = Uri.parse('https://api.example.com/base');
      final target = ContentSourceTarget.nowave(origin);

      expect(target.sourceId, ContentSourceId.nowave);
      // The identity *is* the namespace the rows are filed under, so the two
      // cannot drift apart.
      expect(target.identity, backendKeyOf(origin));
      expect(target.namespace, backendKeyOf(origin));
    });

    test('the Notion target is named by its data source', () {
      final target = ContentSourceTarget.notion('ds-1');

      expect(target.sourceId, ContentSourceId.notion);
      expect(target.identity, 'ds-1');
      // Prefixed, so a workspace's rows can never be read as a backend's.
      expect(target.namespace, 'notion:ds-1');
      expect(
        target.namespace,
        isNot(backendKeyOf(Uri.parse(kNotionApiOrigin))),
      );
    });

    test('two workspaces never share a namespace', () {
      // The whole point of the identity: two workspaces answer on the same
      // origin, and their rows must not land in the same place.
      expect(
        ContentSourceTarget.notion('ds-1').namespace,
        isNot(ContentSourceTarget.notion('ds-2').namespace),
      );
    });

    test('a target without an identity is refused', () {
      expect(
        () => ContentSourceTarget.notion('   '),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('the wire name carries the source and the identity', () {
      expect(
        ContentSourceTarget.notion('ds-1').wireName,
        'notion:ds-1',
      );
      expect(
        ContentSourceTarget.nowave(Uri.parse('https://api.example.com'))
            .wireName,
        'nowave:https://api.example.com',
      );
    });

    test('a wire name round-trips', () {
      for (final target in [
        ContentSourceTarget.notion('ds-1'),
        ContentSourceTarget.nowave(Uri.parse('https://api.example.com')),
        ContentSourceTarget.local,
      ]) {
        expect(ContentSourceTarget.fromWire(target.wireName), target);
      }
    });

    test('the wire name is split on the first colon', () {
      // The no-wave identity is a URL and carries colons of its own: a split
      // on the last colon would turn the identity into `//api.example.com`.
      final target = ContentSourceTarget.fromWire(
        'nowave:https://api.example.com:8443/base',
      );

      expect(target?.sourceId, ContentSourceId.nowave);
      expect(target?.identity, 'https://api.example.com:8443/base');
    });

    test('a name that means nothing is null, never a default source', () {
      // A name written by a build that carried a source this one does not
      // must not silently become the first source in the list.
      expect(ContentSourceTarget.fromWire('unknown:ds-1'), isNull);
      expect(ContentSourceTarget.fromWire('notion'), isNull);
      expect(ContentSourceTarget.fromWire(':ds-1'), isNull);
      expect(ContentSourceTarget.fromWire('notion:'), isNull);
      expect(ContentSourceTarget.fromWire(''), isNull);
      expect(ContentSourceTarget.fromWire(null), isNull);
    });

    test('equality is by source and identity', () {
      expect(
        ContentSourceTarget.notion('ds-1'),
        ContentSourceTarget.notion('ds-1'),
      );
      expect(
        ContentSourceTarget.notion('ds-1'),
        isNot(ContentSourceTarget.notion('ds-2')),
      );
      expect(
        ContentSourceTarget.local,
        isNot(ContentSourceTarget.notion('local')),
      );
      // The hash has to agree with the equality, or a target lands in two
      // buckets of a map keyed by it.
      expect(
        ContentSourceTarget.notion('ds-1').hashCode,
        ContentSourceTarget.notion('ds-1').hashCode,
      );
    });

    test('a target names no credential', () {
      // The wire name is written to the metadata table and to log lines, so
      // it must never carry a token - the identity is a table id or an
      // origin, and nothing else.
      final target = ContentSourceTarget.notion('ds-1');

      expect(target.wireName, isNot(contains('secret')));
      expect(target.wireName.split(':').last, 'ds-1');
    });
  });
}
