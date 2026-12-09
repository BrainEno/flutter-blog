import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/content_source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

/// The guard that keeps the two launch shapes from drifting apart.
///
/// Before this table existed, `lib/init_dependencies.dart` answered "which
/// repositories does this app have?" twice - once as the full launch's module
/// list, once as the body of `registerLocalOnlyModules` - and nothing linked
/// them, so a device-only feature added to one list was silently missing in
/// the other launch. The table replaced those two lists with a projection of
/// the registry, which is only a real fix as long as the projection's
/// invariants are checked. These are the assertions that make the rule fail
/// loudly.
///
/// ADR 0012 added the second dimension: a module's *shape* says which
/// container it lives in. A device module is registered in the root container
/// and survives a backend switch; a remote module is registered in the
/// disposable scope and is replaced with the origin. The two projections
/// below are those two containers, and a row that claims the wrong one is a
/// feature that either dies with every switch or outlives the backend it
/// belongs to.
void main() {
  // Not `const`: a collection literal with a `for` element is not a constant
  // expression, even though every value in it comes from a const table.
  final localNames = [
    for (final module in sourceModules)
      if (module.source == ContentSourceId.local) module.name,
  ];
  final remoteNames = [
    for (final module in sourceModules)
      if (module.source == ContentSourceId.nowave) module.name,
  ];

  group('sourceModules', () {
    test('every row names a source that exists', () {
      for (final module in sourceModules) {
        expect(
          ContentSourceId.values,
          contains(module.source),
          reason: '${module.name} belongs to no content source',
        );
      }
    });

    test('names are unique, so a missing row can be pointed at', () {
      expect(
        sourceModules.map((module) => module.name).toSet().length,
        sourceModules.length,
      );
    });

    test('a row has a device half exactly when its source is Local', () {
      // One assertion, both directions of ADR 0009's sentence. A remote row
      // with a `withDatabase` would put an unconfigured client in an offline
      // launch instead of leaving the type absent; a Local row without one is
      // a feature that exists online and is simply gone offline - the failure
      // mode this whole table was introduced to make impossible.
      for (final module in sourceModules) {
        expect(
          module.withDatabase != null,
          module.source == ContentSourceId.local,
          reason: '${module.name} is a ${module.source.name} module',
        );
      }
    });

    test(
      'a row has exactly one half, and it is the one its source asks for',
      () {
        // The second dimension: a device module is registered in the root
        // container and a remote module in the disposable remote scope. A row
        // with both halves would be registered twice - once in each container -
        // and a row with neither would be a feature that exists in no launch.
        for (final module in sourceModules) {
          final halves = [
            if (module.withDatabase != null) 'device',
            if (module.withContext != null) 'remote',
          ];
          expect(
            halves.length,
            1,
            reason: '${module.name} has ${halves.length} halves: $halves',
          );
          expect(
            halves.single,
            module.source == ContentSourceId.local ? 'device' : 'remote',
            reason: '${module.name} is a ${module.source.name} module',
          );
        }
      },
    );

    test('the table holds both kinds of row', () {
      // Without this, the two tests above would pass on a table that lists only
      // Local rows - a guard that cannot be violated is not a guard.
      final sources = sourceModules.map((module) => module.source).toSet();
      expect(sources, contains(ContentSourceId.local));
      expect(sources, contains(ContentSourceId.nowave));
      expect(localNames, isNotEmpty);
      expect(remoteNames, isNotEmpty);
    });
  });

  group('projections', () {
    test('the projections are the table read over every source', () {
      expect(deviceModules.length, localNames.length);
      expect(remoteModules.length, remoteNames.length);
      expect(deviceModules.length + remoteModules.length, sourceModules.length);
    });

    test('each projection is the table filtered by source, not by shape', () {
      final offline = ContentSourceRegistry.localOnlyLaunch;
      // `remoteModulesFor` answers "which origin-shaped modules do these
      // sources provide". A Local row does not answer it - the offline launch
      // has no origin, so there is nothing for a remote module to talk to.
      expect(
        remoteModulesFor(offline),
        isEmpty,
        reason: 'an offline launch must not assemble a remote module',
      );
      // The device half is the whole offline app: if it ever came back empty,
      // an offline install would boot with no library and no theme.
      expect(deviceModulesFor(offline), hasLength(localNames.length));
      expect(moduleNamesFor(offline), localNames);
    });

    test('the full launch is the whole table, device half included', () {
      final full = ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      );
      expect(
        moduleNamesFor(full),
        sourceModules.map((module) => module.name).toList(),
      );
      expect(remoteModulesFor(full), hasLength(remoteNames.length));
      // A backend never replaces the device features, so the offline half is
      // still there - and it is the same list, not a second copy to keep in
      // step: both projections read the same rows.
      expect(
        deviceModulesFor(full),
        deviceModulesFor(ContentSourceRegistry.localOnlyLaunch),
      );
    });
  });
}
