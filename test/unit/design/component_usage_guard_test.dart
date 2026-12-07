import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_files.dart';

/// Raw Material buttons and dialogs may not grow in `lib/features`.
///
/// `docs/design-system.md` says a business action is a `NoWaveButton`, and
/// that `ElevatedButton`/`FilledButton` exist only as the theme's fallback.
/// That is the one design-system rule with no enforcement behind it: the
/// numeric gate (`no_magic_numbers_test.dart`) proves every spacing literal is
/// gone, yet nothing stops a page from writing `TextButton(onPressed: ...)`
/// again, and the theme makes such a button look correct in a diff. What
/// differs is not colour - it is the contract `NoWaveButton` carries and a
/// hand-rolled button cannot: `isLoading` keeps the label in the layout and
/// reports the press as unavailable, `onPressed: null` keeps the 48pt target
/// instead of reflowing a row, and `semanticLabel` disambiguates a row of
/// identically named actions.
///
/// So this is a freeze, not a migration. The map below is the exact tree state
/// when the gate landed: 75 call sites in 28 files, counted the same way this
/// test counts them. It is 6 in 5 files now - six batches of #418 took the
/// participants sheet, the comment editor, the Notion import sheet, the
/// publish queue, the editor's cover field, the auth and editor screens, the
/// read-aloud player, the search page and the user's own pages - and every
/// migrated call site left the table in the same commit that moved it.
/// Migrate one and you delete its line; a new file, or one more `TextButton`
/// in a listed file, fails `flutter test` with the replacement named. Lowering
/// a number is always welcome - raising one is the thing this gate exists to
/// make expensive.
///
/// What is left is not a backlog of "we will get to it". Each remaining row
/// says why the shared component cannot do that job, and a row without a
/// reason fails: an exception has to be written down to survive.
///
/// The count in `docs/design-system.md` is checked against this scan, so the
/// document cannot drift away from the tree. The plan for removing the rest
/// is the batch table in that document.
///
/// Deliberately outside the scan:
///
/// - `IconButton`, because there is no `NoWave` equivalent to reach for. The
///   shared button requires a visible label, and a bare icon plus a tooltip is
///   the documented answer for icon-only affordances, so 42 existing uses are
///   conformant rather than tolerated.
/// - `InputChip`/`ChoiceChip`, which are selection inputs. `NoWaveBadge` covers
///   the read-only status label, and `no_magic_numbers_test.dart` already
///   guards the selected/unselected treatment those pickers must follow.
/// - `SnackBar(`, because features already reach it only through
///   `showSnackBar`; that helper is guarded by `ui_consistency_guard_test.dart`
///   and a second scan would only re-count `showSnackBar(` call sites.
void main() {
  // Paths are relative to `lib/`, which keeps the table readable and matches
  // `no_magic_numbers_test.dart`.
  const budget = <String, ({int count, String reason})>{
    // A link whose label is a whole sentence: a muted prompt and the word
    // that acts, in one button, so a screen reader hears "No account yet?
    // Sign up" as the thing it can press. `NoWaveLinkButton` takes one
    // label; moving the prompt out of the button would shrink the tap
    // target to the single word and change what is announced.
    'features/auth/presentation/widgets/auth_frame.dart': (
      count: 2,
      reason: 'a link whose label is a sentence, not a word',
    ),
    // The comment editor itself: a dialog with a field to type in. The
    // shared confirm dialog offers two answers and no editor. The nested
    // discard confirmation inside this one already uses it.
    'features/blog/presentation/comments/comment_edit_dialog.dart': (
      count: 1,
      reason: 'an editor, not a yes-or-no question',
    ),
    // The link editor: a dialog with a URL field and a words field. Its two
    // actions are `NoWaveButton` already.
    'features/blog/presentation/editor/editor_format_toolbar.dart': (
      count: 1,
      reason: 'an editor, not a yes-or-no question',
    ),
    // A three-way question - keep the current text, discard the draft,
    // restore the draft - and the shared confirm dialog has two answers.
    // Its three actions are `NoWaveButton` already.
    'features/blog/presentation/widgets/draft_recovery_dialog.dart': (
      count: 1,
      reason: 'a three-way question, and the shared dialog has two answers',
    ),
    // The diagnostics report: a dialog the reader scrolls through and
    // copies. It asks nothing, so the shared confirm dialog does not fit.
    // Its two actions are `NoWaveButton` already.
    'features/user/presentation/pages/about_page.dart': (
      count: 1,
      reason: 'a report to read and copy, not a question',
    ),
  };

  /// Components with a `NoWave` counterpart, so zero is the only accepted
  /// count for them in `lib/features`.
  ///
  /// `FilledButton` and `OutlinedButton` joined `ElevatedButton` when the
  /// last of them left `lib/features`: a filled action is
  /// `NoWaveButtonVariant.primary` and an outlined one is
  /// `NoWaveButtonVariant.secondary`, so there is nothing left for the
  /// Material spelling to say that the shared component does not.
  const neverAllowed = ['ElevatedButton', 'FilledButton', 'OutlinedButton'];

  /// Everything the scan counts, `neverAllowed` included.
  const scanned = [
    'ElevatedButton',
    'FilledButton',
    'TextButton',
    'OutlinedButton',
    'AlertDialog',
  ];

  final counted = <String, Map<String, int>>{};
  final totals = <String, int>{for (final name in scanned) name: 0};
  for (final file in dartFilesUnder('lib/features')) {
    final path = file.path
        .replaceAll(Platform.pathSeparator, '/')
        .replaceFirst('lib/', '');
    final found = _usageByComponent(file.readAsStringSync(), scanned);
    if (found.isEmpty) continue;
    counted[path] = found;
    for (final entry in found.entries) {
      totals[entry.key] = (totals[entry.key] ?? 0) + entry.value;
    }
  }

  test('no feature file gained a raw Material action component', () {
    final grown = <String>[];
    for (final entry in counted.entries) {
      final allowed = budget[entry.key]?.count ?? 0;
      final total = entry.value.values.fold<int>(0, (sum, n) => sum + n);
      if (total > allowed) {
        grown.add('${entry.key}: $total (budget $allowed)');
      }
    }
    expect(
      grown,
      isEmpty,
      reason:
          'a business action is a NoWaveButton: primary / secondary / quiet / '
          'destructive via NoWaveButtonVariant, with `icon:` for the leading '
          'glyph and `isLoading` for the pending state; a confirmation is '
          'showNoWaveConfirmDialog. These files exceeded their frozen budget, '
          'so either migrate the call site or explain the exception in the '
          'pull request - do not raise a number here.\n'
          '${grown.join('\n')}',
    );
  });

  test('the document quotes the count the tree actually has', () {
    // The design-system document tells a reader how much is left to migrate.
    // A number that is out of date is worse than no number: it says the
    // backlog is finished, or that it is larger than it is, and either way
    // the reader plans against a fact nobody is keeping true.
    final total = counted.values.fold<int>(
      0,
      (sum, found) => sum + found.values.fold<int>(0, (s, n) => s + n),
    );
    final document = File('docs/design-system.md').readAsStringSync();
    final quoted = RegExp(r'确切数是\s*(\d+)\s*处、(\d+)\s*个文件').firstMatch(document);
    expect(
      quoted,
      isNotNull,
      reason:
          'docs/design-system.md no longer says how many raw Material action '
          'components are left; the sentence has to name the count and the '
          'number of files',
    );
    expect(
      int.parse(quoted!.group(1)!),
      total,
      reason:
          'docs/design-system.md says ${quoted.group(1)} places, but the tree '
          'has $total. Update the sentence in the same commit that changes '
          'the count.',
    );
    expect(
      int.parse(quoted.group(2)!),
      counted.length,
      reason:
          'docs/design-system.md says ${quoted.group(2)} files, but the tree '
          'has ${counted.length}.',
    );
  });

  test('the budget is the tree, so migrations are recorded', () {
    final stale = <String>[];
    for (final entry in budget.entries) {
      final actual = counted[entry.key];
      final total = actual == null
          ? 0
          : actual.values.fold<int>(0, (s, n) => s + n);
      if (total != entry.value.count) {
        stale.add('${entry.key}: budget ${entry.value.count}, now $total');
      }
    }
    for (final path in counted.keys) {
      if (!budget.containsKey(path)) stale.add('$path: not in the budget');
    }
    expect(
      stale,
      isEmpty,
      reason:
          'this table is a freeze, so it has to say what is actually there. '
          'After migrating a call site, delete its file from the budget or '
          'lower the number in the same commit; never raise one.\n'
          '${stale.join('\n')}',
    );
  });

  test('every remaining row says why the shared button cannot do it', () {
    // #418's acceptance criterion: the budget table either has no
    // `lib/features` rows left, or every row that is left says why the
    // shared component cannot do that job. A row without a reason is a
    // backlog item wearing a freeze's clothes.
    final unexplained = budget.entries
        .where((entry) => entry.value.reason.trim().isEmpty)
        .map((entry) => entry.key)
        .toList();
    expect(
      unexplained,
      isEmpty,
      reason:
          'every row left in the budget has to say why it is still there. '
          'Write the reason in the row; if the shared component grew to do '
          'the job, migrate the call site and delete the row instead.\n'
          '${unexplained.join('\n')}',
    );
  });

  test('the components with a NoWave counterpart stay unused in features', () {
    final hits = <String>[];
    for (final name in neverAllowed) {
      if (totals[name] == 0) continue;
      for (final entry in counted.entries) {
        final n = entry.value[name];
        if (n != null && n > 0) hits.add('${entry.key}: $n $name()');
      }
    }
    expect(
      hits,
      isEmpty,
      reason:
          'These have a NoWave counterpart, so there is nothing for them to '
          'add: a filled business action is NoWaveButton with the default '
          'primary variant, an outlined one is the secondary variant, and '
          'ElevatedButton is theme fallback only (docs/design-system.md). '
          'Found:\n${hits.join('\n')}',
    );
  });

  test('the scan still finds what it claims to guard', () {
    // A typo in a pattern would turn this whole gate off silently: the counts
    // would go to zero, the budget check would pass on an empty tree, and the
    // suite would stay green. So every scanned component must be doing real
    // work today, except the ones fenced at zero on purpose.
    final dead = <String>[];
    for (final name in scanned) {
      final found = totals[name] ?? 0;
      final fenced = neverAllowed.contains(name);
      if (fenced && found != 0) {
        dead.add('$name: fenced at zero, but found $found');
      }
      if (!fenced && found == 0) {
        dead.add('$name: 0 hits, so the pattern matches nothing');
      }
    }
    expect(
      dead,
      isEmpty,
      reason:
          'the guard only works if its patterns still match the tree; a '
          'component with no hits is a typo, not a clean codebase.\n'
          '${dead.join('\n')}',
    );
  });

  test('the budget does not point at deleted files', () {
    final missing = budget.keys.where(
      (path) => !File('lib/$path').existsSync(),
    );
    expect(missing, isEmpty, reason: 'Drop these from the budget: $missing');
  });
}

