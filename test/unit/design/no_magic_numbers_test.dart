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
/// The scan had a second, quieter problem: it read each shape as plain text
/// and stopped at the first closing parenthesis. `BorderSide(color:
/// Theme.of(context).dividerColor, width: 3)` ends its argument list twice,
/// so the old pattern never reached the `width:` behind it - the one bare
/// number left in `lib/` was hiding in exactly that shape. So the rules now
/// walk over one level of nested call ([_arguments]), which is enough for the
/// shapes pages write and no more: a `width:` that belongs to a *different*
/// widget inside the argument is still not this rule's business.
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
    //
    // A rule may have more than one sample when the shape it guards is
    // written in more than one way - the tap-target floor is a `Size(...)` in
    // one page and a `math.max(...)` in another, and a guard that only knew
    // the first one would be a guard with a hole in it.
    const samples = <String, List<String>>{
      'SizedBox width': [
        'const SizedBox(width: 8)',
        // Not the first named argument: the old pattern stopped looking as
        // soon as it had read one argument.
        'const SizedBox(child: Text("x"), height: 8)',
      ],
      'SizedBox square': [
        // `dimension`, not `size`: that is the parameter this widget has.
        'const SizedBox.square(dimension: 8)',
      ],
      'EdgeInsets': [
        'const EdgeInsets.all(8)',
        'const EdgeInsets.only(left: 8, right: 16)',
      ],
      'named spacing': ['const Wrap(spacing: 12)'],
      'BorderSide width': [
        'const BorderSide(width: 1)',
        // The colour argument closes a parenthesis of its own, so the width
        // is only reachable by a rule that walks over nested calls.
        'BorderSide(color: Theme.of(context).dividerColor, width: 3)',
      ],
      'Icon size': [
        'const Icon(Icons.close, size: 18)',
        'Icon(icon, color: c, size: 18)',
      ],
      'Container width': ['const Container(width: 36)'],
      'Container height': ['const Container(height: 4)'],
      'Size': [
        'const Size(48, 48)',
        // A trailing comma is how the formatter writes it when the arguments
        // do not fit on one line.
        'const Size(48, 48,)',
      ],
      'Size square': ['const Size.square(48)'],
      'minimumSize': [
        'minimumSize: const Size(48, 48)',
        // The other way a page writes the same floor: the content's own size
        // wins, but never below the tap target.
        'minimumSize: Size(math.max(48.0, width), math.max(48.0, height)),',
      ],
      'withAlpha': [
        'final c = scheme.onSurface.withAlpha(100);',
        'final c = scheme.onSurface.withAlpha(100,);',
      ],
      'withAlpha ratio': [
        'final c = scheme.onSurface.withAlpha((0.35 * 255).toInt());',
      ],
      'Divider height': ['const Divider(height: 1)'],
      'Divider thickness': ['const Divider(thickness: 1)'],
      'constraint maximum': ['const BoxConstraints(maxWidth: 560)'],
    };

    for (final rule in _rules) {
      final shapes = samples[rule.name];
      expect(
        shapes,
        isNotNull,
        reason: 'the rule "${rule.name}" has no sample to prove it works',
      );
      for (final shape in shapes!) {
        expect(
          _offendersIn(shape, <_Rule>[rule]),
          isNotEmpty,
          reason: 'the rule "${rule.name}" does not see its own shape: $shape',
        );
      }
    }
    expect(
      samples.length,
      _rules.length,
      reason:
          'every rule needs exactly one entry; a leftover entry points '
          'at a rule that was renamed or removed',
    );
    for (final name in samples.keys) {
      expect(
        _rules.any((rule) => rule.name == name),
        isTrue,
        reason: 'the sample "$name" belongs to no rule',
      );
    }
  });

  test('the tap-target floor is seen in every shape it is written in', () {
    // The 48pt floor is the one number a page must never write down, and it
    // is written in three shapes: a plain `Size`, a `Size` whose second
    // argument is the floor, and a `math.max` that keeps the content's size
    // but not below the floor. A guard that knew only the first one would
    // have passed the tree this repository had.
    expect(
      _offendersIn('const Size(48, 48)', <_Rule>[_byName('Size')]),
      hasLength(2),
    );
    expect(
      _offendersIn('minimumSize: const Size(48, 48)', <_Rule>[
        _byName('minimumSize'),
      ]),
      hasLength(2),
    );
    expect(
      _offendersIn(
        'minimumSize: Size(math.max(48.0, width), math.max(48.0, height)),',
        <_Rule>[_byName('minimumSize')],
      ),
      hasLength(2),
    );
    // The same floor written as a token is not a literal at all.
    expect(
      _offendersIn(
        'minimumSize: Size(math.max(NoWaveSizes.tapTarget, width), '
        'math.max(NoWaveSizes.tapTarget, height)),',
        <_Rule>[_byName('minimumSize')],
      ),
      isEmpty,
    );
  });

  test('a reset is not a measurement', () {
    // `withAlpha(0)` is a colour reset - fully transparent, "no line here" -
    // and not one of the opacity tiers, so it is the one number the scan
    // lets through. The same goes for a zero extent.
    final reset = _offendersIn('final c = rule.withAlpha(0);', _rules);
    expect(
      reset.map((literal) => '${literal.rule}: ${literal.value}').toList(),
      isEmpty,
      reason: 'the transparent reset is not a design tier',
    );
    expect(
      _offendersIn(
        'minimumSize: const Size(0, NoWaveSizes.tapTarget);',
        _rules,
      ),
      isEmpty,
      reason: 'a zero extent is a reset, not a measurement',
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

/// One number the scan found, and the rule that found it.
class _Literal {
  const _Literal(this.rule, this.value);

  final String rule;
  final String value;
}

/// The body of a call's argument list, one level of nesting deep.
///
/// A call whose arguments contain another call closes two parentheses, so a
/// pattern that stops at the first `)` never reaches the arguments behind it.
/// This walks over one nested call - and only over *whole* nested calls, so a
/// `width:` that belongs to a different widget inside the argument is not
/// mistaken for this one's.
const _arguments = r'(?:[^()]|\([^()]*\))*';

/// A number, the way a page writes one.
const _digits = r'[0-9]+(?:\.[0-9]+)?';

/// A rule that reads a number out of a named argument of a call.
///
/// [callee] is the call as the page writes it and [argument] is the name of
/// the argument. Both are raw strings, so the backslashes a pattern is
/// written with survive untouched.
///
/// The pattern itself is an ordinary string, because a raw string does not
/// interpolate: in one, `$_digits` would stay the literal text `$_digits`,
/// and the rule would then match no number at all.
_Rule _named(String name, String callee, String argument) =>
    _Rule(name, RegExp('$callee$_arguments\\b$argument:\\s*($_digits)'));

/// A rule that reads every number out of a call's argument list.
_Rule _body(String name, String callee) =>
    _Rule(name, RegExp('$callee($_arguments)'));

/// Counts non-zero numbers used as spacing, insets, gaps or border widths.
///
/// Deliberately textual: it reads the source the way a reviewer does. A number
/// is therefore one of three things - a token, a named constant with its own
/// doc comment, or a `design-token-ok` line saying why it is neither.
int _spacingLiterals(String source) => _literalsIn(source, _rules);

/// The same count, but over a chosen set of rules. The reverse assertions use
/// it to prove one rule at a time, so a rule cannot hide behind another.
int _literalsIn(String source, List<_Rule> rules) =>
    _offendersIn(source, rules).length;

/// The numbers [source] trips under [rules], with the rule that found each.
List<_Literal> _offendersIn(String source, List<_Rule> rules) {
  final lines = source
      .split('\n')
      .where(
        (line) =>
            !line.trimLeft().startsWith('//') &&
            !line.contains('design-token-ok'),
      )
      .join('\n');
  final found = <_Literal>[];
  for (final rule in rules) {
    for (final match in rule.pattern.allMatches(lines)) {
      for (final number in _number.allMatches(match.group(1)!)) {
        if (double.parse(number.group(0)!) != 0) {
          found.add(_Literal(rule.name, number.group(0)!));
        }
      }
    }
  }
  return found;
}

/// The rule with this name. The reverse assertions ask for one rule at a time.
_Rule _byName(String name) => _rules.firstWhere((rule) => rule.name == name);

final _number = RegExp(_digits);

final _rules = <_Rule>[
  _named('SizedBox width', r'\bSizedBox\s*\(', r'(?:width|height)'),
  _named('SizedBox square', r'\bSizedBox\.square\s*\(', 'dimension'),
  _body(
    'EdgeInsets',
    r'\bEdgeInsets(?:Geometry)?\.(?:all|only|symmetric|fromLTRB)\s*\(',
  ),
  _Rule(
    'named spacing',
    RegExp(
      r'\b(?:gap|spacing|runSpacing|crossAxisSpacing|mainAxisSpacing|space):'
      r'\s*([0-9]+(?:\.[0-9]+)?)',
    ),
  ),
  _named('BorderSide width', r'\bBorderSide\s*\(', 'width'),
  _named('Icon size', r'\bIcon\s*\(', 'size'),
  _named('Container width', r'\bContainer\s*\(', 'width'),
  _named('Container height', r'\bContainer\s*\(', 'height'),
  _body('Size', r'\bSize\s*\('),
  _Rule('Size square', RegExp(r'\bSize\.square\s*\(\s*([0-9]+(?:\.[0-9]+)?)')),
  // The tap-target floor, in the shape a theme or a button writes it.
  //
  // This one is a rule of its own because the floor is the one number a
  // page must never write down: it is the accessibility baseline, and a
  // literal copy of it is a copy that stops following the token.
  _body('minimumSize', r'\bminimumSize:\s*(?:const\s+)?Size(?:\.square)?\s*\('),
  _Rule(
    'withAlpha',
    RegExp(r'\.withAlpha\s*\(\s*([0-9]+(?:\.[0-9]+)?)\s*,?\s*\)'),
  ),
  // The same tier written as a share of the foreground. Harder to read
  // than a token and just as easy to write twice in two files.
  _Rule(
    'withAlpha ratio',
    RegExp(r'\.withAlpha\s*\(\s*\(?\s*([0-9]+(?:\.[0-9]+)?)\s*\*\s*255'),
  ),
  _named('Divider height', r'\bDivider\s*\(', 'height'),
  _named('Divider thickness', r'\bDivider\s*\(', 'thickness'),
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
  _named(
    'constraint maximum',
    r'\bBoxConstraints\s*\(',
    r'max(?:Width|Height)',
  ),
];
