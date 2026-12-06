import 'dart:io';

import 'package:belog/core/config/app_limits.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/source_files.dart';

/// Keeps every page size and row cap in one place (#425).
///
/// `AGENTS.md` says a page size or row cap lives in
/// `lib/core/config/app_limits.dart` and that call sites read the constant.
/// That rule was true and useless at the same time: twenty-six limits lived
/// in `lib/features/**` instead, each next to the code that used it, each
/// spelled its own number. A reader who follows the rule writes a new limit
/// in `AppLimits`; a reader who follows the precedent writes the next one in
/// the feature file. The precedent is the louder voice, so the rule eroded.
///
/// The scan therefore has two halves, and both matter:
///
///   * a **number** may not appear in a feature file. A limit is either
///     `AppLimits.<name>` or one of the exceptions listed below, and the
///     exceptions say why they are component parameters rather than
///     configuration;
///   * an **alias** is allowed to keep the old public name, because
///     `kCategoryPageSize` is imported by a dozen files and by tests. The
///     alias must still point at `AppLimits`, so the value has exactly one
///     home even though the name lives in two places.
///
/// The alias half is what makes the migration possible without a flag day:
/// the number moves to `AppLimits` first, the name follows when the call
/// sites are ready.
void main() {
  /// The two numbers that stay where they are, and why.
  ///
  /// They are component parameters, not configuration: neither is a page size
  /// the client asks the server for, and neither is a cap on how much of
  /// something is stored. Moving them to `AppLimits` would say "the server
  /// decides this", which is not true of either.
  const componentParameters = <String, String>{
    'features/blog/presentation/editor/editor_app_bar.dart':
        '_focusSwitchInBarMinWidth is a layout breakpoint: below it the '
        'focus-mode switch moves into the overflow menu.',
    'features/blog/presentation/editor/editor_summary_field.dart':
        '_counterVisibleFrom is the point at which the character counter '
        'becomes worth showing.',
  };

  /// A top-level `const int name = <number>;` - a limit written where it is
  /// used.
  ///
  /// The pattern deliberately stops at the first `;` on the line and only
  /// accepts a plain number, so a constant that reads another constant
  /// (`= AppLimits.x`) is not a hit. That is the shape the migration
  /// produces, and it must not be flagged.
  final literalLimit = RegExp(
    r'^const\s+(?:int|double)\s+(\w+)\s*=\s*(-?[0-9]+(?:\.[0-9]+)?)\s*;',
    multiLine: true,
  );

  /// A top-level `const int name = AppLimits.<entry>;` - an alias that keeps
  /// the old name while the value lives in one place.
  final alias = RegExp(
    r'^const\s+(?:int|double)\s+(\w+)\s*=\s*AppLimits\.(\w+)\s*;',
    multiLine: true,
  );

  final featureFiles =
      dartFilesUnder('lib/features')
          .map((file) => file.path.replaceAll(Platform.pathSeparator, '/'))
          .map((path) => path.replaceFirst('lib/', ''))
          .toList()
        ..sort();

  /// Every file the library is made of, for the checks that are about the
  /// shape of the code rather than about one feature.
  final libraryFiles =
      dartFilesUnder('lib')
          .map((file) => file.path.replaceAll(Platform.pathSeparator, '/'))
          .toList()
        ..sort();

  /// The names `AppLimits` actually offers, read from the file itself so the
  /// scan cannot pass against a constant that was renamed.
  final appLimits = File('lib/core/config/app_limits.dart').readAsStringSync();
  final declared = RegExp(
    r'static\s+const\s+(?:int|double)\s+(\w+)\s*=',
  ).allMatches(appLimits).map((match) => match.group(1)!).toSet();

  test('the limits live in AppLimits, not in the feature files', () {
    final offenders = <String>[];
    for (final path in featureFiles) {
      final source = File('lib/$path').readAsStringSync();
      for (final match in literalLimit.allMatches(source)) {
        final name = match.group(1)!;
        if (componentParameters.containsKey(path)) continue;
        offenders.add('$path: $name = ${match.group(2)}');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'These limits are written where they are used. A page size or row '
          'cap belongs in lib/core/config/app_limits.dart, and the call site '
          'reads AppLimits.<name>: ${offenders.join(', ')}',
    );
  });

  test('every alias points at a constant AppLimits really has', () {
    // An alias to a name that does not exist is a compile error; one that
    // exists but means something else is a silent drift. Both are worth
    // catching before CI does.
    final broken = <String>[];
    final aliases = <String, String>{};
    for (final path in featureFiles) {
      final source = File('lib/$path').readAsStringSync();
      for (final match in alias.allMatches(source)) {
        final local = match.group(1)!;
        final target = match.group(2)!;
        aliases[local] = target;
        if (!declared.contains(target)) {
          broken.add('$path: $local -> AppLimits.$target (no such entry)');
        }
      }
    }
    expect(
      broken,
      isEmpty,
      reason:
          'These aliases point at nothing: ${broken.join(', ')}. Add the entry '
          'to AppLimits or fix the name.',
    );
    // There is deliberately no floor on how many aliases exist. The number
    // only ever goes down - an alias is a name kept while its call sites
    // move, and a call site that has moved needs no alias - so a floor would
    // fail the tree for doing the right thing. The scan's ability to see an
    // alias is asserted by the fixture in the test below instead.
    expect(
      aliases.keys.every((name) => name.isNotEmpty),
      isTrue,
      reason: 'an alias was found with no name',
    );
  });

  test('the two component parameters are still where they were', () {
    // The exception list is a closed list, so a file that stops needing an
    // exception has to say so - otherwise the exception outlives its reason.
    // The check is per constant name, not per file: a file that gains a
    // second literal limit has to say why that one is a component parameter
    // too.
    const expected = {
      'features/blog/presentation/editor/editor_app_bar.dart': {
        '_focusSwitchInBarMinWidth',
      },
      'features/blog/presentation/editor/editor_summary_field.dart': {
        '_counterVisibleFrom',
      },
    };
    final stale = <String>[];
    for (final entry in componentParameters.entries) {
      final path = 'lib/${entry.key}';
      if (!File(path).existsSync()) {
        stale.add('${entry.key}: the file is gone');
        continue;
      }
      final source = File(path).readAsStringSync();
      final found = literalLimit
          .allMatches(source)
          .map((match) => match.group(1)!)
          .toSet();
      for (final name in found.difference(expected[entry.key]!)) {
        stale.add('${entry.key}: $name is a literal limit without a reason');
      }
      for (final name in expected[entry.key]!.difference(found)) {
        stale.add('${entry.key}: $name is gone, so the exception is stale');
      }
    }
    expect(
      stale,
      isEmpty,
      reason:
          'These exceptions no longer describe the code. Delete the entry if '
          'the constant moved, and give a new literal limit its own reason: '
          '${stale.join(', ')}',
    );
  });

  test('a limit is interpolated whole, not as a type name', () {
    // Dart's short interpolation form takes a plain identifier: `'$name'`.
    // It does not chain a member, so `'$AppLimits.articleListLimit'` inserts
    // the type's own name and then the text `.articleListLimit`: the request
    // asks the server for a limit of "AppLimits.articleListLimit" and the
    // server answers with something else. Nothing complains - a class name
    // is a valid expression, so the compiler is happy and the analyzer says
    // nothing - which is why the mistake survived review and reached the
    // wire.
    //
    // The fix is the braced form, `'${AppLimits.articleListLimit}'`, and the
    // scan is what keeps it fixed.
    final typeInterpolation = RegExp(r'''['"]\$[A-Z][A-Za-z0-9_]*''');
    final offenders = <String>[];
    for (final path in libraryFiles) {
      final source = File(path).readAsStringSync();
      for (final match in typeInterpolation.allMatches(source)) {
        offenders.add('$path: ${match.group(0)}');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'These strings interpolate a type name instead of a value. '
          "'\$name' takes a plain identifier only; write the member inside "
          "braces - '\${AppLimits.articleListLimit}' - or call .toString() "
          'on the constant: ${offenders.join(', ')}',
    );
  });

  test('the scan can still see both shapes', () {
    // A gate that matches nothing is worse than no gate: it says the rule
    // holds about a tree it never looked at.
    expect(
      literalLimit.hasMatch('const int kWhatever = 42;'),
      isTrue,
      reason: 'the literal limit pattern stopped matching',
    );
    expect(
      literalLimit.hasMatch('const int kWhatever = AppLimits.whatever;'),
      isFalse,
      reason: 'an alias must not be counted as a literal',
    );
    expect(
      alias.hasMatch('const int kWhatever = AppLimits.whatever;'),
      isTrue,
      reason: 'the alias pattern stopped matching',
    );
    expect(
      RegExp(
        r'''['"]\$[A-Z][A-Za-z0-9_]*''',
      ).hasMatch("'limit': '\$AppLimits.articleListLimit'"),
      isTrue,
      reason: 'the type-interpolation pattern stopped matching',
    );
    expect(
      RegExp(r'''['"]\$[A-Z][A-Za-z0-9_]*''').hasMatch("'\$kBlogPageSize'"),
      isFalse,
      reason: 'a plain identifier must not be counted as a type',
    );
    expect(
      declared.length,
      greaterThanOrEqualTo(30),
      reason: 'AppLimits only declares ${declared.length} constants',
    );
  });

  test('the two popular-order bounds are the same number', () {
    // The author's popular list and the home feed's popular list are bounded
    // by the same server constant. They are two entries rather than one
    // because they are two different routes a reader may compare, so the
    // check that they still agree lives here.
    final values = <String, int>{};
    final declaration = RegExp(r'static\s+const\s+int\s+(\w+)\s*=\s*(\d+)\s*;');
    for (final match in declaration.allMatches(appLimits)) {
      values[match.group(1)!] = int.parse(match.group(2)!);
    }
    expect(
      values['authorPopularMaxOffset'],
      values['popularFeedMaxOffset'],
      reason:
          'the two popular-order bounds disagree; they mirror one server '
          'constant (MAX_ARTICLE_OFFSET_POPULAR) and must not drift apart',
    );
  });

  test('the two taxonomy page sizes are the same number', () {
    // A category's articles and a tag's articles are the same endpoint with
    // the same default limit, and the "there may be more" check reads this
    // number. They were two values that agreed by accident, and changing one
    // would not have changed the other (#428).
    //
    // The values are read rather than parsed out of the source, because the
    // aliases are written as references to the shared constant and a reader
    // of the file cannot tell by eye whether they still agree.
    expect(
      AppLimits.categoryPageSize,
      AppLimits.tagPageSize,
      reason:
          'the two taxonomy page sizes disagree; they are one endpoint and '
          'must not drift apart',
    );
    expect(
      AppLimits.taxonomyPageSize,
      AppLimits.tagPageSize,
      reason:
          'the shared taxonomy page size and the tag page size disagree; '
          'they must be one number',
    );
  });
}
