import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_files.dart';

/// The rules that keep the source layer from decaying into the thing it
/// replaced, all of them ADR 0002/0003/0009/0010 with a scan behind them:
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
/// 3. The namespace derivation has one caller set, no store re-derives or
///    normalizes an origin for itself, and the composition root hands every
///    store the same expression (ADR 0002, ADR 0009).
/// 4. A `domain/` file may not name a source's session types - neither the
///    fence itself nor anything else under `core/nowave/`. Both lists are
///    ratchets in both directions, so a shard that finishes a file has to say
///    so here (ADR 0010).
///
/// All are freeze-not-migrate in the same shape as
/// `test/unit/design/component_usage_guard_test.dart`: they fail on new
/// violations and on speculative declarations, so the layer cannot be half-built.
/// The last test pins the fingerprints the scans match on, because a guard that
/// stopped matching is indistinguishable from a rule that passed.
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
    //
    // `nowaveNamespaceFor` is scanned alongside it because that is the door the
    // stores are supposed to call through, and the stores no longer call it at
    // all: they take a finished `namespace` (ADR 0002), so the only readers
    // left are the registry and the composition root. A new caller of either
    // name is a new place where a row's scope gets decided.
    const allowed = [
      'lib/core/storage/backend_key.dart', // the definition itself
      'lib/core/content_source/content_source.dart', // the door
      'lib/di/dependency_context.dart', // the one reader for storage
    ];
    final offenders = <String>[];
    for (final file in dartFilesUnder('lib')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      if (allowed.any((suffix) => path.endsWith(suffix))) continue;
      for (final (index, line) in file.readAsLinesSync().indexed) {
        if (line.contains('backendKeyOf(') ||
            line.contains('nowaveNamespaceFor(')) {
          offenders.add('$path:${index + 1}: ${line.trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'take the namespace from DependencyContext.storageNamespace (or ask '
          'the registry) so it keeps one owner. Offenders:\n'
          '${offenders.join('\n')}',
    );
  });

  test('no store normalizes an origin for itself', () {
    // The rule's *copy*, not its caller, is what this guard could not see:
    // `SqliteProfileCache` used to hold a private `_normalizeBackend(Uri)` that
    // built the key by hand. It never mentioned `backendKeyOf`, so the scan
    // above passed while a second truth about row scope sat in the data layer -
    // one that also threw `StateError` where the rule throws `ArgumentError`.
    // Reading a URI's origin and trimming a trailing slash is that copy's
    // fingerprint, and it is the shape this scan looks for.
    final offenders = <String>[];
    for (final file in dartFilesUnder('lib')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      // Scoped to the layer that builds a storage key: the shared database
      // folder and the feature data sources. Reading a URI's origin to decide
      // whether two URLs are the same site (`core/network`, `article_resource_url`)
      // is a different job and stays legal.
      final buildsKeys =
          path.contains('/lib/core/storage/') ||
          (path.contains('/lib/features/') && path.contains('/data/'));
      if (!buildsKeys) continue;
      // The rule itself trims a trailing slash; that is the copy's source.
      if (path.endsWith('lib/core/storage/backend_key.dart')) continue;
      for (final (index, line) in file.readAsLinesSync().indexed) {
        if (_handRolledNamespace.hasMatch(line)) {
          offenders.add('$path:${index + 1}: ${line.trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'the data layer takes a namespace; it does not compute one. Anything '
          'that needs a scope gets DependencyContext.storageNamespace. '
          'Offenders:\n${offenders.join('\n')}',
    );
  });

  test('the composition root hands every store the same expression', () {
    // The other half of the same rule. A store that cannot derive a namespace
    // is only honest if the wiring gives it the one the registry publishes - a
    // module passing a literal, or `context.apiBaseUrl.toString()`, would keep
    // every store-level test green while quietly splitting one backend's rows.
    final offenders = <String>[];
    for (final file in dartFilesUnder('lib/di')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      if (path.endsWith('lib/di/dependency_context.dart')) continue;
      for (final (index, line) in file.readAsLinesSync().indexed) {
        final given = _namespaceArgument.firstMatch(line);
        if (given == null) continue;
        final value = given.group(1)!.trim();
        if (value != 'context.storageNamespace' &&
            value != 'storageNamespace') {
          offenders.add('$path:${index + 1}: ${line.trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'pass `namespace: context.storageNamespace`; that getter is where '
          'the namespace is decided. Offenders:\n'
          '${offenders.join('\n')}',
    );
  });

  test('a domain signature does not name a source session type', () {
    // P0-4, one interface family at a time (ADR 0010): a domain file that
    // imports `NowaveSessionFence` has written one backend into the layer meant
    // to be source-neutral, and every later source then needs a parallel
    // signature instead of issuing its own `WriteScope`.
    //
    // Eleven files left this list in the second shard; every repository
    // interface and usecase that only *carried* a fence now carries a scope.
    // What is left is the Notion group, and it is left for a reason that is not
    // size: `NotionImportRepositoryImpl` hands the token to `NotionImportPlan`,
    // which reads `userId` and `generation` to decide whether a preview plan is
    // still the plan for *this* session. Widening that pair without deciding what
    // scope equality means would move the read into a `WriteScope` getter - the
    // second source's identity model, guessed. The list stays a ratchet in both
    // directions: a new file that imports the fence fails, and a shard that frees
    // one has to delete it here.
    const stillNamingTheFence = {
      'lib/features/blog/domain/notion_export/notion_export.dart',
      'lib/features/blog/domain/notion_import/notion_image_upload.dart',
      'lib/features/blog/domain/notion_import/notion_import.dart',
      'lib/features/blog/domain/notion_import/notion_import_plan.dart',
    };
    final found = <String>{};
    for (final file in dartFilesUnder('lib/features')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      if (!path.contains('/domain/')) continue;
      final lines = file.readAsLinesSync();
      if (lines.any(
        (line) => line.contains('core/nowave/nowave_session_fence'),
      )) {
        found.add(path);
      }
    }

    final added = found.difference(stillNamingTheFence).toList()..sort();
    expect(
      added,
      isEmpty,
      reason:
          'a domain signature takes WriteScope, and the source type belongs in '
          'its own data layer, which claims the scope back with '
          'NowaveSessionFence.from. Offenders:\n${added.join('\n')}',
    );
    final stale = stillNamingTheFence.difference(found).toList()..sort();
    expect(
      stale,
      isEmpty,
      reason:
          'these files no longer import the fence, so the ratchet is stale - '
          'delete them from the list, which is the point of having one: '
          '${stale.join(', ')}',
    );
    expect(
      found,
      isNotEmpty,
      reason: 'the scan found none of the listed files, so it is not scanning',
    );
  });

  test('a domain file does not lean on another nowave abstraction', () {
    // The fence is not the only no-wave type a domain file could reach for, and
    // a rule that names one file is a rule about that file. This is the same
    // ratchet widened to everything under `core/nowave/`, because the second
    // shard found one by reading the tree instead of the plan: `CreateComment`
    // holds a `NowaveSessionIdentity`, so a signature nobody flagged still
    // required the no-wave session layer.
    //
    // It stays listed rather than fixed mid-shard. The comment bloc subscribes to
    // `identityChanges` and compares `activeUserId` / `sessionGeneration` after
    // every await; that is a *read* of the source's identity model, and giving it
    // a source-neutral name before a second remote source exists is the guessing
    // ADR 0009 refuses. The way out is wiring, not abstraction: hand the identity
    // to the bloc at the composition root and let the usecase forget it.
    const alsoNamedByDomain = {
      'lib/features/blog/domain/usecase/comment.dart',
    };
    final seen = <String>{};
    final other = <String>{};
    for (final file in dartFilesUnder('lib/features')) {
      final path = file.path.replaceAll(Platform.pathSeparator, '/');
      if (!path.contains('/domain/')) continue;
      for (final line in file.readAsLinesSync()) {
        if (!line.contains("package:belog/core/nowave/")) continue;
        seen.add(path);
        if (_nowaveImport.hasMatch(line)) other.add(path);
      }
    }

    final added = other.difference(alsoNamedByDomain).toList()..sort();
    expect(
      added,
      isEmpty,
      reason:
          'a domain file may thread an opaque WriteScope and nothing else from '
          'one source; naming another of its types in the domain needs the '
          'reason this list carries. Offenders:\n${added.join('\n')}',
    );
    final stale = alsoNamedByDomain.difference(other).toList()..sort();
    expect(
      stale,
      isEmpty,
      reason:
          'these files stopped importing another nowave type, so the list is '
          'stale - delete them, which is the point of having one: '
          '${stale.join(', ')}',
    );
    expect(
      seen,
      isNotEmpty,
      reason: 'the scan matched no import at all, so it is not scanning',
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
    // The fingerprint has to keep matching the shape it was written for, or
    // the rule above passes because it forgot how to see.
    expect(
      _handRolledNamespace.hasMatch("    return '\${uri.origin}\$path';"),
      isTrue,
    );
    expect(_handRolledNamespace.hasMatch("    uri.path.endsWith('/')"), isTrue);
    expect(
      _namespaceArgument
          .firstMatch('        namespace: context.storageNamespace,')
          ?.group(1),
      'context.storageNamespace',
    );
    expect(
      _namespaceArgument.hasMatch(
        '      SqliteBlogDraftStore(db, namespace: namespace),',
      ),
      isFalse,
      reason: '一行两个参数时这条扫描会漏，所以构造点必须逐行——钉住这个前提',
    );
    expect(
      _declaredCapabilities(['  final bool remoteRoutes;', '  int x = 1;']),
      ['remoteRoutes'],
    );
    // The widened ratchet has to keep the fence apart from everything else
    // named `core/nowave/`: matching both would double-count the Notion files,
    // matching neither would free every other abstraction in the domain.
    expect(
      _nowaveImport.hasMatch(
        "import 'package:belog/core/nowave/session/session_identity.dart';",
      ),
      isTrue,
    );
    expect(
      _nowaveImport.hasMatch(
        "import 'package:belog/core/nowave/nowave_session_fence.dart';",
      ),
      isFalse,
    );
  });
}

/// A comparison of the launch mode. Deliberately narrow: naming the type in a
/// doc comment or registering it is how the mode is *meant* to be used.
final RegExp _modeComparison = RegExp(r'[!=]=\s*StartupMode\.');

/// A store construction receiving a namespace (one argument per line, which is
/// how `dart format` leaves every one of them).
final RegExp _namespaceArgument = RegExp(r'^\s*namespace:\s*([^,]+),?$');

/// A hand-rolled namespace: reading `.origin` off a `Uri`, or trimming a
/// trailing slash off a path - the two halves of the rule `backendKeyOf` owns.
final RegExp _handRolledNamespace = RegExp(r'\.origin\b|endsWith\(.?/.?\)');

/// A domain import of any no-wave abstraction except the fence, which the rule
/// above owns - so a file is never counted by both ratchets.
final RegExp _nowaveImport = RegExp(
  r"^import 'package:belog/core/nowave/(?!nowave_session_fence)[^']*\.dart';$",
);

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
