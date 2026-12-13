import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/structural_golden_screens.dart';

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
///
/// The reference scan used to read those four documents and nothing else, so
/// the other fifty-odd living documents could name a file that had never
/// existed and nobody would hear about it. `docs/troubleshooting.md` sent
/// readers to a workflow this repository has never had. Now every living
/// document is scanned; the few references that are deliberately not
/// repository paths are listed, per document, in [_externalReferences].

/// The one shape in `docs/visual-acceptance.md` that counts as a claim: a test
/// path, an arrow, then a `testWidgets` title in corner brackets. A bare path
/// in prose is a pointer rather than evidence, and the file scan below already
/// covers whether it resolves.
final RegExp _checklistCitations = RegExp(
  r'`(test/[^`]+\.dart)`\s*→\s*「([^」]+)」',
);

/// References that look like repository paths but are not.
///
/// Each one points outside this repository: into a dependency's source, at a
/// build artifact, at a file in the agent-testers repository, at a file
/// somebody writes by hand, or at a file this repository deleted and the
/// document is recording as deleted. They are listed per document so that
/// the list has to be edited when a document changes, which is the point: a
/// new unresolvable reference has to be explained, not tolerated.
const _externalReferences = <String, List<String>>{
  // Part names inside the Word package ADR 0015 describes. No such file exists
  // in this repository - they are what the exporter writes into the archive.
  'docs/adr/0015-writing-a-word-document-and-refusing-to-read-it.md': [
    'numbering.xml',
    'word/document.xml',
    // The relationship part beside the document part, named in this ADR's addendum
    // on the package's structural contract: it lives inside the archive the exporter
    // writes, not in this repository.
    'word/_rels/document.xml.rels',
  ],
  // The same parts, named in the user-facing export document as well: the
  // section about Markdown→Word mapping has to say which part carries the list
  // definitions, and no file of that name exists in this repository.
  // (`styles.xml` is deliberately not listed - the Android resources really do
  // have one, so the scan resolves it on its own.)
  'docs/local-library-export.md': [
    'numbering.xml',
    'word/document.xml',
    'word/numbering.xml',
    // Named in the container-contract section as the two shapes a real Word
    // package uses: the relationship part sitting beside a part, and a target
    // that walks up out of that part's folder. Both are inside the archive the
    // exporter writes, not paths in this repository.
    'word/_rels/document.xml.rels',
    '../customXml/item1.xml',
  ],
  // Paths inside the `drift` package's own source.
  'docs/adr/0006-version-stamp-in-transaction-and-real-concurrent-openers.md': [
    'drift/lib/src/runtime/executor/helpers/engines.dart',
    'drift/lib/src/sqlite3/database.dart',
  ],
  // The agent-testers repository has its own brief, report and fixture
  // layout, and its runner reads a local `env.json` for the backend address.
  'docs/agent-testers.md': [
    'AGENT_BRIEF.md',
    'a11y.py',
    'briefs/no-wave.md',
    'env.json',
    'findings.json',
    'personas.json',
    'report.md',
  ],
  // A file that was removed; the sentence says so.
  'docs/architecture.md': ['presentation/utils/cover_url.dart'],
  // A file in the `flutter_native_splash` package.
  'docs/assets-source/README.md': ['flutter_native_splash.yaml'],
  // Names of files the packaging step writes next to the artifacts.
  'docs/mobile-packages.md': ['BUILD-INFO.txt', 'SHA256SUMS.txt'],
  // A path the document is correcting; the real one is named next to it.
  'docs/notion-content-source-assessment.md': [
    'domain/entities/write_scope.dart',
    // The local configuration file a developer creates before the app can
    // start; CI writes its own copy into the checkout.
    'env.json',
    // A path inside the `http` package's own source: the mock transport the
    // Notion tests drive, named the way the package publishes it.
    'http/testing.dart',
  ],
  // The removed Isar build config, and a file in the `sqlite3` package.
  'docs/sqlite-storage.md': ['build.yaml', 'sqlite3.dart'],
  // A table of files the Supabase migration deleted.
  'docs/supabase-to-nowave-migration.md': ['core/utils/storage_objects.dart'],
  // `assetlinks.json` is served by the web host, not by this repository: it
  // is the file the OS fetches to verify an Android App Link, and the iOS
  // sibling is Apple's, not ours.
  'docs/deep-links.md': ['assetlinks.json', '/.well-known/assetlinks.json'],
  'docs/roadmap.md': ['assetlinks.json'],
  // `env.json` is the local configuration file a developer creates before
  // the app can start (`docs/local-development.md` says where it goes); CI
  // writes its own copy into the checkout.
  'README.md': ['env.json'],
  'docs/ci-observability.md': [
    'env.json',
    // Two files inside the pinned Flutter SDK's own tool, named in the section
    // about the macOS CocoaPods leftover: they are the code that decides
    // whether `flutter build macos` runs `pod install`, and this repository
    // does not contain them.
    'packages/flutter_tools/lib/src/macos/cocoapod_utils.dart',
    'packages/flutter_tools/lib/src/macos/darwin_dependency_management.dart',
  ],
  'docs/local-development.md': ['env.json'],
  'docs/multi-source-program.md': ['env.json'],
  'docs/troubleshooting.md': ['env.json'],
};

