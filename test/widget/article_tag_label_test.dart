import 'package:belog/core/design/components/no_wave_pressable.dart';
import 'package:belog/features/blog/presentation/widgets/article_tag_label.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget label) {
  return tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(child: Wrap(children: [label])),
      ),
    ),
  );
}

void main() {
  testWidgets('without a callback the label stays inert', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, const ArticleTagLabel(tag: '诗歌'));

    expect(find.text('诗歌'), findsOneWidget);
    expect(find.byType(NoWavePressable), findsNothing);
    final data = tester
        .getSemantics(find.byType(ArticleTagLabel))
        .getSemanticsData();
    expect(data.flagsCollection.isButton, isFalse, reason: '不可点的标签不该被读屏当成按钮');
    handle.dispose();
  });

  testWidgets('with a callback it is a labelled button with a real target', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var taps = 0;
    await _pump(tester, ArticleTagLabel(tag: '诗歌', onTap: () => taps += 1));

    final size = tester.getSize(find.byType(NoWavePressable));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));

    final data = tester
        .getSemantics(find.byType(ArticleTagLabel))
        .getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.label, '浏览标签「诗歌」的文章');
    expect(find.text('诗歌'), findsOneWidget, reason: '视觉上仍是原来的小标签');

    await tester.tap(find.text('诗歌'));
    expect(taps, 1);
    handle.dispose();
  });

  testWidgets('a short chip sits on the start edge of its target', (
    tester,
  ) async {
    // One character: the drawn chip is narrower than the 48pt target.
    await _pump(tester, ArticleTagLabel(tag: '诗', onTap: () {}));
    final target = tester.getRect(find.byType(NoWavePressable));
    final chip = tester.getRect(
      find.ancestor(of: find.text('诗'), matching: find.byType(Container)).first,
    );
    expect(chip.width, lessThan(target.width));
    expect(chip.left, closeTo(target.left, 0.5));
  });

  testWidgets('the chip keeps its compact drawn size', (tester) async {
    await _pump(tester, ArticleTagLabel(tag: '诗歌', onTap: () {}));

    final chip = tester.getSize(
      find
          .descendant(
            of: find.byType(NoWavePressable),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(chip.height, lessThan(32), reason: '点击目标变大，外观不变');
  });

  testWidgets('the label answers the touch with the shared press state', (
    tester,
  ) async {
    // The label uses the shared pressable, so a press or a focus washes the
    // page the way every other tappable surface does (#421).
    await _pump(tester, ArticleTagLabel(tag: '诗歌', onTap: () {}));

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('诗歌')),
    );
    await tester.pump();
    expect(
      tester.widget<NoWavePressState>(find.byType(NoWavePressState)).engaged,
      isTrue,
      reason: '按下去时页面应该有回应',
    );

    await gesture.up();
    await tester.pump();
    expect(
      tester.widget<NoWavePressState>(find.byType(NoWavePressState)).engaged,
      isFalse,
    );
  });

  testWidgets('a pressed chip does not shrink', (tester) async {
    // A word in a kicker that scales reads as a mistake, so the label
    // asks for the wash without the sink.
    await _pump(tester, ArticleTagLabel(tag: '诗歌', onTap: () {}));

    final before = tester.getSize(find.byType(Container).first);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('诗歌')),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(Container).first), before);
    await gesture.up();
    await tester.pump();
  });
}