/// Occurrences of each [scanned] component in one file's [source].
///
/// Textual, on purpose, like the other source-scan guards: it reads a line the
/// way a reviewer does. Requiring a non-word character before the name keeps
/// `showSnackBar(` out of a `SnackBar(` scan and `_StatusChip(` out of a chip
/// scan without a second whitelist, and `(?:\.\w+)?` still counts the named
/// constructors a call site really writes (`TextButton.icon(`). Comment lines
/// are dropped so a doc snippet showing the forbidden shape is not a use of it.
///
/// One blind spot to know before extending [scanned]: the pattern needs `(` or
/// `.name` right after the identifier, so an explicit type argument
/// (`Foo<T>(...)`) would not match. Every scanned component is non-generic
/// today; add the type-argument case in the same commit as any generic one.
Map<String, int> _usageByComponent(String source, List<String> scanned) {
  final patterns = <String, RegExp>{};
  for (final name in scanned) {
    patterns[name] = RegExp(r'(?:^|[^\w$])' + name + r'(?:\.\w+)?\s*\(');
  }
  final result = <String, int>{};
  for (final line in source.split('\n')) {
    final text = line.trimLeft();
    if (text.startsWith('//') || text.startsWith('*')) continue;
    for (final entry in patterns.entries) {
      final count = entry.value.allMatches(line).length;
      if (count > 0) result[entry.key] = (result[entry.key] ?? 0) + count;
    }
  }
  return result;
}
