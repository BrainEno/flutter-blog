import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/design/components/no_wave_sliding_tabs.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_mapping_rollup.dart';
import 'package:belog/features/blog/domain/usecases/get_all_blogs.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:belog/features/blog/presentation/pages/blog_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import '../support/locale_test_support.dart';

class _GetFeed implements GetAllBlogs {
  _GetFeed(this.handler);

  final Future<Either<Failure, BlogFeedPage>> Function(GetAllBlogsParams)
  handler;

  @override
  Future<Either<Failure, BlogFeedPage>> call(GetAllBlogsParams params) =>
      handler(params);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Blog _blog(String id) => Blog(
  id: id,
  title: 'Article $id',
  content: 'Body',
  posterId: 'author',
  imageUrl: '',
  tags: const [],
  updatedAt: DateTime.utc(2026),
);

User _user(String id) => User(
  id: id,
  email: '$id@example.invalid',
  name: 'Reader',
  updatedAt: DateTime.utc(2026),
);

Future<void> _pumpPage(
  WidgetTester tester, {
  required BlogBloc feed,
  required AppUserCubit user,
  required Locale locale,
  double textScale = 1,
}) async {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const BlogPage()),
      GoRoute(
        path: '/notion-source',
        builder: (_, _) => const Scaffold(body: Text('Notion source page')),
      ),
      GoRoute(
        path: '/login',
        builder: (_, state) => Scaffold(
          body: Text(
            'Login redirect: ${state.uri.queryParameters['redirect']}',
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<BlogBloc>.value(value: feed),
        BlocProvider<AppUserCubit>.value(value: user),
        BlocProvider<LocaleBloc>(create: (_) => systemLocaleBloc()),
      ],
      child: MaterialApp.router(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
}

/// The feed's own vertical list. The feed switch above it scrolls sideways,
/// so "the first Scrollable" is no longer the feed.
final Finder _feedList = find
    .byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    )
    .first;

/// Taps a feed word, scrolling the row first: with 2x text on a narrow screen
/// the later words start off screen, as they would for a reader.
Future<void> _tapFeed(WidgetTester tester, String label) async {
  final tab = find.widgetWithText(NoWaveSlidingTab, label);
  await tester.ensureVisible(tab);
  await tester.pumpAndSettle();
  await tester.tap(tab);
}

void main() {
  for (final locale in [const Locale('zh'), const Locale('en')]) {
    testWidgets(
      '${locale.languageCode} switches feeds and clears on sign-out',
      (tester) async {
        final l10n = lookupAppLocalizations(locale);
        final requests = <GetAllBlogsParams>[];
        final user = AppUserCubit()..updateUser(_user('viewer-A'));
        final feed = BlogBloc(
          getAllBlogs: _GetFeed((params) async {
            requests.add(params);
            return Right(
              BlogFeedPage(
                blogs: [_blog(params.kind.name)],
                source: BlogFeedSource.network,
              ),
            );
          }),
        );
        addTearDown(feed.close);
        addTearDown(user.close);
        await _pumpPage(tester, feed: feed, user: user, locale: locale);
        await tester.pumpAndSettle();
        expect(find.text('Article latest'), findsOneWidget);

        await _tapFeed(tester, l10n.feedTabFeatured);
        await tester.pumpAndSettle();
        expect(find.text('Article featured'), findsOneWidget);
        expect(requests.last.kind, BlogFeedKind.featured);
        bool selected(String label) => tester
            .widget<NoWaveSlidingTab>(
              find.widgetWithText(NoWaveSlidingTab, label),
            )
            .selected;
        expect(selected(l10n.feedTabFeatured), isTrue);
        expect(selected(l10n.feedTabLatest), isFalse);

        await _tapFeed(tester, l10n.feedTabPopular);
        await tester.pumpAndSettle();
        expect(find.text('Article popular'), findsOneWidget);
        expect(find.text(l10n.feedPopularDescription), findsOneWidget);
        expect(requests.last.kind, BlogFeedKind.popular);

        await _tapFeed(tester, l10n.feedTabFollowing);
        await tester.pumpAndSettle();
        expect(find.text('Article following'), findsOneWidget);
        expect(requests.last.kind, BlogFeedKind.following);
        expect(requests.last.expectedViewerId, 'viewer-A');

        user.updateUser(null);
        // Deliver the cubit's asynchronous stream notification before the
        // next frame, as it is delivered in the real event loop.
        await tester.idle();
        await tester.pump();
        expect(find.text('Article following'), findsNothing);
        await tester.pumpAndSettle();
        expect(find.text('Article latest'), findsOneWidget);
        expect((feed.state as BlogLoaded).kind, BlogFeedKind.latest);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('${locale.languageCode} shows distinct empty states at 2x', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        final l10n = lookupAppLocalizations(locale);
        final user = AppUserCubit()..updateUser(_user('viewer-A'));
        final feed = BlogBloc(
          getAllBlogs: _GetFeed(
            (_) async => const Right(
              BlogFeedPage(blogs: [], source: BlogFeedSource.network),
            ),
          ),
        );
        addTearDown(feed.close);
        addTearDown(user.close);
        await _pumpPage(
          tester,
          feed: feed,
          user: user,
          locale: locale,
          textScale: 2,
        );
        await tester.pumpAndSettle();

        await _tapFeed(tester, l10n.feedTabFeatured);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(find.text(l10n.feedFeaturedEmpty), findsOneWidget);

        await _tapFeed(tester, l10n.feedTabPopular);
        await tester.pumpAndSettle();
        // At 2x text the status can be below the initial viewport.
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(find.text(l10n.feedPopularEmpty), findsOneWidget);
        await _tapFeed(tester, l10n.feedTabFollowing);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(find.text(l10n.feedFollowingEmpty), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('the depth-limited most-saved list names where to continue', (
    tester,
  ) async {
    const locale = Locale('en');
    final l10n = lookupAppLocalizations(locale);
    final requests = <GetAllBlogsParams>[];
    final user = AppUserCubit();
    final feed = BlogBloc(
      popularMaxOffset: 20,
      getAllBlogs: _GetFeed((params) async {
        requests.add(params);
        return Right(
          BlogFeedPage(
            blogs: List.generate(
              kBlogPageSize,
              (i) => _blog('${params.kind.name}-${params.page}-$i'),
            ),
            source: BlogFeedSource.network,
          ),
        );
      }),
    );
    addTearDown(feed.close);
    addTearDown(user.close);
    await _pumpPage(tester, feed: feed, user: user, locale: locale);
    await tester.pumpAndSettle();
    await _tapFeed(tester, l10n.feedTabPopular);
    await tester.pumpAndSettle();
    // Three full pages reach the bound; the fourth load-more stops locally.
    for (var i = 0; i < 3; i++) {
      feed.add(const BlogLoadMore());
      await tester.pumpAndSettle();
    }
    final loaded = feed.state as BlogLoaded;
    expect(loaded.kind, BlogFeedKind.popular);
    expect(loaded.depthLimited, isTrue);
    expect(requests.map((request) => request.page), [
      1,
      1,
      2,
      3,
    ], reason: 'the refused page is never requested');
    expect(find.text(l10n.feedNoMore), findsNothing);

    await tester.scrollUntilVisible(
      find.widgetWithText(TextButton, l10n.feedPopularDepthAction),
      400,
      scrollable: _feedList,
    );
    expect(find.text(l10n.feedPopularDepthLimit), findsOneWidget);
    await tester.tap(
      find.widgetWithText(TextButton, l10n.feedPopularDepthAction),
    );
    await tester.pumpAndSettle();
    expect(feed.state.kind, BlogFeedKind.latest);
    expect(requests.last.kind, BlogFeedKind.latest);
    expect(find.text(l10n.feedPopularDepthLimit), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reattaching with a different viewer clears the old feed', (
    tester,
  ) async {
    final requests = <GetAllBlogsParams>[];
    final feed = BlogBloc(
      getAllBlogs: _GetFeed((params) async {
        requests.add(params);
        return Right(
          BlogFeedPage(
            blogs: [_blog(params.kind.name)],
            source: BlogFeedSource.network,
          ),
        );
      }),
    );
    feed.add(
      const BlogFetchFirstPage(
        kind: BlogFeedKind.following,
        viewerId: 'viewer-A',
      ),
    );
    await tester.pump();
    expect(feed.state, isA<BlogLoaded>());
    final user = AppUserCubit()..updateUser(_user('viewer-B'));
    addTearDown(feed.close);
    addTearDown(user.close);

    await _pumpPage(tester, feed: feed, user: user, locale: const Locale('en'));
    expect(find.text('Article following'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Article latest'), findsOneWidget);
    expect((feed.state as BlogLoaded).kind, BlogFeedKind.latest);
    expect(requests.last.kind, BlogFeedKind.latest);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signed-out following leads to login without a feed request', (
    tester,
  ) async {
    final requests = <GetAllBlogsParams>[];
    final user = AppUserCubit();
    final feed = BlogBloc(
      getAllBlogs: _GetFeed((params) async {
        requests.add(params);
        return const Right(
          BlogFeedPage(blogs: [], source: BlogFeedSource.network),
        );
      }),
    );
    addTearDown(feed.close);
    addTearDown(user.close);
    await _pumpPage(tester, feed: feed, user: user, locale: const Locale('en'));
    await tester.pumpAndSettle();
    await _tapFeed(tester, 'Following');
    await tester.pumpAndSettle();

    expect(find.text('Login redirect: /'), findsOneWidget);
    expect(
      requests.every((request) => request.kind == BlogFeedKind.latest),
      isTrue,
    );
  });

  testWidgets('a table whose columns do not read says so above the list', (
    tester,
  ) async {
    const locale = Locale('en');
    final l10n = lookupAppLocalizations(locale);
    final user = AppUserCubit();
    final feed = BlogBloc(
      getAllBlogs: _GetFeed((params) async {
        return Right(
          BlogFeedPage(
            blogs: List.generate(4, (i) => _blog('a$i')),
            source: BlogFeedSource.network,
            mappingFindings: [
              const NotionMappingFinding(
                issue: NotionPropertyIssue(
                  field: 'date',
                  name: 'Published',
                  problem: NotionPropertyProblem.wrongType,
                  foundType: 'checkbox',
                ),
                rows: 12,
              ),
            ],
          ),
        );
      }),
    );
    addTearDown(feed.close);
    addTearDown(user.close);
    await _pumpPage(tester, feed: feed, user: user, locale: locale);
    await tester.pumpAndSettle();

    expect(find.text(l10n.notionMappingFeedNotice(1)), findsOneWidget);
    // The sentence is the settings page's own, and the number is the count the
    // rows carried: one voice for one fact, in both places (ADR 0016).
    final wrongType = l10n.notionSourceIssueType(
      'Publication date',
      'Published',
      'checkbox',
    );
    expect(
      find.text('$wrongType ${l10n.notionMappingFindingRows(12)}'),
      findsOneWidget,
    );

    await tester.tap(
      find.widgetWithText(TextButton, l10n.notionMappingFeedAction),
    );
    await tester.pumpAndSettle();
    expect(find.text('Notion source page'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only three columns are named, and the rest is counted', (
    tester,
  ) async {
    const locale = Locale('en');
    final l10n = lookupAppLocalizations(locale);
    NotionMappingFinding report(String field, String name) {
      return NotionMappingFinding(
        issue: NotionPropertyIssue(
          field: field,
          name: name,
          problem: NotionPropertyProblem.absent,
        ),
        rows: 3,
      );
    }

    final user = AppUserCubit();
    final feed = BlogBloc(
      getAllBlogs: _GetFeed((params) async {
        return Right(
          BlogFeedPage(
            blogs: List.generate(4, (i) => _blog('a$i')),
            source: BlogFeedSource.network,
            mappingFindings: [
              report('date', 'Published'),
              report('tags', 'Tags'),
              report('status', 'Status'),
              report('summary', 'Summary'),
            ],
          ),
        );
      }),
    );
    addTearDown(feed.close);
    addTearDown(user.close);
    await _pumpPage(tester, feed: feed, user: user, locale: locale);
    await tester.pumpAndSettle();

    // A wall of diagnostics over a feed is a wall a reader walks past. The
    // settings page the action leads to lists all of them.
    expect(find.text(l10n.notionMappingFeedNotice(4)), findsOneWidget);
    expect(find.text(l10n.notionMappingFeedMore(1)), findsOneWidget);
    final absent = l10n.notionSourceIssueAbsent(
      'Publication date',
      'Published',
    );
    expect(
      find.text('$absent ${l10n.notionMappingFindingRows(3)}'),
      findsOneWidget,
    );
    // The fourth column of the same report is not on screen; its line is the
    // count above, and the settings page is where all of them are listed.
    expect(
      find.textContaining(l10n.notionSourceIssueAbsent('Summary', 'Summary')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a capped answer is said, and a clean table is silent', (
    tester,
  ) async {
    const locale = Locale('en');
    final l10n = lookupAppLocalizations(locale);
    final user = AppUserCubit();
    final feed = BlogBloc(
      getAllBlogs: _GetFeed((params) async {
        return Right(
          BlogFeedPage(
            blogs: List.generate(4, (i) => _blog('a$i')),
            source: BlogFeedSource.network,
            incompleteReason: 'row_limit_exceeded',
          ),
        );
      }),
    );
    addTearDown(feed.close);
    addTearDown(user.close);
    await _pumpPage(tester, feed: feed, user: user, locale: locale);
    await tester.pumpAndSettle();

    // The rows are real and the list is usable; only the belief that the reader
    // has reached the end of the table would be wrong.
    expect(find.text(l10n.feedIncompleteNotice), findsOneWidget);
    expect(find.textContaining(l10n.notionMappingFeedNotice(1)), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
