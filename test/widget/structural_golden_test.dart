import 'package:belog/core/common/entities/user.dart';
import 'package:belog/features/blog/data/models/blog_model.dart';
import 'package:belog/features/blog/data/models/comment_model.dart';
import 'package:belog/features/blog/domain/entities/comment_page.dart';
import 'package:belog/features/blog/presentation/viewer/reader_text_size_controller.dart';
import 'package:belog/features/user/data/models/author_profile_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import '../support/read_aloud_fakes.dart';
import '../support/structural_golden.dart';
import '../support/structural_golden_screens.dart';
import 'read_aloud_navigation_test.dart' show installSpeech;
import 'reader_text_size_test.dart' show MemoryTextSizeStore;
import 'router_test.dart' show Harness;

/// The structural goldens of the five core screens (#443).
///
/// A pixel golden would say "this screen looks the same as it did
/// yesterday", which is a question the machine gets to answer. This one asks
/// what is on the screen - the controls a screen reader reaches, the words
/// it reads, the type they are set in and the boxes they occupy - and every
/// number in it comes out of the widget tree, so the same code writes the
/// same file on every machine.
///
/// The screens are the five `docs/visual-acceptance.md` lists, and the
/// baseline of each one lives in `test/goldens/<name>.structure.txt`. The
/// baselines are recorded by the CI job that owns them: this repository's
/// sandbox has no Flutter SDK, so the only machine that can write a
/// baseline is one that has one.
///
/// Every fixture below is fixed on purpose. The dates are local times (a
/// local date is the same date in every timezone), the articles are the same
/// three in every screen, and the day the feed's dateline reads is pinned -
/// a golden that changed every midnight would be a golden nobody keeps.
void main() {
  setUp(() => GetIt.instance.reset());

  testWidgets('the feed keeps the recorded structure', (tester) async {
    await _capture(tester, _screen('feed'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the reader keeps the recorded structure', (tester) async {
    await _capture(tester, _screen('article'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the sign-in form keeps the recorded structure', (tester) async {
    await _capture(tester, _screen('login'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the profile keeps the recorded structure', (tester) async {
    await _capture(tester, _screen('profile'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the author page keeps the recorded structure', (tester) async {
    await _capture(tester, _screen('author'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

/// The screen the manifest describes.
StructuralGoldenScreen _screen(String name) =>
    structuralGoldenScreens.firstWhere((screen) => screen.name == name);

/// Opens the screen and compares what is on it with the committed baseline.
Future<void> _capture(
  WidgetTester tester,
  StructuralGoldenScreen screen,
) async {
  // The surface every golden is taken on: one phone, one text size, one
  // language, one theme. The capture says so in its second line, so a
  // baseline compared against another setup says so instead of failing with
  // a hundred unrelated lines.
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // The controls are read from the semantics tree, so it has to be on.
  //
  // The handle is disposed at the end of the body rather than in a
  // tear-down: the framework checks that no semantics handle is still open
  // when the body returns, and the tear-downs run after that check.
  final semantics = tester.ensureSemantics();

  final harness = Harness();
  // What production registers around the reader: read-aloud and the
  // reader's text size, so the reader is the real one, toolbar and player
  // included.
  final engine = FakeSpeechEngine();
  installSpeech(engine);
  final textSize = ReaderTextSizeController(MemoryTextSizeStore());
  GetIt.instance.registerSingleton<ReaderTextSizeController>(textSize);
  addTearDown(() async {
    await harness.dispose();
    await engine.close();
    textSize.dispose();
  });

  _stub(harness, screen);
  if (screen.signedIn) {
    harness.appUserCubit.updateUser(_reader());
  }
  harness.buildRouter(initialLocation: screen.route, clock: () => _goldenDay);
  await harness.pump(
    tester,
    locale: const Locale('en'),
    textScale: 1,
    disableAnimations: true,
    themeMode: ThemeMode.light,
  );
  await tester.pumpAndSettle();

  await expectStructuralGolden(tester, screen.name);
  semantics.dispose();
}

/// The day the feed's dateline reads.
///
/// A local time on purpose: `DateTime.utc(...)` would be a different date in
/// a timezone far enough from UTC, and the baseline would change with the
/// runner's clock settings instead of with the code.
final DateTime _goldenDay = DateTime(2026, 1, 2, 12);

/// The signed-in reader the profile screen belongs to.
User _reader() => User(
  id: 'reader',
  email: 'reader@example.invalid',
  name: 'Lin Yu',
  updatedAt: DateTime(2025, 1, 2, 12),
);

/// The body every article carries.
const String _paragraph =
    'The city at night is a page nobody finished. Street lamps come on one '
    'by one and cut the road into tidy paragraphs.';

/// The articles the feed, the reader and the author page show.
///
/// The dates are local times for the same reason the golden's day is: a
/// local date reads the same in every timezone, so the baseline is the same
/// file on every machine.
List<BlogModel> _articles() => <BlogModel>[
  BlogModel(
    id: structuralGoldenArticleSlug,
    title: 'An unfinished page: notes on the city at night',
    content: _paragraph,
    summary: 'Street lamps cut the road into tidy paragraphs.',
    posterId: 'author',
    posterName: 'Lin Yu',
    imageUrl: '',
    tags: const ['essay', 'city'],
    updatedAt: DateTime(2025, 6, 1, 12),
  ),
  BlogModel(
    id: 'second',
    title: 'A second page, still unfinished',
    content: _paragraph,
    summary: '',
    posterId: 'author',
    posterName: 'Lin Yu',
    imageUrl: '',
    tags: const ['essay'],
    updatedAt: DateTime(2025, 6, 2, 12),
  ),
];

/// The conversation under the article.
CommentPage _comments() => CommentPage(
  items: <CommentModel>[
    CommentModel(
      id: 'c1',
      articleId: structuralGoldenArticleSlug,
      authorId: 'reader',
      authorName: 'A reader',
      parentCommentId: null,
      content: 'The paragraph about the lamps stayed with me all evening.',
      createdAt: DateTime(2025, 6, 2, 12),
      replies: const [],
    ),
  ],
  nextCursor: null,
);

/// The author the author page belongs to.
AuthorProfileModel _author() => AuthorProfileModel(
  userId: 'author',
  displayName: 'Lin Yu',
  bio: 'Writes about the city after dark.',
  avatarUrl: '',
  websiteUrl: '',
  followerCount: 12,
  followingCount: 3,
  isFollowing: false,
  updatedAt: DateTime(2025, 5, 1, 12),
);

/// What the fake backend answers while the screen is open.
///
/// The harness already answers most of it; a screen only gets the stubs it
/// needs to have something to show. The sign-in form and the profile read
/// nothing the harness has not already answered, so they have no entry.
final Map<String, void Function(Harness)> _stubs =
    <String, void Function(Harness)>{
      'feed': (Harness harness) {
        when(
          () => harness.remote.getAllBlogs(page: 1),
        ).thenAnswer((_) async => _articles());
      },
      'article': (Harness harness) {
        when(
          () => harness.remote.getBlogById(any()),
        ).thenAnswer((_) async => _articles().first);
        when(
          () => harness.remote.getRelatedArticles(any()),
        ).thenAnswer((_) async => _articles().skip(1).toList());
        when(
          () => harness.commentRemote.getComments(any()),
        ).thenAnswer((_) async => _comments());
      },
      'author': (Harness harness) {
        when(
          () => harness.authorRemote.getAuthorProfile(any()),
        ).thenAnswer((_) async => _author());
        when(
          () => harness.remote.getAuthorArticles(
            any(),
            kind: any(named: 'kind'),
            offset: any(named: 'offset'),
            limit: any(named: 'limit'),
          ),
        ).thenAnswer((_) async => _articles().take(1).toList());
      },
    };

/// The stubs every screen needs, whatever it shows.
///
/// A like button asks whether the reader has liked the article it sits on,
/// and any screen that shows an article card can ask.
void _stubShared(Harness harness) {
  when(
    () => harness.remote.isBlogLikedByUser(any(), any()),
  ).thenAnswer((_) async => false);
}

/// Installs the stubs the screen needs.
void _stub(Harness harness, StructuralGoldenScreen screen) {
  _stubShared(harness);
  _stubs[screen.name]?.call(harness);
}
