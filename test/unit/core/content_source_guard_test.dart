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
    // Four blog repositories are fenced by the opaque scope now. The list is a
    // ratchet in both directions: a new file that imports the fence fails, and a
    // shard that frees one has to delete it here - so the list cannot quietly stop
    // matching the tree, and "the scan still sees its scope" is proved by the
    // last expect rather than asserted.
    const stillNamingTheFence = {
      'lib/features/auth/domain/repository/account_editorial_repository.dart',
      'lib/features/blog/domain/notion_export/notion_export.dart',
      'lib/features/blog/domain/notion_import/notion_image_upload.dart',
      'lib/features/blog/domain/notion_import/notion_import.dart',
      'lib/features/blog/domain/notion_import/notion_import_plan.dart',
      'lib/features/blog/domain/usecase/comment.dart',
      'lib/features/blog/domain/usecase/update_blog.dart',
      'lib/features/blog/domain/usecase/upload_article_image.dart',
      'lib/features/blog/domain/usecase/upload_blog.dart',
      'lib/features/messages/domain/repositories/message_repository.dart',
      'lib/features/notifications/domain/repositories/notification_repository.dart',
      'lib/features/user/domain/repositories/account_session_repository.dart',
      'lib/features/user/domain/repositories/user_repository.dart',
      'lib/features/user/domain/usecases/edit_user_usecase.dart',
      'lib/features/user/domain/usecases/get_user_media_library_page.dart',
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
