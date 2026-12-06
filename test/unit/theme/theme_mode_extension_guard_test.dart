import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_files.dart';

/// Keeps the theme-vocabulary extension attached to the code that needs it.
///
/// `AppThemeModePresentation` in `lib/core/theme/theme_bloc.dart` turns the
/// storage layer's plain-Dart `AppThemeMode` into Flutter's `ThemeMode`. It
/// looks like dead code: it is declared in a file whose other contents are a
/// bloc, its name is a mouthful, and the field it produces
/// (`ThemeState.themeMode`) has the same name as the getter it defines. A
/// review behind #433 concluded it had no production caller at all and listed
/// it for deletion.
///
/// It does have one: `ThemeBloc` reads the stored preference through it. The
/// review had found the call but read the result as the unrelated
/// `ThemeState.themeMode` field - the two have the same name, which is
/// exactly why the mistake was easy to make.
///
/// That is the risk this test removes. An extension that only the tests call
/// is a public API that reads as load-bearing and is not; a future reader who
/// believes the review will delete it, and the conversion silently moves into
/// the bloc where nobody can see it. So the extension has to keep a caller in
/// `lib/`, and the test says where.
///
/// The check is deliberately narrow: it looks for the extension's own getter
/// being read off a value the extension can apply to. A plain `.themeMode`
/// would not do - `ThemeState` has a field of the same name, and that is the
/// confusion this file exists to prevent.
void main() {
  /// The file that owns the conversion between the two vocabularies.
  const owner = 'lib/core/theme/theme_bloc.dart';

  /// Reads the extension's getter off a stored preference.
  ///
  /// The shape is `(await _store.load()).themeMode`: the extension applies
  /// to `AppThemeMode`, and `ThemePreferenceStore.load()` returns exactly
  /// that type, so the getter is the extension's rather than a field.
  final storageRead = RegExp(r'_store\.load\(\)\)\.themeMode');

  test('the bloc reads the stored preference through the extension', () {
    // The specific call site, asserted so that a refactor which inlines the
    // switch has to update this test rather than quietly leave two mappings.
    final source = File(owner).readAsStringSync();
    expect(
      source,
      contains('extension AppThemeModePresentation'),
      reason: 'the extension is gone; delete this test in the same commit',
    );
    expect(
      storageRead.hasMatch(source),
      isTrue,
      reason:
          'the bloc no longer converts the stored AppThemeMode through the '
          'extension. If that is deliberate, delete the extension in the same '
          'commit instead of leaving it without a production caller - the '
          'review behind #433 concluded the extension was unused while it '
          'was not.',
    );
  });

  test('the extension is defined in exactly one place', () {
    // Two definitions of the same mapping would let the storage vocabulary
    // and the UI vocabulary drift apart, which is the failure #107 was about.
    final definitions = <String>[];
    for (final path in dartFilesUnder('lib')) {
      final relative = path.path.replaceAll(Platform.pathSeparator, '/');
      final source = path.readAsStringSync();
      if (source.contains('extension AppThemeModePresentation')) {
        definitions.add(relative);
      }
    }
    expect(
      definitions,
      [owner],
      reason:
          'The AppThemeMode -> ThemeMode conversion must be defined once. '
          'Found: ${definitions.join(', ')}',
    );
  });

  test('no other file converts the storage mode by hand', () {
    // A second switch - `AppThemeMode.light => ThemeMode.light` written out
    // somewhere else - would be the conversion drifting, which is what the
    // extension exists to prevent. The switch is recognised by its shape:
    // the storage enum on the left, the Flutter enum on the right.
    final handwritten = <String>[];
    for (final path in dartFilesUnder('lib')) {
      final relative = path.path.replaceAll(Platform.pathSeparator, '/');
      if (relative == owner) continue;
      final source = path.readAsStringSync();
      final pattern = RegExp(
        r'AppThemeMode\.(system|light|dark)\s*=>\s*ThemeMode\.',
      );
      if (pattern.hasMatch(source)) handwritten.add(relative);
    }
    expect(
      handwritten,
      isEmpty,
      reason:
          'These files convert AppThemeMode to ThemeMode by hand. Read '
          'AppThemeModePresentation instead: ${handwritten.join(', ')}',
    );
  });

  test('the scan can still see the extension', () {
    // A gate that matches nothing is worse than no gate: it says the rule
    // holds about a tree it never looked at.
    final source = File(owner).readAsStringSync();
    expect(
      source.contains('extension AppThemeModePresentation'),
      isTrue,
      reason: 'the extension declaration moved out of $owner',
    );
    expect(
      storageRead.hasMatch(source),
      isTrue,
      reason: 'the storage read through the extension is gone',
    );
  });
}
