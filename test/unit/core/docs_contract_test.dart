import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Keeps the living documents honest about the code they describe.
///
/// `docs/design-system.md`, `docs/accessibility.md` and `docs/startup.md` are
/// the only place that says how the UI is supposed to behave, and every phase
/// so far has changed both. A path in prose that points at a deleted file, a
/// component nobody catalogued or a token nobody wrote down is how a design
/// system starts lying: the rule stays readable while the code moves on.
/// `docs/visual-acceptance.md` joined for #366, with one duty more: a line of
/// that checklist that cites a test has to keep citing one.
///
/// Historical documents (`code-audit`, `issue-errata`, the dated review
/// snapshots) are deliberately out of scope - they record what was true on a
/// day, and rewriting them would destroy the record.

/// The one shape in `docs/visual-acceptance.md` that counts as a claim: a test
/// path, an arrow, then a `testWidgets` title in corner brackets. A bare path
/// in prose is a pointer rather than evidence, and the file scan below already
/// covers whether it resolves.
final RegExp _checklistCitations = RegExp(
  r'`(test/[^`]+\.dart)`\s*→\s*「([^」]+)」',
);

String _collapsed(String text) => text.replaceAll(RegExp(r'\s+'), ' ');

void main() {
  const living = [
    'docs/design-system.md',
    'docs/accessibility.md',
    'docs/startup.md',
    // #366: this one is only worth having because its citations are checked,
    // so it belongs to the same scan as the other three.
    'docs/visual-acceptance.md',
  ];

  /// Directories whose contents are generated or vendored, not authored here.
  const skipped = {
    '.git',
    '.dart_tool',
    '.idea',
    '.gradle',
    '.arena',
    'build',
    'Pods',
    'node_modules',
  };

  final files = <String>[];
  for (final entity in Directory('.').listSync(recursive: true)) {
    if (entity is! File) continue;
    if (entity.path.split(Platform.pathSeparator).any(skipped.contains)) {
      continue;
    }
    files.add(
      entity.path
          .replaceAll(Platform.pathSeparator, '/')
          .replaceFirst(RegExp(r'^\./'), ''),
    );
  }

  final names = <String>{for (final path in files) path.split('/').last};

  /// A reference resolves by full path, by path tail, or by bare filename -
  /// documents say `no_wave_button.dart` as often as the whole path.
  bool resolves(String ref) =>
      files.contains(ref) ||
      names.contains(ref) ||
      files.any((path) => path.endsWith('/$ref'));

  final reference = RegExp(
    r'`([A-Za-z0-9_./-]+\.'
    r'(?:dart|jpg|png|yaml|arb|xml|storyboard|md|sh|txt|plist))`',
  );

  test('every file the documents name still exists', () {
    final broken = <String>[];
    for (final doc in living) {
      final source = File(doc).readAsStringSync();
      for (final match in reference.allMatches(source)) {
        final ref = match.group(1)!;
        if (!resolves(ref)) broken.add('$doc: $ref');
      }
    }
    expect(
      broken,
      isEmpty,
      reason:
          'These references point at nothing. Rename the mention with the '
          'file, or drop it:\n${broken.join('\n')}',
    );
  });

  test('every design component is catalogued', () {
    final doc = File('docs/design-system.md').readAsStringSync();
    final components = Directory(
      'lib/core/design/components',
    ).listSync().whereType<File>();
    final missing = <String>[];
    for (final file in components) {
      final name = file.path.split(Platform.pathSeparator).last;
      if (!doc.contains(name)) missing.add(file.path);
    }
    expect(
      missing,
      isEmpty,
      reason:
          'a component in lib/core/design/components is not in the catalogue '
          'table of docs/design-system.md: ${missing.join(', ')}',
    );
  });

  test('every token is described', () {
    final doc = File('docs/design-system.md').readAsStringSync();
    final source = File(
      'lib/core/design/design_tokens.dart',
    ).readAsStringSync();
    final declaration = RegExp(r'static const (?:\w+(?:<[^>]+>)?\s+)?(\w+) =');
    final classBlock = RegExp(r'abstract final class (\w+) \{([\s\S]*?)\n\}');

    final missing = <String>[];
    var seen = 0;
    for (final block in classBlock.allMatches(source)) {
      for (final token in declaration.allMatches(block.group(2)!)) {
        seen++;
        final name = token.group(1)!;
        if (!doc.contains(name)) missing.add('${block.group(1)}.$name');
      }
    }

    // A scan that stopped seeing tokens would pass forever.
    expect(seen, greaterThan(40), reason: 'the token scan found only $seen');
    expect(
      missing,
      isEmpty,
      reason:
          'a token exists in design_tokens.dart but not in '
          'docs/design-system.md: ${missing.join(', ')}',
    );
  });

  test('living docs describe the current content and avatar URL behavior', () {
    final accessibility = File('docs/accessibility.md').readAsStringSync();
    final readme = File('README.md').readAsStringSync();

    expect(accessibility, contains('content_language.dart'));
    expect(accessibility, contains('`zh-CN`'));
    expect(accessibility, contains('`en`'));
    expect(accessibility, contains('`zh-TW`'));
    expect(accessibility, isNot(contains('请求的语言（仍是 `zh-CN`）')));
    expect(readme, contains('`WEB_BASE_URL`'));
    expect(readme, contains('中性占位'));
    expect(readme, contains('不从 API origin 猜测'));
    expect(readme, isNot(contains('站点相对头像仍待')));
  });

  test('the scan reaches the documents it guards', () {
    for (final doc in living) {
      expect(File(doc).existsSync(), isTrue, reason: '$doc is missing');
    }
    expect(files, isNotEmpty);
  });

  /// The visual-acceptance checklist is only evidence while it stays pointed at
  /// real tests, so the three things that would silently turn it back into
  /// prose are checked here: the screens it names, the tests it cites, and the
  /// pixel-golden claim it makes about this repository.
  test('the checklist names screens the persona sweep actually opens', () {
    final doc = File('docs/visual-acceptance.md').readAsStringSync();
    final sweep = File('test/widget/persona_sweep.dart').readAsStringSync();
    final headings = RegExp(r'^### (.+)$', multiLine: true)
        .allMatches(doc)
        .map((match) => match.group(1)!)
        .toList();
    // The box this closes asks for "at least four core screens"; a document
    // that dropped below it would be a decision, so it fails rather than
    // quietly shrinks.
    expect(headings.length, greaterThanOrEqualTo(4));
    final names = [
      for (final heading in headings)
        for (final quoted in RegExp(r'`([^`]+)`').allMatches(heading))
          quoted.group(1)!,
    ];
    expect(
      names.length,
      greaterThanOrEqualTo(4),
      reason: 'no screen names found',
    );
    for (final name in names) {
      expect(
        sweep.contains("'$name'"),
        isTrue,
        reason:
            "'$name' is not a screen persona_sweep opens, so the checklist "
            "claims a reproducibility nothing provides",
      );
    }
  });

  test('every checklist citation names a test that is really there', () {
    final doc = File('docs/visual-acceptance.md').readAsStringSync();
    final broken = <String>[];
    var seen = 0;
    for (final match in _checklistCitations.allMatches(doc)) {
      seen++;
      final path = match.group(1)!;
      final title = _collapsed(match.group(2)!);
      if (!File(path).existsSync()) {
        broken.add('$path (no such file)');
        continue;
      }
      // Titles wrap in Dart source, so both sides are compared collapsed.
      if (!_collapsed(File(path).readAsStringSync()).contains("'$title'")) {
        broken.add('$path :: "$title"');
      }
    }
    expect(seen, greaterThanOrEqualTo(5), reason: 'found only $seen citations');
    expect(
      broken,
      isEmpty,
      reason:
          'these read like evidence but are not:\n${broken.join('\n')}',
    );
  });

  test('the pixel-golden statement matches whether goldens exist', () {
    final doc = File('docs/visual-acceptance.md').readAsStringSync();
    final goldenFiles = <String>[];
    for (final entity in Directory('test').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      // This file is the scanner, so it names the API without calling it; the
      // call shape is what counts, and the self-skip keeps the guard from
      // tripping over its own source.
      if (entity.path.endsWith('docs_contract_test.dart')) continue;
      if (entity.readAsStringSync().contains('matchesGoldenFile(')) {
        goldenFiles.add(entity.path);
      }
    }
    // Two directions on purpose: adding a golden test without editing the doc
    // is as wrong as promising goldens the tree does not have.
    if (doc.contains('当前状态：未启用')) {
      expect(
        goldenFiles,
        isEmpty,
        reason: 'the doc says none exist; ${goldenFiles.join(', ')} do',
      );
      // The enabling recipe must stay spelled out, or the section rots into
      // an excuse.
      expect(doc, contains('--update-goldens'));
    } else {
      expect(
        goldenFiles,
        isNotEmpty,
        reason:
            'the doc stopped saying goldens are unenabled, so say what '
            'replaced them and where they are generated',
      );
    }
  });
}
