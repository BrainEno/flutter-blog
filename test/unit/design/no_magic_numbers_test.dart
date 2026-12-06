import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Numbers a screen should have taken from the design tokens.
///
/// The design system only holds if pages stop re-deciding their own gaps,
/// sizes, opacities and icon widths. The token file is easy to write and easy
/// to ignore, so this test turns the rule into a gate: a literal may only go
/// away, never appear. It scans for the shapes screens actually write -
/// `SizedBox(height: 8)`, `EdgeInsets.all(16)`, `Wrap(spacing: 12)`, a
/// hard-coded `BorderSide` width - and ignores `0`, which is a reset rather
/// than a measurement.
///
/// The scan used to cover five shapes and nothing else, which meant `Icon(
/// size: 18)`, `Container(width: 36)`, `Size(48, 48)`, `withAlpha(55)` and
/// `Divider(height: 1)` walked straight past a gate that was otherwise
/// absolute. A guard that is narrower than the rule it guards is worse than no
/// guard: it says "the design system holds" about a tree that does not. Every
/// shape below is a shape a page in this repository actually wrote.
///
/// The budget used to be the frozen state of the tree when the gate landed
/// (358 literals). It is empty now: every screen reads a token, so the gate is
/// absolute - one literal anywhere fails, and the fix is to use a token, not to
/// raise the number. A genuine exception (an optical offset, a one-off glyph
/// size) is allowed on the line itself, where a reviewer cannot miss it:
///
/// ```dart
/// const SizedBox(height: 2), // design-token-ok: baseline nudge
/// ```
///
/// The marker has to sit on the line that carries the number: the scan drops
/// that line, so a marker above a multi-line `EdgeInsets` excuses nothing.
/// Never add one to make a number pass - it is the place to write down why the
/// number is not a step of the scale.
///
/// Line height (`TextStyle(height:)`) is deliberately *not* covered. Leading
/// is a property of the text, not of the spacing scale, and folding it in
/// would make the rule unexplainable: a reader would have to learn which
/// numbers count and which do not. It deserves its own rule, if it gets one.
void main() {
  /// Files whose whole job is the design system must not contain any.
  const strict = ['core/design/', 'core/common/widgets/', 'core/theme/'];

  /// Empty on purpose: see the note at the top of this file.
  const budget = <String, int>{};

  // Paths are relative to `lib/`, which keeps the budget readable.
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => file.path.replaceAll(Platform.pathSeparator, '/'))
          .map((path) => path.replaceFirst('lib/', ''))
          .where((path) => path.endsWith('.dart'))
          .toList()
        ..sort();

  test('the design system itself has no spacing literals', () {
    final offenders = <String>[];
    for (final path in files) {
      if (!strict.any(path.startsWith)) continue;
      final count = _spacingLiterals(File('lib/$path').readAsStringSync());
      if (count > 0) offenders.add('$path ($count)');
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Design-system files must read every number from design_tokens.dart; '
          'found spacing literals in: ${offenders.join(', ')}',
    );
  });

  test('no file gained spacing literals', () {
    final grown = <String>[];
    final current = <String, int>{};
    for (final path in files) {
      final count = _spacingLiterals(File('lib/$path').readAsStringSync());
      if (count == 0) continue;
      current[path] = count;
      final allowed = budget[path] ?? 0;
      if (count > allowed) grown.add('$path: $count (budget $allowed)');
    }
    expect(
      grown,
      isEmpty,
      reason:
          'Spacing literals may only be replaced by tokens, never added. '
          'These files grew: ${grown.join(', ')}',
    );
  });

  test('the remaining literals only shrink', () {
    var total = 0;
    for (final path in files) {
      total += _spacingLiterals(File('lib/$path').readAsStringSync());
    }
    // Lower this when a page is migrated; never raise it.
    const ceiling = 0;
    expect(
      total,
      lessThanOrEqualTo(ceiling),
      reason:
          'The tree has $total spacing literals, more than the $ceiling it had '
          'when the gate landed. Use NoWaveSpacing or mark the line with '
          '`design-token-ok`.',
    );
  });

  test('the budget does not point at deleted files', () {
    final missing = budget.keys.where(
      (path) => !File('lib/$path').existsSync(),
    );
    expect(missing, isEmpty, reason: 'Drop these from the budget: $missing');
  });

  test('every rule can still see its own shape', () {
    // A rule nobody exercises is a rule that quietly stopped biting: the
    // scanner could match nothing at all and the tree would stay green. Each
    // sample below is the exact shape its rule is meant to catch, so a rule
    // that stops matching fails here instead of failing to fail.
    const samples = <String, String>{
      'SizedBox width': 'const SizedBox(width: 8)',
      'SizedBox square': 'const SizedBox.square(size: 8)',
      'EdgeInsets': 'const EdgeInsets.all(8)',
      'named spacing': 'const Wrap(spacing: 12)',
      'BorderSide width': 'const BorderSide(width: 1)',
      'Icon size': 'const Icon(Icons.close, size: 18)',
      'Container width': 'const Container(width: 36)',
      'Container height': 'const Container(height: 4)',
      'Size': 'const Size(48, 48)',
      'withAlpha': 'final c = scheme.onSurface.withAlpha(100);',
      'withAlpha ratio':
          'final c = scheme.onSurface.withAlpha((0.35 * 255).toInt());',
      'Divider height': 'const Divider(height: 1)',
      'Divider thickness': 'const Divider(thickness: 1)',
      'constraint maximum': 'const BoxConstraints(maxWidth: 560)',
    };

    for (final rule in _rules) {
      final sample = samples[rule.name];
      expect(
        sample,
        isNotNull,
        reason: 'the rule "${rule.name}" has no sample to prove it works',
      );
      expect(
        _literalsIn(sample!, <_Rule>[rule]),
        greaterThan(0),
        reason: 'the rule "${rule.name}" does not see its own shape',
      );
    }
    expect(
      samples.length,
      _rules.length,
      reason:
          'every rule needs exactly one sample; a leftover sample points '
          'at a rule that was renamed or removed',
    );
  });
}

