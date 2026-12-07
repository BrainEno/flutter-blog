import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/features/blog/domain/entities/category_ref.dart';
import 'package:belog/features/blog/presentation/editor/editor_category_selector.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  Future<void> pump(
    WidgetTester tester, {
    List<CategoryRef> categories = const [],
    List<String> selectedIds = const [],
    bool isLoading = false,
    bool hasFailed = false,
    ValueChanged<List<String>>? onChanged,
    VoidCallback? onRetry,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: EditorCategorySelector(
            categories: categories,
            selectedIds: selectedIds,
            isLoading: isLoading,
            hasFailed: hasFailed,
            onChanged: onChanged ?? (_) {},
            onRetry: onRetry ?? () {},
          ),
        ),
      ),
    );
  }

  testWidgets('the retry action is the design system button', (tester) async {
    var retried = 0;
    await pump(tester, hasFailed: true, onRetry: () => retried++);

    // The catalog did not load, so the row offers one way out of it. That
    // action is the shared button: a hand-rolled TextButton would look the
    // same in a diff and would not carry the 48pt target.
    final retry = tester.widget<NoWaveButton>(
      find.widgetWithText(NoWaveButton, l10n.editorCategoryRetry),
    );
    expect(retry.variant, NoWaveButtonVariant.quiet);

    await tester.tap(find.text(l10n.editorCategoryRetry));
    expect(retried, 1);
  });

  testWidgets('the row says what it is doing instead of offering a retry', (
    tester,
  ) async {
    await pump(tester, isLoading: true);

    expect(find.text(l10n.editorCategoryLoading), findsOneWidget);
    expect(find.byType(NoWaveButton), findsNothing);
  });

  testWidgets('the catalog empty says so rather than offering a retry', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text(l10n.editorCategoryEmpty), findsOneWidget);
    expect(find.byType(NoWaveButton), findsNothing);
  });

  testWidgets('the chips are the only thing in a loaded row', (tester) async {
    await pump(
      tester,
      categories: const [
        CategoryRef(id: '1', slug: 'novel', name: 'Novel'),
        CategoryRef(id: '2', slug: 'essay', name: 'Essay'),
      ],
    );

    expect(find.text('Novel'), findsOneWidget);
    expect(find.text('Essay'), findsOneWidget);
    expect(find.byType(NoWaveButton), findsNothing);
  });
}
