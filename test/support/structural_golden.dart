/// The structural golden of a screen: what it says, what can be pressed, and
/// where everything sits.
///
/// A pixel golden asks "does this look the same as it did yesterday", and
/// its answer depends on the machine: another runner rasterises a glyph a
/// fraction of a pixel differently and the comparison fails for a reason
/// nobody can act on. This one asks a question the machine cannot change
/// the answer to - **what is on this screen**: the controls a screen reader
/// can reach, the words it reads, the type those words are set in and the
/// boxes they occupy. Every number in the file comes out of the widget
/// tree, so the same code writes the same file on every machine, and a
/// difference in the file is a difference in the screen.
///
/// What it is for. The rules this repository already has - a tap target of
/// 48pt, a contrast floor, no overflow, no Chinese in the English interface
/// - say what must be *true*. A golden says what *is*, so a change that was
/// meant (a new action, a reworded button) arrives as a diff a reviewer can
/// read, and a change that was not meant arrives as a diff nobody can
/// explain. That is the gap the token rules cannot close: they cannot tell
/// a page that is still correct from a page that is correct by accident.
///
/// The flow.
///
/// - The baseline lives in `test/goldens/<name>.structure.txt`.
/// - The capture that was actually taken is written to
///   `build/reports/structural-goldens/<name>.structure.txt`, which CI
///   uploads, so a failing run hands the reviewer the file to look at.
/// - A run with `--dart-define=GOLDEN_UPDATE=true` rewrites the baselines
///   instead of comparing against them; a run with
///   `--dart-define=GOLDEN_STRICT=true` treats a missing baseline as a
///   failure rather than as "not recorded yet".
///
/// The pixel golden is still not enabled, and this does not enable it: what
/// that would take is written down in `docs/visual-acceptance.md`.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where the committed baselines live, relative to the repository root.
const String structuralGoldenDirectory = 'test/goldens';

/// Where the capture that was actually taken is written, so that CI can
/// upload it and a failing run hands over the file the reviewer needs.
const String structuralGoldenReportDirectory =
    'build/reports/structural-goldens';

/// The dart-define that rewrites the baselines in place instead of
/// comparing against them.
const String structuralGoldenUpdateDefine = 'GOLDEN_UPDATE';

/// The dart-define that turns "there is no baseline yet" into a failure.
///
/// The default is forgiving because the baselines are recorded by CI: a
/// checkout that has never seen a recording must not be red for it. The
/// strict run is the gate - it runs against the baselines that are in the
/// repository, so a deleted baseline is a failure and not a silence.
const String structuralGoldenStrictDefine = 'GOLDEN_STRICT';

/// Whether this run rewrites the baselines rather than comparing them.
final bool _updateRequested = const bool.fromEnvironment(
  structuralGoldenUpdateDefine,
);

/// Whether this run treats a missing baseline as a failure.
final bool _strictRequested = const bool.fromEnvironment(
  structuralGoldenStrictDefine,
);

/// Captures the structure of the screen on screen and compares it with the
/// committed baseline for [name].
///
/// The screen must have settled before this is called: a golden of a frame
/// half-way through an entrance animation is a golden of the animation, not
/// of the screen. The semantics tree has to be on as well
/// (`tester.ensureSemantics()`), because the controls are read from it.
///
/// Fails the test when the capture differs from the baseline, when the
/// screen threw while it was on, or - in a strict run - when there is no
/// baseline at all.
Future<void> expectStructuralGolden(WidgetTester tester, String name) async {
  final exception = tester.takeException();
  if (exception != null) {
    fail('the screen "$name" threw while it was on: $exception');
  }
  final capture = '${captureStructuralGolden(tester, name).join('\n')}\n';

  // The capture is always left where CI can pick it up, whether it matched
  // or not: a golden that fails without the file that says how is a golden
  // that costs a round trip to understand.
  _write('$structuralGoldenReportDirectory/$name.structure.txt', capture);

  final baseline = File('$structuralGoldenDirectory/$name.structure.txt');
  if (_updateRequested) {
    _write('$structuralGoldenDirectory/$name.structure.txt', capture);
    return;
  }
  if (!baseline.existsSync()) {
    if (_strictRequested) {
      fail(
        'there is no structural golden for "$name". The capture that was '
        'taken is in $structuralGoldenReportDirectory/$name.structure.txt; '
        'commit it as $structuralGoldenDirectory/$name.structure.txt.',
      );
    }
    // ignore: avoid_print
    print(
      'No structural golden for "$name" yet; the capture is in '
      '$structuralGoldenReportDirectory/$name.structure.txt.',
    );
    return;
  }
  final expected = baseline.readAsStringSync();
  if (expected == capture) return;
  fail('the structure of "$name" changed:\n${_difference(expected, capture)}');
}

