import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/features/blog/presentation/widgets/comments_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'router_test.dart' show Harness, sampleUser;

/// The routes a source cannot serve answer with an explanation.
///
/// ADR 0003 asks the app to say what a source cannot do rather than to offer
/// an entry point that fails. A route is the same promise as a button, so a
/// path the current source cannot serve is registered anyway - as a page that
/// says so. The alternative, not registering the path at all, turns a link
/// from another source into a "page not found" that blames the *link* for
/// being wrong, which it is not.
///
/// The registry is what decides: the router is built against the source that
/// is active when it is built, and a source switch replaces the container,
/// so the routes are rebuilt for the source that is now active.
void main() {
  setUp(() => GetIt.instance.reset());

  /// A launch that reads a Notion workspace: pages to read, and none of the
  /// backend's account, directory or publishing features.
  ContentSourceRegistry notionLaunch() {
    final workspace = notionContentSource(dataSourceId: 'ds-1');
    return ContentSourceRegistry(
      sources: [workspace],
      activeTarget: ContentSourceTarget.notion('ds-1'),
    );
  }

  testWidgets('a path the source cannot serve says what is missing', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    GetIt.instance.registerSingleton<ContentSourceRegistry>(notionLaunch());
    harness.buildRouter(initialLocation: '/author/author-1');
    await harness.pump(tester, locale: const Locale('en'));

    // Not a 404, and not the author page: the sentence names what the
    // reader asked for and says the source does not have it.
    expect(find.text('Not available'), findsOneWidget);
    expect(
      find.text('Author pages — not available in this source.'),
      findsOneWidget,
    );
    expect(find.text('深链作者'), findsNothing);
  });

  testWidgets('the same path works for a source that can serve it', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    // No registry at all: the container has not decided anything, so it must
    // not lose its pages.
    harness.buildRouter(initialLocation: '/author/author-1');
    await harness.pump(tester, locale: const Locale('en'));
    // The page loads its profile, so the name arrives a frame later.
    await tester.pumpAndSettle();

    expect(find.text('Not available'), findsNothing);
    expect(find.text('深链作者'), findsOneWidget);
  });

  testWidgets('a source without an inbox says so about the inbox', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    // The profile is behind the sign-in guard, so the reader is signed in;
    // what is being tested is the inbox the source does not have.
    harness.appUserCubit.updateUser(sampleUser());
    GetIt.instance.registerSingleton<ContentSourceRegistry>(notionLaunch());
    harness.buildRouter(initialLocation: '/profile/notifications');
    await harness.pump(tester, locale: const Locale('en'));

    expect(find.text('Not available'), findsOneWidget);
    expect(
      find.text('Notifications — not available in this source.'),
      findsOneWidget,
    );
  });

  testWidgets('a source without publishing says so about the editor', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    harness.appUserCubit.updateUser(sampleUser());
    GetIt.instance.registerSingleton<ContentSourceRegistry>(notionLaunch());
    harness.buildRouter(initialLocation: '/editor');
    await harness.pump(tester, locale: const Locale('en'));

    expect(
      find.text('Writing and publishing — not available in this source.'),
      findsOneWidget,
    );
  });

  testWidgets('a source that keeps no articles kept says so about the list', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    // The saved list is behind the sign-in guard, so the reader is signed in;
    // what is being tested is the list a workspace does not keep.
    harness.appUserCubit.updateUser(sampleUser());
    GetIt.instance.registerSingleton<ContentSourceRegistry>(notionLaunch());
    harness.buildRouter(initialLocation: '/saved');
    await harness.pump(tester, locale: const Locale('en'));

    // Not the backend's list: the registrations a workspace scope does not
    // shadow are still reachable through it, so the saved path would have
    // shown another server's rows.
    expect(find.text('Not available'), findsOneWidget);
    expect(
      find.text('The saved list — not available in this source.'),
      findsOneWidget,
    );
  });

  testWidgets('a source that cannot search says so about the search', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    // The device library: there is no server to search.
    GetIt.instance.registerSingleton<ContentSourceRegistry>(
      ContentSourceRegistry(sources: [ContentSourceRegistry.localSource]),
    );
    harness.buildRouter(initialLocation: '/search');
    await harness.pump(tester, locale: const Locale('en'));

    expect(find.text('Not available'), findsOneWidget);
    expect(find.text('Search — not available in this source.'), findsOneWidget);
  });

  testWidgets('the reader itself is always there', (tester) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    GetIt.instance.registerSingleton<ContentSourceRegistry>(notionLaunch());
    harness.buildRouter(initialLocation: '/view/abc');
    await harness.pump(tester, locale: const Locale('en'));
    // The reader loads the article, so its title arrives a frame later.
    await tester.pumpAndSettle();

    // Every source has articles to read; the reader is not gated.
    expect(find.text('Not available'), findsNothing);
    expect(find.text('深链文章'), findsOneWidget);
  });

  testWidgets('the reader of a workspace asks the backend for nothing', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    GetIt.instance.registerSingleton<ContentSourceRegistry>(notionLaunch());
    harness.buildRouter(initialLocation: '/view/abc');
    await harness.pump(tester, locale: const Locale('en'));

    // A workspace has no thread and no likes. The reader shows neither -
    // and, more to the point, it does not *ask* for either: the
    // registrations a workspace scope does not shadow are still reachable
    // through it, so a reader of a workspace would have been shown the
    // backend's comments if the route had built the thread's providers
    // anyway.
    expect(find.byType(CommentsSection), findsNothing);
    verifyNever(() => harness.commentRemote.getComments(any()));
    verifyNever(() => harness.remote.isBlogLikedByUser(any(), any()));
  });

  testWidgets('the router that comes back serves the new source', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    final origin = Uri.parse('https://api.example.com');
    final registry = ContentSourceRegistry(
      sources: [
        nowaveContentSource(apiOrigin: origin),
        notionContentSource(dataSourceId: 'ds-1'),
      ],
      activeTarget: ContentSourceTarget.nowave(origin),
    );
    GetIt.instance.registerSingleton<ContentSourceRegistry>(registry);

    // The backend is the source, and the author page is one of its own.
    harness.buildRouter(initialLocation: '/author/author-1');
    await harness.pump(tester, locale: const Locale('en'));
    // The page loads its profile, so the name arrives a frame later.
    await tester.pumpAndSettle();
    expect(find.text('深链作者'), findsOneWidget);

    // The workspace becomes the source, and the tree comes back with a
    // router built around it - the way the app rebuilds the whole tree
    // after a switch.
    registry.activate(ContentSourceTarget.notion('ds-1'));
    // The rebuild really takes the tree away for a frame (ADR 0012), which is
    // what frees the shell's navigator keys for the router that follows.
    // Pumping the new router straight over the old one would leave both trees
    // claiming them, and that collision is the test's, not the app's.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    harness.router!.dispose();
    harness.buildRouter(initialLocation: '/author/author-1');
    await harness.pump(tester, locale: const Locale('en'));
    await tester.pumpAndSettle();

    expect(find.text('深链作者'), findsNothing);
    expect(find.text('Not available'), findsOneWidget);
  });
}
