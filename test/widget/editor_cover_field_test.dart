import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/features/blog/presentation/editor/editor_cover_field.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('cover placeholder keeps its rounded dashed border options', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: EditorCoverField(onTap: () {})),
      ),
    );

    final border = tester.widget<DottedBorder>(find.byType(DottedBorder));
    expect(border.options, isA<RoundedRectDottedBorderOptions>());
    final options = border.options as RoundedRectDottedBorderOptions;
    expect(options.radius, const Radius.circular(12));
    expect(options.dashPattern, const [6.0, 3.0]);
    expect(options.strokeCap, StrokeCap.round);
  });

  testWidgets('the cover actions are the shared button', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: EditorCoverActions(
            hasCover: true,
            hasPublishedCover: false,
            onPick: () {},
            onChooseFromLibrary: () {},
            onRecrop: () {},
            onClear: () {},
          ),
        ),
      ),
    );

    // Four inline actions, and every one of them the design system's own
    // button: a hand-rolled TextButton would look the same in a diff and
    // would not carry the 48pt target or the busy state.
    final actions = tester
        .widgetList<NoWaveButton>(find.byType(NoWaveButton))
        .toList();
    expect(actions, hasLength(4));
    for (final action in actions) {
      expect(action.variant, NoWaveButtonVariant.quiet);
    }
    // The keys the editor's own tests tap are still on the buttons.
    for (final key in const [
      'editor-cover-pick',
      'editor-cover-library',
      'editor-cover-recrop',
      'editor-cover-clear',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
  });
}