/// The lines that make up the structural golden of the screen on screen.
///
/// The header says which screen this is and the surface it was captured on,
/// so a baseline that is compared against the wrong setup says so instead of
/// failing with a hundred unrelated lines.
List<String> captureStructuralGolden(WidgetTester tester, String name) {
  return <String>[
    '# structural golden: $name',
    '# ${_setupLine(tester)}',
    ..._controls(tester),
    ..._paintedText(tester),
  ];
}

/// Writes a file, creating the directory it lives in.
void _write(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

/// The surface, the text scale, the language, the theme and the platform the
/// capture was taken on.
///
/// A golden is only comparable with a golden taken the same way, so this
/// line is part of the file rather than a note beside it: a baseline that
/// was captured on another surface says so in the first difference.
String _setupLine(WidgetTester tester) {
  final view = tester.view;
  final width = view.physicalSize.width / view.devicePixelRatio;
  final height = view.physicalSize.height / view.devicePixelRatio;
  final context = _appContext(tester);
  final scale = context == null
      ? 'none'
      : _number(MediaQuery.textScalerOf(context).scale(10) / 10);
  final locale = context == null
      ? 'none'
      : Localizations.localeOf(context).languageCode;
  final brightness = context == null
      ? 'none'
      : Theme.of(context).brightness.name;
  final platform = context == null ? 'none' : Theme.of(context).platform.name;
  return 'surface=${_number(width)}x${_number(height)} '
      'textScale=$scale locale=$locale '
      'brightness=$brightness platform=$platform';
}

/// A context inside the app, where the theme, the locale and the text scale
/// are readable.
///
/// The widget at the top of the tree is above all three of them, so the
/// search starts at the screen's own scaffold and falls back to the
/// navigator the router put there.
BuildContext? _appContext(WidgetTester tester) {
  final scaffold = find.byType(Scaffold);
  if (scaffold.evaluate().isNotEmpty) return scaffold.first;
  final navigator = find.byType(Navigator);
  if (navigator.evaluate().isNotEmpty) return navigator.first;
  return null;
}

/// One line per control a screen reader can reach, in the order it reaches
/// them.
///
/// A control is a node with a role, an action or a flag. The plain words on
/// the screen are not repeated here: they are the painted text, and they are
/// listed once, below.
List<String> _controls(WidgetTester tester) {
  final roots = _semanticsRoots(tester);
  if (roots.isEmpty) {
    throw StateError(
      'the screen has no semantics tree. A structural golden reads the '
      'controls from it, so the test has to call tester.ensureSemantics() '
      'before it captures.',
    );
  }
  final lines = <String>[];
  for (final root in roots) {
    _visitSemantics(root, 0, lines);
  }
  return lines;
}

/// The roots of the semantics trees the screen is drawn in.
///
/// The semantics owner hangs off a pipeline owner, and which one depends on
/// how the tree was built, so the walk starts at the root of the pipeline
/// owners and asks each of them. That is the same walk the framework's own
/// semantics finders make.
List<SemanticsNode> _semanticsRoots(WidgetTester tester) {
  final roots = <SemanticsNode>[];
  void collect(PipelineOwner owner) {
    final root = owner.semanticsOwner?.rootSemanticsNode;
    if (root != null) roots.add(root);
    owner.visitChildren(collect);
  }

  collect(tester.binding.rootPipelineOwner);
  return roots;
}

/// Writes one line per control, and keeps walking into the children.
void _visitSemantics(SemanticsNode node, int depth, List<String> lines) {
  final data = node.getSemanticsData();
  final role = _roleOf(data);
  final actions = _actionsOf(data);
  final flags = _flagsOf(data);
  if (role != null || actions.isNotEmpty || flags.isNotEmpty) {
    lines.add(
      'control depth=$depth role=${role ?? 'none'} '
      'flags=${flags.isEmpty ? 'none' : flags.join('+')} '
      'actions=${actions.isEmpty ? 'none' : actions.join('+')} '
      'label="${_escape(data.label)}" '
      'rect=${_rect(_globalRect(node))}',
    );
  }
  node.visitChildren((SemanticsNode child) {
    _visitSemantics(child, depth + 1, lines);
    return true;
  });
}

/// The role of a node, or null when it is not a control.
///
/// A button that is also a link is a button: the role a reader hears first
/// is the one that says what pressing it does. A node that says a role of
/// its own (a tab, a dialog, a list item) keeps it - that is the role the
/// framework itself publishes.
String? _roleOf(SemanticsData data) {
  if (data.role != SemanticsRole.none) return data.role.name;
  if (data.hasFlag(SemanticsFlag.isButton)) return 'button';
  if (data.hasFlag(SemanticsFlag.isTextField)) return 'field';
  if (data.hasFlag(SemanticsFlag.isLink)) return 'link';
  if (data.hasFlag(SemanticsFlag.isHeader)) return 'header';
  if (data.hasFlag(SemanticsFlag.isImage)) return 'image';
  return null;
}

/// The flags that say what a node is, in a fixed order so the file does not
/// depend on the order the framework happened to set them in.
///
/// The state flags (`hasEnabledState` and its siblings) are recorded as
/// "this control has a state", not as the state itself: the structure of the
/// screen is what the golden is about, and a toggle that is on today and off
/// tomorrow is not a change in the screen's shape.
List<String> _flagsOf(SemanticsData data) {
  const known = <({SemanticsFlag flag, String name})>[
    (flag: SemanticsFlag.isButton, name: 'button'),
    (flag: SemanticsFlag.isTextField, name: 'field'),
    (flag: SemanticsFlag.isLink, name: 'link'),
    (flag: SemanticsFlag.isHeader, name: 'header'),
    (flag: SemanticsFlag.isImage, name: 'image'),
    (flag: SemanticsFlag.isSlider, name: 'slider'),
    (flag: SemanticsFlag.isFocusable, name: 'focusable'),
    (flag: SemanticsFlag.isFocused, name: 'focused'),
    (flag: SemanticsFlag.isLiveRegion, name: 'live'),
    (flag: SemanticsFlag.isObscured, name: 'obscured'),
    (flag: SemanticsFlag.isMultiline, name: 'multiline'),
    (flag: SemanticsFlag.isReadOnly, name: 'readOnly'),
    (flag: SemanticsFlag.scopesRoute, name: 'scopesRoute'),
    (flag: SemanticsFlag.namesRoute, name: 'namesRoute'),
    (flag: SemanticsFlag.hasEnabledState, name: 'enabled'),
    (flag: SemanticsFlag.hasCheckedState, name: 'checked'),
    (flag: SemanticsFlag.hasSelectedState, name: 'selected'),
    (flag: SemanticsFlag.hasExpandedState, name: 'expanded'),
    (flag: SemanticsFlag.hasRequiredState, name: 'required'),
    (flag: SemanticsFlag.hasToggledState, name: 'toggled'),
  ];
  return <String>[
    for (final entry in known)
      if (data.hasFlag(entry.flag)) entry.name,
  ];
}

/// The actions a node offers, in a fixed order so the file does not depend
/// on the order the framework happened to add them.
List<String> _actionsOf(SemanticsData data) {
  const known = <({SemanticsAction action, String name})>[
    (action: SemanticsAction.tap, name: 'tap'),
    (action: SemanticsAction.longPress, name: 'longPress'),
    (action: SemanticsAction.scrollUp, name: 'scrollUp'),
    (action: SemanticsAction.scrollDown, name: 'scrollDown'),
    (action: SemanticsAction.scrollLeft, name: 'scrollLeft'),
    (action: SemanticsAction.scrollRight, name: 'scrollRight'),
    (action: SemanticsAction.scrollToOffset, name: 'scrollToOffset'),
    (action: SemanticsAction.dismiss, name: 'dismiss'),
    (action: SemanticsAction.increase, name: 'increase'),
    (action: SemanticsAction.decrease, name: 'decrease'),
    (action: SemanticsAction.setText, name: 'setText'),
    (action: SemanticsAction.setSelection, name: 'setSelection'),
    (action: SemanticsAction.copy, name: 'copy'),
    (action: SemanticsAction.cut, name: 'cut'),
    (action: SemanticsAction.paste, name: 'paste'),
    (action: SemanticsAction.showOnScreen, name: 'showOnScreen'),
    (action: SemanticsAction.focus, name: 'focus'),
    (action: SemanticsAction.expand, name: 'expand'),
    (action: SemanticsAction.collapse, name: 'collapse'),
  ];
  return <String>[
    for (final entry in known)
      if (data.hasAction(entry.action)) entry.name,
  ];
}

/// The rectangle of a semantics node in the coordinates of the screen.
///
/// A node's own rectangle is in its parent's coordinate system, so the
/// transforms up the tree have to be applied to make it comparable with the
/// rectangles of its siblings.
Rect _globalRect(SemanticsNode node) {
  var rect = node.rect;
  var current = node;
  while (true) {
    final transform = current.transform;
    if (transform != null) {
      rect = MatrixUtils.transformRect(transform, rect);
    }
    final parent = current.parent;
    if (parent == null) return rect;
    current = parent;
  }
}

/// One line per run of painted text: what it says, how it is set, and where
/// it sits.
///
/// The style is the *rendered* one - the app's own style merged over the
/// one it inherited - because that is the type the reader sees. A run with
/// no size of its own would otherwise be recorded as "none" and the golden
/// would miss every label that inherits its type.
List<String> _paintedText(WidgetTester tester) {
  final lines = <String>[];
  for (final element in find.byType(RichText).evaluate()) {
    final renderObject = element.renderObject;
    if (renderObject is! RenderParagraph || !renderObject.hasSize) continue;
    final text = renderObject.text.toPlainText();
    if (text.trim().isEmpty) continue;
    final style = _renderedStyle(element, renderObject);
    final origin = renderObject.localToGlobal(Offset.zero);
    lines.add(
      'text size=${_number(style.fontSize)} '
      'weight=${style.fontWeight?.index ?? 0} '
      'height=${_number(style.height)} '
      'family=${style.fontFamily ?? 'none'} '
      'color=${_color(style.color)} '
      'lines=${renderObject.maxLines ?? 0} '
      'rect=${_rect(origin & renderObject.size)} "${_escape(text)}"',
    );
  }
  return lines;
}

/// The style a run of text is painted in.
///
/// A run that brings its own style and refuses to inherit one is taken as it
/// is; every other run is the inherited style with the run's own style laid
/// over it, which is what the text widget itself does when it builds the
/// span.
TextStyle _renderedStyle(Element element, RenderParagraph paragraph) {
  final own = paragraph.text.style;
  if (own != null && !own.inherit) return own;
  return DefaultTextStyle.of(element).style.merge(own);
}

/// The difference between the baseline and the capture, trimmed to the part
/// that changed.
///
/// The common head and tail are dropped, so the reader sees the lines that
/// moved rather than a hundred lines that did not. The count is in the
/// message, because "one line changed" and "four hundred lines changed" are
/// very different reviews.
String _difference(String expected, String actual) {
  final before = expected.split('\n');
  final after = actual.split('\n');
  var head = 0;
  while (head < before.length &&
      head < after.length &&
      before[head] == after[head]) {
    head++;
  }
  var tail = 0;
  while (tail < before.length - head &&
      tail < after.length - head &&
      before[before.length - 1 - tail] == after[after.length - 1 - tail]) {
    tail++;
  }
  final removed = before.sublist(head, before.length - tail);
  final added = after.sublist(head, after.length - tail);
  final buffer = StringBuffer()
    ..writeln('${removed.length} line(s) gone, ${added.length} line(s) new:');
  for (final line in removed) {
    buffer.writeln('  - $line');
  }
  for (final line in added) {
    buffer.writeln('  + $line');
  }
  return buffer.toString().trimRight();
}

/// A number, written the same way every time.
String _number(double? value) =>
    value == null ? 'none' : value.toStringAsFixed(1);

/// A colour, written as the eight digits it is.
String _color(Color? color) {
  if (color == null) return 'none';
  return '#${color.toARGB32().toRadixString(16).padLeft(8, '0')}';
}

/// A rectangle, written as the four numbers it is.
String _rect(Rect rect) =>
    '${rect.left.toStringAsFixed(1)},${rect.top.toStringAsFixed(1)},'
    '${rect.width.toStringAsFixed(1)},${rect.height.toStringAsFixed(1)}';

/// A piece of text, folded onto one line so the file stays a file.
String _escape(String value) =>
    value.replaceAll(RegExp(r'\s+'), ' ').replaceAll('"', "'").trim();
