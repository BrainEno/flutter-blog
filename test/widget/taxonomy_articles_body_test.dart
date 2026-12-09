import 'package:belog/core/design/components/no_wave_end_mark.dart';
import 'package:belog/core/design/components/no_wave_refresh.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/presentation/bloc/taxonomy_articles/taxonomy_articles_view_state.dart';
import 'package:belog/features/blog/presentation/bloc/taxonomy_articles/taxonomy_paging.dart';
import 'package:belog/features/blog/presentation/pages/taxonomy_articles_view.dart';
import 'package:belog/features/blog/presentation/widgets/blog_feed_skeleton.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The body both taxonomy browsers share (#428).
///
/// "Browse one tag" and "browse one category" are the same user action, and
/// the body is where that is written down: the skeleton, the failure, the
/// empty list, the list of articles, the next page and its retry. What the
/// browser adds is its sentences, and that is what these tests hold it to -
/// the body must say what the browser said, in the browser's own words.
Blog _blog(String id, String title) => Blog(
  id: id,
  title: title,
  content: '正文',
  posterId: 'u1',
  imageUrl: '',
  tags: const [],
  updatedAt: DateTime.utc(2026),
);

/// The title once the taxonomy is known.
Widget _resolvedTitle(BuildContext context, String name) => Text(name);

/// A page of articles, as a browser hands it over.
///
/// The factory is the browser's own: it decides whether a page with no rows
/// is an empty taxonomy or a list, and the test uses it so that the test
/// and the browser cannot disagree about which is which.
TaxonomyArticlesViewState _listing({
  String name = '随笔',
  List<Blog>? articles,
  bool hasMore = false,
  bool loadingMore = false,
  Failure? loadMoreFailure,
}) {
  return TaxonomyArticlesViewState.of(
    name: name,
    articles: articles ?? [_blog('a', '随笔一则')],
    paging: TaxonomyPaging(
      hasMore: hasMore,
      loadingMore: loadingMore,
      loadMoreFailure: loadMoreFailure,
    ),
  );
}

/// The state of a browser that has not found its taxonomy.
const _notFound = TaxonomyArticlesViewNotFound('essay-1a2b');

