import 'package:belog/core/design/components/no_wave_link_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    TextDirection direction = TextDirection.ltr,
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  /// The button's own content padding, resolved for [direction].
  ///
  /// The rendered rectangle cannot answer this: a button's tap target is
  /// padded out to 48pt around its content, so the box on screen is wider
  /// than the padding the component asked for.
  EdgeInsets contentPadding(WidgetTester tester, TextDirection direction) {
    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    final padding = style.padding!.resolve(const <WidgetState>{})!;
    return padding.resolve(direction);
  }

  testWidgets('the label starts on the column edge', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(label: 'Browse', onPressed: null),
    );

    // A plain TextButton pads its label on both sides, so a link placed
    // under a heading or a name started a step in from everything it
    // belonged to. This one keeps only the gap to whatever follows it.
    final padding = contentPadding(tester, TextDirection.ltr);
    expect(padding.left, 0);
    expect(padding.right, moreOrLessEquals(NoWaveSpacing.small));
  });

  testWidgets('the target is 48pt tall even with no padding of its own', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(label: 'Browse', onPressed: null),
    );

    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    expect(
      style.minimumSize!.resolve(const <WidgetState>{})!.height,
      moreOrLessEquals(NoWaveSizes.tapTarget),
    );
  });

  testWidgets('padding moves the label and the target with it', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Clear',
        onPressed: null,
        padding: EdgeInsetsDirectional.only(start: NoWaveSpacing.medium),
      ),
    );

    // A link that has to clear the word before it needs the gap on its own
    // side, so the target grows with it instead of the label sliding under
    // the neighbour.
    final padding = contentPadding(tester, TextDirection.ltr);
    expect(padding.left, moreOrLessEquals(NoWaveSpacing.medium));
  });

  testWidgets('padding follows the reading direction', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Clear',
        onPressed: null,
        padding: EdgeInsetsDirectional.only(start: NoWaveSpacing.medium),
      ),
      direction: TextDirection.rtl,
    );

    // "Start" is the reading-order side, so in Arabic the gap goes on the
    // right. A hard-coded EdgeInsets would put it on the left and the link
    // would sit against the wrong thing.
    final padding = contentPadding(tester, TextDirection.rtl);
    expect(padding.right, moreOrLessEquals(NoWaveSpacing.medium));
    expect(padding.left, 0);
  });

  testWidgets('the label style is the caller\'s', (tester) async {
    const style = TextStyle(fontWeight: FontWeight.w700, fontSize: 13);
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Back to the article',
        onPressed: null,
        labelStyle: style,
      ),
    );

    final text = tester.widget<Text>(find.text('Back to the article'));
    expect(text.style?.fontWeight, FontWeight.w700);
    expect(text.style?.fontSize, 13);
  });

  testWidgets('a label that does not fit is cut at maxLines', (tester) async {
    await pump(
      tester,
      const SizedBox(
        width: 80,
        child: NoWaveLinkButton(
          label: 'Back to the article',
          onPressed: null,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );

    final text = tester.widget<Text>(find.text('Back to the article'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    // The row the label sits in must not be what makes the page scroll
    // sideways.
    expect(tester.takeException(), isNull);
  });

  testWidgets('the icon leads the label and the arrow follows it', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Choose a voice',
        onPressed: null,
        icon: Icons.record_voice_over,
        forward: true,
      ),
    );

    final icon = tester.getRect(find.byIcon(Icons.record_voice_over));
    final label = tester.getRect(find.text('Choose a voice'));
    final arrow = tester.getRect(find.byIcon(Icons.arrow_forward));
    expect(icon.right, lessThanOrEqualTo(label.left));
    expect(arrow.left, greaterThanOrEqualTo(label.right));
  });

  testWidgets('a disabled link still reads as a link', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(label: 'Browse', onPressed: null),
    );

    final button = tester.widget<TextButton>(find.byType(TextButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('a link is as wide as its word until it is asked otherwise', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(label: 'Browse', onPressed: null),
    );

    // A link that lives in a sentence is as wide as the word in it; the
    // 48pt the platform asks for is a height, not a width.
    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    expect(style.minimumSize!.resolve(const <WidgetState>{})!.width, 0);
  });

  testWidgets('a link that asks for a full target keeps the whole width', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Reply',
        onPressed: null,
        minimumWidth: NoWaveSizes.tapTarget,
      ),
    );

    // The word is short - two glyphs in Chinese - and the target is not:
    // a finger needs 48pt of it whatever the language calls the action.
    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    expect(
      style.minimumSize!.resolve(const <WidgetState>{})!.width,
      moreOrLessEquals(NoWaveSizes.tapTarget),
    );
  });

  testWidgets('the word stands at the start of its target when asked', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Ok',
        onPressed: null,
        minimumWidth: NoWaveSizes.tapTarget,
        alignment: AlignmentDirectional.centerStart,
      ),
    );

    // A row of targets reads as one line of words when they all start at
    // the same edge.
    final target = tester.getRect(find.byType(TextButton));
    final word = tester.getRect(find.text('Ok'));
    expect(word.left, moreOrLessEquals(target.left, epsilon: 0.5));
  });

  testWidgets('a link centres its word in the target by default', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Ok',
        onPressed: null,
        minimumWidth: NoWaveSizes.tapTarget,
      ),
    );

    final target = tester.getRect(find.byType(TextButton));
    final word = tester.getRect(find.text('Ok'));
    expect(word.left, greaterThan(target.left));
  });

  testWidgets('the glyph keeps the default gap to the word', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Choose a voice',
        onPressed: null,
        icon: Icons.record_voice_over,
      ),
    );

    final icon = tester.getRect(find.byIcon(Icons.record_voice_over));
    final word = tester.getRect(find.text('Choose a voice'));
    expect(
      icon.right,
      moreOrLessEquals(word.left - NoWaveSpacing.small, epsilon: 0.5),
    );
  });

  testWidgets('the glyph sits at the gap the caller asks for', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Choose a voice',
        onPressed: null,
        icon: Icons.record_voice_over,
        iconGap: NoWaveSpacing.xs,
      ),
    );

    // A comment's verbs sit close to their glyph: the gap is the space
    // between two parts of one word, not two parts of a sentence.
    final icon = tester.getRect(find.byIcon(Icons.record_voice_over));
    final word = tester.getRect(find.text('Choose a voice'));
    expect(
      icon.right,
      moreOrLessEquals(word.left - NoWaveSpacing.xs, epsilon: 0.5),
    );
  });

  testWidgets('the glyph takes the colour of the word it belongs to', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Muted',
        onPressed: null,
        icon: Icons.reply,
        labelStyle: TextStyle(color: Colors.teal),
      ),
    );

    // A muted link must not carry a bright mark beside its muted words.
    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    final ink = style.foregroundColor!.resolve(const <WidgetState>{});
    expect(ink, Colors.teal);
    expect(style.iconColor!.resolve(const <WidgetState>{}), Colors.teal);
    final word = tester.widget<Text>(find.text('Muted'));
    expect(word.style?.color, Colors.teal);
  });

  testWidgets('the caller\'s colour reaches the word and the glyph', (
    tester,
  ) async {
    await pump(
      tester,
      // A link that can be pressed: a disabled one wears the theme's
      // disabled ink instead of the colour its caller asked for.
      NoWaveLinkButton(
        label: 'Muted',
        onPressed: () {},
        icon: Icons.reply,
        foregroundColor: Colors.orange,
      ),
    );

    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    final ink = style.foregroundColor!.resolve(const <WidgetState>{});
    expect(ink, Colors.orange);
    expect(style.iconColor!.resolve(const <WidgetState>{}), Colors.orange);
    // A word with no style of its own takes the link's colour.
    final word = DefaultTextStyle.of(tester.element(find.text('Muted')));
    expect(word.style.color, Colors.orange);
  });

  testWidgets('a disabled link wears the theme\'s disabled ink', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Muted',
        onPressed: null,
        icon: Icons.reply,
        foregroundColor: Colors.orange,
      ),
    );

    // A link that cannot be pressed says so in the theme's muted ink, not
    // in the colour its caller asked for: the caller colours an action
    // that works, and the theme colours one that does not - with the same
    // 97 parts of 255 the app's own disabled controls wear.
    final scheme = Theme.of(tester.element(find.text('Muted'))).colorScheme;
    final word = DefaultTextStyle.of(tester.element(find.text('Muted')));
    expect(
      word.style.color,
      scheme.onSurface.withAlpha(NoWaveOpacity.disabledAlpha),
    );
  });

  testWidgets('a link takes the theme\'s ink in the dark theme', (
    tester,
  ) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Browse',
        onPressed: null,
        icon: Icons.category_outlined,
      ),
      brightness: Brightness.dark,
    );

    // The link is the page's ink and its glyph is the link's ink: a dark
    // theme must not leave a bright mark beside dark words.
    final scheme = Theme.of(tester.element(find.text('Browse'))).colorScheme;
    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    expect(
      style.foregroundColor!.resolve(const <WidgetState>{}),
      scheme.onSurface,
    );
    expect(style.iconColor!.resolve(const <WidgetState>{}), scheme.onSurface);
  });

  testWidgets('a disabled link keeps the whole target', (tester) async {
    await pump(
      tester,
      const NoWaveLinkButton(
        label: 'Ok',
        onPressed: null,
        minimumWidth: NoWaveSizes.tapTarget,
      ),
    );

    // A link that cannot be pressed still has to be found: the disabled
    // state must not shrink the target under the reader's finger.
    final button = tester.widget<TextButton>(find.byType(TextButton));
    expect(button.onPressed, isNull);
    final size = button.style!.minimumSize!.resolve(const <WidgetState>{})!;
    expect(size.width, moreOrLessEquals(NoWaveSizes.tapTarget));
    expect(size.height, moreOrLessEquals(NoWaveSizes.tapTarget));
  });

  testWidgets('a link fits 320dp at the largest text', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(
          body: SizedBox(
            width: 320,
            child: NoWaveLinkButton(
              label: 'Back to the article',
              onPressed: null,
              icon: Icons.arrow_back,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );

    // The narrowest phone at twice the text: the link gives up the end of
    // its word rather than pushing the page sideways.
    expect(tester.takeException(), isNull);
    expect(find.text('Back to the article'), findsOneWidget);
  });
}