/// One rule of the scan: a name a failure message can point at, and the
/// pattern that finds the numbers.
class _Rule {
  const _Rule(this.name, this.pattern);

  final String name;
  final RegExp pattern;
}

/// Counts non-zero numbers used as spacing, insets, gaps or border widths.
///
/// Deliberately textual: it reads the source the way a reviewer does. A number
/// is therefore one of three things - a token, a named constant with its own
/// doc comment, or a `design-token-ok` line saying why it is neither.
int _spacingLiterals(String source) => _literalsIn(source, _rules);

/// The same count, but over a chosen set of rules. The reverse assertions use
/// it to prove one rule at a time, so a rule cannot hide behind another.
int _literalsIn(String source, List<_Rule> rules) {
  final lines = source
      .split('\n')
      .where(
        (line) =>
            !line.trimLeft().startsWith('//') &&
            !line.contains('design-token-ok'),
      )
      .join('\n');
  var total = 0;
  for (final rule in rules) {
    for (final match in rule.pattern.allMatches(lines)) {
      for (final number in _number.allMatches(match.group(1)!)) {
        if (double.parse(number.group(0)!) != 0) total++;
      }
    }
  }
  return total;
}

final _number = RegExp(r'[0-9]+(?:\.[0-9]+)?');

final _rules = <_Rule>[
  _Rule(
    'SizedBox width',
    RegExp(r'SizedBox\s*\(\s*(?:width|height):\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'SizedBox square',
    RegExp(r'SizedBox\.square\s*\(\s*size:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'EdgeInsets',
    RegExp(
      r'EdgeInsets(?:Geometry)?\.(?:all|only|symmetric|fromLTRB)\(([^)]*)\)',
    ),
  ),
  _Rule(
    'named spacing',
    RegExp(
      r'\b(?:gap|spacing|runSpacing|crossAxisSpacing|mainAxisSpacing|space):'
      r'\s*([0-9]+(?:\.[0-9]+)?)',
    ),
  ),
  _Rule(
    'BorderSide width',
    RegExp(r'BorderSide\([^)]*\bwidth:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'Icon size',
    RegExp(r'\bIcon\s*\([^)]*?\bsize:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'Container width',
    RegExp(r'\bContainer\s*\([^)]*?\bwidth:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'Container height',
    RegExp(r'\bContainer\s*\([^)]*?\bheight:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'Size',
    RegExp(
      r'\bSize\s*\(\s*([0-9]+(?:\.[0-9]+)?)\s*,\s*[0-9]+(?:\.[0-9]+)?\s*\)',
    ),
  ),
  _Rule('withAlpha', RegExp(r'\.withAlpha\s*\(\s*([0-9]+(?:\.[0-9]+)?)\s*\)')),
  _Rule(
    'withAlpha ratio',
    RegExp(
      r'\.withAlpha\s*\(\s*\(\s*([0-9.]+)\s*\*\s*255\s*\)'
      r'\s*\.toInt\(\)\s*\)',
    ),
  ),
  _Rule(
    'Divider height',
    RegExp(r'\bDivider\s*\([^)]*?\bheight:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'Divider thickness',
    RegExp(r'\bDivider\s*\([^)]*?\bthickness:\s*([0-9]+(?:\.[0-9]+)?)'),
  ),
  _Rule(
    'constraint maximum',
    // Only the constraints a widget lays out with, and only the maximum.
    //
    // `pickImage(maxWidth: 1920)` asks the platform for a picture of at
    // most that many pixels, which is a sampling decision and not a layout
    // one - it belongs to the image pipeline, not to the design tokens.
    //
    // The minimum is deliberately not covered. A minimum is nearly always a
    // size that fits the content rather than a step on the scale: a badge
    // wide enough for one digit, an icon's own box, a field tall enough to
    // show a line of text. Those are optical decisions about that widget,
    // they are all different numbers, and putting each of them in the token
    // table would fill it with names no reader would use. A maximum is the
    // other thing: the width a column stops at, the height an image stops
    // at, the height a field stops growing at - a layout decision that
    // another page has to agree with.
    RegExp(
      r'\bBoxConstraints\s*\([^)]*?\bmax(?:Width|Height):\s*'
      r'([0-9]+(?:\.[0-9]+)?)',
    ),
  ),
];