void main() {
  var retries = 0;
  var refreshes = 0;
  var moreRequests = 0;
  var moreRetries = 0;

  setUp(() {
    retries = 0;
    refreshes = 0;
    moreRequests = 0;
    moreRetries = 0;
  });

  /// The body as the two pages use it, with the sentences a category browser
  /// would pass in.
  Future<void> pumpBody(
    WidgetTester tester, {
    required TaxonomyArticlesViewState state,
    TaxonomyArticlesWording? wording,
  }) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TaxonomyArticlesBody(
            state: state,
            wording:
                wording ??
                TaxonomyArticlesWording(
                  notFound: (address) => '找不到这个分类：$address',
                  empty: (name) => '「$name」下还没有文章',
                ),
            onRetry: () => retries += 1,
            onRefresh: () async {
              refreshes += 1;
            },
            onLoadMore: () => moreRequests += 1,
            onRetryMore: () => moreRetries += 1,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// The title as the two pages use it: a pending title, and a resolved one
  /// for the browser that has one.
  Future<void> pumpTitle(
    WidgetTester tester, {
    required TaxonomyArticlesViewState state,
    bool withResolved = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          appBar: AppBar(
            title: TaxonomyArticlesTitle(
              state: state,
              pending: (context) => const Text('分类'),
              resolved: withResolved ? _resolvedTitle : null,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a browser that is still looking shows the skeleton', (
    tester,
  ) async {
    await pumpBody(tester, state: const TaxonomyArticlesViewLoading());

    expect(find.byType(BlogFeedSkeleton), findsOneWidget);
    expect(find.text('找不到这个分类：essay-1a2b'), findsNothing);
  });

  testWidgets("a taxonomy that is not there says the browser's sentence", (
    tester,
  ) async {
    await pumpBody(tester, state: _notFound);

    expect(find.text('找不到这个分类：essay-1a2b'), findsOneWidget);
    // And a way on: the reader may have followed a stale link.
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('a failure says what failed and offers a retry', (tester) async {
    await pumpBody(
      tester,
      state: TaxonomyArticlesViewFailure(Failure.networkOffline()),
    );

    expect(find.textContaining('无法连接到网络'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('an empty taxonomy says so by name', (tester) async {
    await pumpBody(tester, state: _listing(articles: []));

    expect(find.text('「随笔」下还没有文章'), findsOneWidget);
    // An empty taxonomy is not a failure: there is nothing to retry.
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('the retry asks the browser to start again', (tester) async {
    await pumpBody(
      tester,
      state: TaxonomyArticlesViewFailure(Failure.networkOffline()),
    );

    await tester.tap(find.text('重试'));
    await tester.pump();

    expect(retries, 1);
  });

  testWidgets('a list shows the articles and asks for the next page', (
    tester,
  ) async {
    await pumpBody(
      tester,
      state: _listing(
        articles: [_blog('a', '随笔一则'), _blog('b', '第二篇')],
        hasMore: true,
      ),
    );
    await tester.pump();

    expect(find.text('随笔一则'), findsOneWidget);
    expect(find.text('第二篇'), findsOneWidget);
    // The footer asks for the page that may be there.
    expect(moreRequests, 1);
    expect(moreRetries, 0);
  });

  testWidgets('a complete list ends on the end mark and asks for nothing', (
    tester,
  ) async {
    await pumpBody(tester, state: _listing());
    await tester.pump();

    expect(find.byType(NoWaveEndMark), findsOneWidget);
    expect(moreRequests, 0);
  });

  testWidgets('a failed next page keeps the rows and waits for the reader', (
    tester,
  ) async {
    await pumpBody(
      tester,
      state: _listing(hasMore: true, loadMoreFailure: Failure.networkOffline()),
    );
    await tester.pump();

    // The rows that are already on screen stay on screen.
    expect(find.text('随笔一则'), findsOneWidget);
    // The list does not ask again by itself: a server that is already
    // unhappy is not asked twice.
    expect(moreRequests, 0);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('the reader asks for the failed page again', (tester) async {
    await pumpBody(
      tester,
      state: _listing(hasMore: true, loadMoreFailure: Failure.networkOffline()),
    );
    await tester.pump();

    await tester.tap(find.text('重试'));
    await tester.pump();

    // The reader's ask is its own: it is not the list asking by itself.
    expect(moreRetries, 1);
    expect(moreRequests, 0);
  });

  testWidgets('a page on its way is not asked for twice', (tester) async {
    await pumpBody(tester, state: _listing(hasMore: true, loadingMore: true));
    await tester.pump();

    expect(moreRequests, 0);
  });

  testWidgets('a pull asks the browser to read the first page again', (
    tester,
  ) async {
    await pumpBody(tester, state: _listing());

    // The pull gesture runs the callback the body hands it, so the body is
    // what decides whether a pull reaches the browser at all.
    final refresh = tester.widget<NoWaveRefresh>(find.byType(NoWaveRefresh));
    await refresh.onRefresh();

    expect(refreshes, 1);
  });

  testWidgets('the title waits for the taxonomy it names', (tester) async {
    await pumpTitle(tester, state: const TaxonomyArticlesViewLoading());

    expect(find.text('分类'), findsOneWidget);
  });

  testWidgets('the title shows the name once the taxonomy is known', (
    tester,
  ) async {
    await pumpTitle(tester, state: _listing());

    expect(find.text('随笔'), findsOneWidget);
    expect(find.text('分类'), findsNothing);
  });

  testWidgets('a title without a resolved name keeps the pending one', (
    tester,
  ) async {
    await pumpTitle(tester, state: _listing(), withResolved: false);

    expect(find.text('分类'), findsOneWidget);
    expect(find.text('随笔'), findsNothing);
  });
}
