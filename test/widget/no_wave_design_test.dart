import 'package:belog/core/design/cover/no_wave_cover_plate.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/usecases/get_related_articles.dart';
import 'package:belog/features/blog/presentation/widgets/article_cover.dart';
import 'package:belog/features/blog/presentation/widgets/article_reader_header.dart';
import 'package:belog/features/blog/presentation/widgets/blog_card.dart';
import 'package:belog/features/blog/presentation/widgets/blog_grid_item.dart';
import 'package:belog/features/blog/presentation/widgets/related_articles_section.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';

class MockGetRelatedArticles extends Mock implements GetRelatedArticles {}

// Inspect the actual widget builders without mounting the network image or
// issuing a request in a widget test.
class InspectableArticleCover extends ArticleCover {
  const InspectableArticleCover({
    super.key,
    required super.title,
    required super.imageUrl,
    required super.seed,
  });

  Widget inspect(BuildContext context) => super.build(context);
}

Blog article({
  String imageUrl = '',
  String id = 'an-article',
  String title = 'A long article title about a city and its changing seasons',
}) => Blog(
  id: id,
  title: title,
  content: 'An article excerpt that can wrap over several lines.',
  posterId: 'author',
  posterName: 'A writer with a long name',
  imageUrl: imageUrl,
  tags: const ['诗歌', '自定义'],
  updatedAt: DateTime.utc(2026, 10, 31),
);

Widget testApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ThemeMode themeMode = ThemeMode.light,
  double textScale = 1,
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  theme: AppTheme.lightThemeMode,
  darkTheme: AppTheme.darkThemeMode,
  themeMode: themeMode,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: child,
);

void setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  test('themes expose the no-wave paper, ink and accessible accent pairs', () {
    expect(AppTheme.lightThemeMode.scaffoldBackgroundColor, AppPalette.paper);
    expect(AppTheme.darkThemeMode.scaffoldBackgroundColor, AppPalette.ink);
    expect(AppTheme.lightThemeMode.colorScheme.primary, AppPalette.oxblood);
    expect(AppTheme.darkThemeMode.colorScheme.primary, AppPalette.orange);
    expect(AppTheme.darkThemeMode.colorScheme.onPrimary, AppPalette.ink);
  });

  testWidgets(
    'a numbered row keeps one left edge and ends on the author line',
    (tester) async {
      setViewport(tester, const Size(390, 900));
      final blog = article();
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: BlogCard(
              blog: blog,
              index: 2,
              onTap: () {},
              onTagTap: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = tester.getRect(find.byType(BlogCard));
      final ordinal = tester.getRect(find.text('02'));
      final tag = tester.getRect(find.text('Poetry'));
      final title = tester.getRect(find.text(blog.title));
      final author = tester.getRect(find.text('A writer with a long name'));
      final arrow = tester.getRect(find.byIcon(Icons.arrow_forward));
      // The number opens the kicker line, centred with the tags (which sit
      // in 48pt targets) instead of pinned above them in its own column.
      expect(ordinal.left, card.left);
      expect((ordinal.center.dy - tag.center.dy).abs(), lessThan(1));
      // Title and author start on the same edge as the number.
      expect(title.left, card.left);
      expect(author.left, card.left);
      // The arrow finishes the author line, as on the lead story.
      expect((arrow.center.dy - author.center.dy).abs(), lessThan(1));
      expect(arrow.top, greaterThan(title.bottom));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a row quotes the opening between its title and its author', (
    tester,
  ) async {
    setViewport(tester, const Size(390, 900));
    final blog = article();
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            children: [
              BlogCard(blog: blog, index: 2, onTap: () {}),
              BlogCard(blog: blog, quiet: true, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final excerpt = find.text(
      'An article excerpt that can wrap over several lines.',
    );
    // Only the plain row: a quiet row is a pointer, not a preview.
    expect(excerpt, findsOneWidget);
    final row = find.byType(BlogCard).first;
    final title = tester.getRect(
      find.descendant(of: row, matching: find.text(blog.title)),
    );
    final author = tester.getRect(
      find.descendant(
        of: row,
        matching: find.text('A writer with a long name'),
      ),
    );
    final quote = tester.getRect(excerpt);
    expect(quote.top, greaterThan(title.bottom));
    expect(quote.bottom, lessThan(author.top));
    expect(quote.left, title.left);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'article row delegates pointer and keyboard activation without a router',
    (tester) async {
      setViewport(tester, const Size(320, 900));
      final semantics = tester.ensureSemantics();
      try {
        var clicks = 0;
        final blog = article();
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: SingleChildScrollView(
                child: BlogCard(
                  blog: blog,
                  featured: true,
                  index: 1,
                  onTap: () => clicks++,
                ),
              ),
            ),
            textScale: 2,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Poetry'), findsOneWidget);
        expect(find.text('自定义'), findsOneWidget);
        await tester.ensureVisible(find.byType(ArticleCover));
        expect(
          find.bySemanticsLabel(
            RegExp(RegExp.escape('Cover of ${blog.title}')),
          ),
          findsWidgets,
        );
        await tester.ensureVisible(find.text(blog.title));
        await tester.tap(find.text(blog.title));
        expect(clicks, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(clicks, 2);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'cover uses the unmodified HTTP URL and an accessible local fallback',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        const title = 'My article';
        const seed = 'my-article';
        final plate = NoWaveCoverPlate.forSeed(seed);
        await tester.pumpWidget(
          testApp(
            const Scaffold(
              body: ArticleCover(
                title: title,
                imageUrl: 'file:///not-a-network-cover.jpg',
                seed: seed,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CachedNetworkImage), findsNothing);
        expect(find.bySemanticsLabel('Cover of $title'), findsOneWidget);
        final fallback = tester.widget<Image>(find.byType(Image));
        expect((fallback.image as AssetImage).assetName, plate.asset);

        // Inspect the network builder without mounting it: no external request is
        // needed to exercise the exact error/placeholder fallback builders.
        const url = 'https://example.org/media/cover.webp?original=1';
        late CachedNetworkImage networkImage;
        late BuildContext coverContext;
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: Builder(
                builder: (context) {
                  coverContext = context;
                  final cover =
                      const InspectableArticleCover(
                            title: title,
                            imageUrl: url,
                            seed: seed,
                          ).inspect(context)
                          as Semantics;
                  final excluded = cover.child! as ExcludeSemantics;
                  final ratio = excluded.child! as AspectRatio;
                  final background = ratio.child! as ColoredBox;
                  networkImage = background.child! as CachedNetworkImage;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(networkImage.imageUrl, url);
        final error =
            networkImage.errorWidget!(coverContext, url, StateError('offline'))
                as Image;
        final loading = networkImage.placeholder!(coverContext, url) as Image;
        // The placeholder, the failure and the finished frame are the same
        // image: a cover that changes when the request fails reads as a
        // different article, not as a missing picture.
        expect((error.image as AssetImage).assetName, plate.asset);
        expect((loading.image as AssetImage).assetName, plate.asset);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('a cover-less grid gives each article its own plate', (
    tester,
  ) async {
    final plates = [
      for (final id in ['an-article', 'another-article', 'a-third-article'])
        NoWaveCoverPlate.forSeed(id),
    ];
    expect(plates.toSet().length, greaterThan(1));

    for (final id in ['an-article', 'another-article', 'a-third-article']) {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: ArticleCover(title: 'Same title', imageUrl: '', seed: id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image));
      expect(
        (image.image as AssetImage).assetName,
        NoWaveCoverPlate.forSeed(id).asset,
      );
    }
  });

  testWidgets('the title does not choose the plate', (tester) async {
    for (final title in ['First title', 'A completely different later title']) {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: ArticleCover(title: title, imageUrl: '', seed: 'an-article'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image));
      expect(
        (image.image as AssetImage).assetName,
        NoWaveCoverPlate.forSeed('an-article').asset,
      );
    }
  });

  testWidgets(
    'grid and reader header fit large text in both themes and preserve actions',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        for (final size in [const Size(320, 900), const Size(800, 1000)]) {
          setViewport(tester, size);
          for (final mode in [ThemeMode.light, ThemeMode.dark]) {
            var opens = 0;
            var actions = 0;
            final blog = article();
            await tester.pumpWidget(
              testApp(
                Scaffold(
                  body: Builder(
                    builder: (context) => GridView(
                      gridDelegate: blogGridDelegate(context),
                      children: [
                        BlogGridItem(
                          blog: blog,
                          onTap: () => opens++,
                          onLongPress: () => actions++,
                          onActions: () => actions++,
                        ),
                      ],
                    ),
                  ),
                ),
                locale: const Locale('zh'),
                themeMode: mode,
                textScale: 2,
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text(blog.title));
            await tester.tap(find.byTooltip('文章操作'));
            await tester.longPress(find.text(blog.title));
            expect(opens, 1);
            expect(actions, 2);
            expect(tester.takeException(), isNull);

            var authors = 0;
            await tester.pumpWidget(
              testApp(
                Scaffold(
                  body: SingleChildScrollView(
                    child: ArticleReaderHeader(
                      blog: blog,
                      onAuthorTap: () => authors++,
                    ),
                  ),
                ),
                themeMode: mode,
                textScale: 2,
              ),
            );
            await tester.pumpAndSettle();
            await tester.ensureVisible(find.text(blog.posterName!));
            await tester.tap(find.text(blog.posterName!));
            expect(authors, 1);
            expect(tester.takeException(), isNull);
          }
        }
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('related article selection is delegated to the parent', (
    tester,
  ) async {
    final first = article();
    final second = article(id: 'second', title: 'Another article');
    Blog? selected;
    final fetch = MockGetRelatedArticles();
    when(
      () => fetch('current'),
    ).thenAnswer((_) async => Right([first, second]));
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(
            child: RelatedArticlesSection(
              getRelatedArticles: fetch,
              slug: 'current',
              onOpenArticle: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(first.title));
    expect(selected, same(first));
    await tester.ensureVisible(find.text(second.title));
    await tester.tap(find.text(second.title));
    expect(selected, same(second));
  });
}