/// Documents the reference scan skips because they are records of a day.
///
/// The category in the status header says the same thing now, so this list
/// is the fallback for a document whose header has not been updated yet.
const _historicalDocuments = {'docs/code-audit.md'};

/// The category a document declares in its status header.
///
/// `contract` describes the behaviour the code has, so every path it names
/// has to exist. `draft` describes a plan, and its paths still have to
/// exist because the plan is written against the tree as it is today.
/// `snapshot` records what was true on a day, and its references are allowed
/// to have rotted: that is the whole point of a snapshot.
final _category = RegExp(
  r'^> 状态：\S+ ｜ 类别：(contract|snapshot|draft)(?:\s|｜|\$)',
  multiLine: true,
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
  /// documents say `no_wave_button.dart` as often as the whole path. A
  /// leading `./` is notation for "run it from here", not a different file.
  bool resolves(String ref) {
    final path = ref.startsWith('./') ? ref.substring(2) : ref;
    return files.contains(path) ||
        names.contains(path) ||
        files.any((candidate) => candidate.endsWith('/$path'));
  }

  /// The category a document declares, or `null` when it declares none.
  ///
  /// The header is in the first eight lines, which is where the other
  /// header fields live too.
  String? categoryOf(String path) {
    if (!File(path).existsSync()) return null;
    final header = File(path).readAsStringSync().split('\n').take(8).join('\n');
    return _category.firstMatch(header)?.group(1);
  }

  /// Every document whose references have to hold, plus the repository
  /// README. This is the set the reference scan reads.
  ///
  /// The paths come from the same walk as [files], so they are relative to
  /// the repository root and comparable with it. A document is in the scan
  /// because of its category: `contract` and `draft` describe the tree as it
  /// is, so the files they name have to exist. A `snapshot` records a day,
  /// and a snapshot whose references have rotted is doing its job.
  bool isLivingDocument(String path) {
    if (!path.endsWith('.md')) return false;
    if (!path.startsWith('docs/')) return false;
    if (path.startsWith('docs/archive/')) return false;
    if (_historicalDocuments.contains(path)) return false;
    return categoryOf(path) != 'snapshot';
  }

  final scanned = <String>[...files.where(isLivingDocument), 'README.md']
    ..sort();

  /// The shapes a document uses to name a file.
  ///
  /// The list is deliberately wide: a reference to a workflow (`.yml`), a
  /// package manifest (`pubspec.yaml`), an Android module (`build.gradle`)
  /// or a script (`check_doc_claims.sh`) is exactly as breakable as a
  /// reference to a Dart file, and the ghost that started this - a
  /// `.github/workflows/flutter-test.yml` that never existed - is a `.yml`.
  /// A narrow extension list would have missed the very case that mattered.
  final reference = RegExp(
    r'`([A-Za-z0-9_./-]+\.'
    r'(?:dart|jpg|jpeg|png|gif|svg|yaml|yml|json|arb|xml|storyboard|md'
    r'|sh|bash|txt|plist|properties|gradle|kts|html|css|py|cmd|ps1'
    r'|rs|swift|kt|java))`',
  );

  test('every document declares what it is for', () {
    // The category is what decides whether a document's references are
    // checked, so a document without one would quietly fall out of the scan
    // - or, worse, be treated as a contract because that is the default
    // reading. Either way the category has to be written down.
    final undeclared = <String>[];
    final counts = <String, int>{};
    for (final path in files.where((path) => path.startsWith('docs/'))) {
      if (!path.endsWith('.md')) continue;
      final category = categoryOf(path);
      if (category == null) {
        undeclared.add(path);
        continue;
      }
      counts[category] = (counts[category] ?? 0) + 1;
    }
    expect(
      undeclared,
      isEmpty,
      reason:
          'These documents do not say whether they are a contract, a '
          'snapshot or a draft, so nobody knows whether their references '
          'have to hold:\n${undeclared.join('\n')}',
    );
    expect(
      counts.keys,
      containsAll(<String>['contract', 'snapshot']),
      reason:
          'the categories in use are ${counts.keys.toList()}; a category no '
          'document uses is a category the gate does not know about',
    );
  });

  test('the snapshot documents are the ones the shell script knows about', () {
    // Two gates decide what a snapshot is: this file, which skips its
    // references, and `tool/ci/check_doc_claims.sh`, which checks the
    // category. If the two lists drift, a document could be a snapshot for
    // one and a contract for the other, and the one that skips the scan
    // would be the one nobody looks at.
    final snapshots = <String>[
      for (final path in files.where((path) => path.startsWith('docs/')))
        if (path.endsWith('.md') && categoryOf(path) == 'snapshot') path,
    ]..sort();
    expect(
      snapshots,
      <String>[
        ..._historicalDocuments,
        for (final path in snapshots)
          if (path.startsWith('docs/archive/')) path,
      ]..sort(),
      reason:
          'The snapshot documents are ${snapshots.join(', ')}. The list has '
          'to match the one `tool/ci/check_doc_claims.sh` enforces.',
    );
  });

  test('every file the documents name still exists', () {
    final broken = <String>[];
    for (final doc in scanned) {
      final source = File(doc).readAsStringSync();
      final allowed = _externalReferences[doc] ?? const <String>[];
      for (final match in reference.allMatches(source)) {
        final ref = match.group(1)!;
        if (allowed.contains(ref)) continue;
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

  test('the exemption list has not gone stale', () {
    // An exemption that no longer matches its document is a hole nobody is
    // watching: it would let a broken reference through, and it would hide
    // the fact that the document was rewritten.
    final stale = <String>[];
    for (final entry in _externalReferences.entries) {
      final doc = entry.key;
      if (!File(doc).existsSync()) {
        stale.add('$doc: the document is gone');
        continue;
      }
      final source = File(doc).readAsStringSync();
      for (final ref in entry.value) {
        if (!source.contains(ref)) stale.add('$doc: $ref is no longer there');
      }
    }
    expect(
      stale,
      isEmpty,
      reason:
          'These exemptions no longer match their document. Delete the entry '
          'if the document stopped needing it:\n${stale.join('\n')}',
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

  /// The shared widgets live in two directories, and the catalogue has to
  /// cover both of them (#419).
  ///
  /// The scan used to look at `lib/core/design/components` only, so three
  /// controls in `lib/core/common/widgets` were in the tree and in neither the
  /// catalogue nor the gate. A directory that the gate does not read is a
  /// directory where a new shared control can hide - and "where does a shared
  /// widget go?" stops having an answer, which is what an agent needs most
  /// when it is about to write one.
  ///
  /// The count assertion is the part that matters: it proves the scan still
  /// reaches the second directory. Without it, emptying the list would make
  /// this test pass forever while checking nothing.
  test('every shared widget is catalogued, in both directories', () {
    const directories = [
      'lib/core/design/components',
      'lib/core/common/widgets',
    ];
    final doc = File('docs/design-system.md').readAsStringSync();
    final missing = <String>[];
    var seen = 0;
    for (final directory in directories) {
      final widgets = Directory(directory).listSync().whereType<File>();
      for (final file in widgets) {
        if (!file.path.endsWith('.dart')) continue;
        seen++;
        final name = file.path.split(Platform.pathSeparator).last;
        if (!doc.contains(name)) missing.add(file.path);
      }
    }
    expect(
      seen,
      greaterThanOrEqualTo(30),
      reason:
          'the shared-widget scan only saw $seen files; it has to read both '
          'directories, not just one',
    );
    expect(
      missing,
      isEmpty,
      reason:
          'a shared widget is not in the catalogue table of '
          'docs/design-system.md: ${missing.join(', ')}. Put a new shared '
          'widget in lib/core/design/components (or lib/core/common/widgets '
          'for an editing-style control) and add its row to that table.',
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
      final owner = block.group(1)!;
      for (final token in declaration.allMatches(block.group(2)!)) {
        seen++;
        final name = token.group(1)!;
        // The *qualified* name, not the bare one.
        //
        // The bare name was enough while every token had a name of its own.
        // It stopped being enough the moment two classes shared one:
        // `avatar` is the glyph inside the edit-profile portrait in one class
        // and the edge of the default portrait in another, and a document
        // that mentioned only `avatar` had described neither of them. It
        // also passed by accident - the word "avatar" appears in prose
        // about a portrait, so the check was satisfied by a sentence that
        // said nothing about the token.
        if (!doc.contains('$owner.$name')) missing.add('$owner.$name');
      }
    }

    // A scan that stopped seeing tokens would pass forever.
    expect(seen, greaterThan(100), reason: 'the token scan found only $seen');
    expect(
      missing,
      isEmpty,
      reason:
          'a token exists in design_tokens.dart but docs/design-system.md '
          'does not name it as `Class.member`: ${missing.join(', ')}',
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
    final headings = RegExp(
      r'^### (.+)$',
      multiLine: true,
    ).allMatches(doc).map((match) => match.group(1)!).toList();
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
      reason: 'these read like evidence but are not:\n${broken.join('\n')}',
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

  /// The structural golden is a second kind of evidence, and it is only
  /// evidence while the document and the tree say the same thing: a golden
  /// nobody knows about is a golden nobody regenerates, and a document that
  /// promises five screens the tree does not hold is a promise.
  test('the structural-golden statement matches the goldens in the tree', () {
    final doc = File('docs/visual-acceptance.md').readAsStringSync();
    final claim = RegExp(r'结构级 golden：已启用，(\d+) 屏（([^）]+)）');
    final match = claim.firstMatch(doc);
    final screens = structuralGoldenScreens;
    final names = [for (final screen in screens) screen.name];

    if (match == null) {
      expect(
        names,
        isEmpty,
        reason:
            'the tree holds structural goldens, but '
            'docs/visual-acceptance.md does not say how many',
      );
      return;
    }

    expect(
      int.parse(match.group(1)!),
      names.length,
      reason:
          'docs/visual-acceptance.md says ${match.group(1)} structural '
          'goldens; the tree holds ${names.length}',
    );
    final claimed = [
      for (final name in RegExp(r'`([^`]+)`').allMatches(match.group(2)!))
        name.group(1)!,
    ];
    expect(
      claimed,
      names,
      reason:
          'the screens the document names and the screens the tree holds '
          'have to be the same screens',
    );

    // Every screen the tree holds has a case that captures it.
    final cases = File(
      'test/widget/structural_golden_test.dart',
    ).readAsStringSync();
    for (final name in names) {
      expect(
        cases.contains("'$name'"),
        isTrue,
        reason: 'no structural golden is taken on the "$name" screen',
      );
    }

    // The baselines that are committed: either none yet - this repository
    // has never been recorded - or one for every screen. A half-recorded
    // set is a gate that has been quietly turned off.
    final directory = Directory('test/goldens');
    final committed = <String>[
      if (directory.existsSync())
        for (final entity in directory.listSync())
          if (entity is File && entity.path.endsWith('.structure.txt'))
            entity.path
                .split(Platform.pathSeparator)
                .last
                .replaceAll('.structure.txt', ''),
    ];
    expect(
      committed,
      anyOf(isEmpty, hasLength(names.length)),
      reason:
          'the committed baselines are ${committed.join(', ')}; there are '
          '${names.length} screens with a golden, so there are either none '
          'or one for each',
    );
    for (final name in committed) {
      expect(
        names,
        contains(name),
        reason: '"$name" has a baseline but no screen to take it on',
      );
    }
  });
}
