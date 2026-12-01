import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_files.dart';

/// Two rules that keep the source layer from decaying into the thing it
/// replaced, both from ADR 0003/0009:
///
/// 1. `StartupMode` is not a branch condition. It records what the composition
///    root decided about `API_BASE_URL`; consumers ask the registry for the
///    capability they mean. Comparing the mode is how "does a session exist"
///    ended up re-derived in three files, and how a second source would turn
///    into a hunt for every mode comparison in the tree.
/// 2. A capability bit with no reader is deleted, not kept. ADR 0003 warns that
///    `ContentSourceCapabilities` field names become a contract; a field nobody
///    reads is a permanently misleading claim ("this source has no comments" -
///    said by code that never checks).
///
/// Both are freeze-not-migrate in the same shape as
/// `test/unit/design/component_usage_guard_test.dart`: they fail on new
/// violations and on speculative declarations, so the layer cannot be half-built.
void main() {
  test('nobody branches on the launch mode outside the mode itself', () {
    final offenders = <String>[];
    for (final file in dartFilesUnder('lib')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      // The three places allowed to look at the raw launch decision: the type
      // itself, and the wiring that derives it. Everyone downstream asks the
      // registry, which is the whole point of having one.
      if (path.endsWith('lib/boot/startup_mode.dart') ||
          path.endsWith('lib/init_dependencies.dart') ||
          path.contains('/lib/di/')) {
        continue;
      }
      final offendersHere = [
        for (final (index, line) in file.readAsLinesSync().indexed)
          if (_modeComparison.hasMatch(line))
            '$path:${index + 1}: ${line.trim()}',
      ];
      offenders.addAll(offendersHere);
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'ask ContentSourceRegistry for the capability instead: a launch mode '
          'is not a feature flag. Offenders:\n${offenders.join('\n')}',
    );
  });

  test('every declared capability is read by something', () {
    final declaring = File('lib/core/content_source/content_source.dart');
    expect(declaring.existsSync(), isTrue);
    final declared = _declaredCapabilities(declaring.readAsLinesSync());
    // A non-empty list is part of the contract: if the declaration is renamed
    // or moved, the scan below would silently pass on zero findings.
    expect(declared, isNotEmpty);

    final unread = [
      for (final name in declared)
        if (!_readOutside(declared: name, declaring: declaring.path)) name,
    ];

    expect(
      unread,
      isEmpty,
      reason:
          'a capability bit must gate something real in the same PR that '
          'declares it. Unread: ${unread.join(', ')}',
    );
  });

  test('the namespace derivation has one caller set: the source layer', () {
    // `backendKeyOf` is the rule, and the rule is now reachable only through
    // `nowaveNamespaceFor` / `contentSourceNamespaceFor`. Six datasources used
    // to each call it, which meant six places could drift into inventing a
    // namespace of their own - the same failure that left `^3.5.2` in three
    // documents after one pubspec change. A second caller is a second truth
    // about which rows belong to whom.
    const allowed = [
      'lib/core/storage/backend_key.dart', // the definition itself
      'lib/core/content_source/content_source.dart', // the door
    ];
    final offenders = <String>[];
    for (final file in dartFilesUnder('lib')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      if (allowed.any((suffix) => path.endsWith(suffix))) continue;
      for (final (index, line) in file.readAsLinesSync().indexed) {
        if (line.contains('backendKeyOf(')) {
          offenders.add('$path:${index + 1}: ${line.trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'call nowaveNamespaceFor(origin) (or contentSourceNamespaceFor) so '
          'the namespace keeps one owner. Offenders:\n${offenders.join('\n')}',
    );
  });

  test('the scan still sees its scope', () {
    expect(dartFilesUnder('lib').length, greaterThan(50));
    expect(
      _modeComparison.hasMatch(
        '  if (serviceLocator<StartupMode>() == StartupMode.localOnly) return;',
      ),
      isTrue,
    );
    expect(
      _declaredCapabilities(['  final bool remoteRoutes;', '  int x = 1;']),
      ['remoteRoutes'],
    );
  });
}

/// A comparison of the launch mode. Deliberately narrow: naming the type in a
/// doc comment or registering it is how the mode is *meant* to be used.
final RegExp _modeComparison = RegExp(r'[!=]=\s*StartupMode\.');

/// The capability field names declared in `content_source.dart`.
List<String> _declaredCapabilities(List<String> lines) {
  final pattern = RegExp(r'^\s*final bool ([A-Za-z_][A-Za-z0-9_]*)\s*;$');
  return [
    for (final line in lines)
      if (pattern.firstMatch(line) case final match?) match.group(1)!,
  ];
}

/// Whether [declaring] - minus its own declaration - mentions [declared].
bool _readOutside({required String declared, required String declaring}) {
  for (final file in dartFilesUnder('lib')) {
    final path = file.path.replaceAll(Platform.pathSeparator, '/');
    if (path.endsWith(declaring)) continue;
    if (file.readAsLinesSync().any((line) => line.contains('.$declared'))) {
      return true;
    }
  }
  return false;
}
