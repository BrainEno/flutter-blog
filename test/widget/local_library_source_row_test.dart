import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_editor_page.dart';
import 'package:belog/features/local_library/presentation/local_library_source_line.dart';
import 'package:belog/init_dependencies.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/app_router.dart';
import 'package:belog/router/local_library_routes.dart';
import 'package:belog/router/local_only_router.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';

import '../support/recording_local_importer.dart';
import '../support/recording_local_exporter.dart';
import '../support/settle.dart';

/// The source row is rendered, not just available.
///
/// `local_library_source_line_test.dart` pins what the sentence says. This file
/// pins the other half: that the two Local screens actually show it, on all
/// three routes and with the
/// status of *the build*, on the route the author is standing on. That split is
/// the whole risk of the feature - the copy was never going to be wrong by
/// itself, but a route that forgets to pass the thunk down shows a confident
/// "this build has no remote backend" in a build that has one, and no test of
/// the copy alone can see that happen.
final _en = lookupAppLocalizations(const Locale('en'));

const _backend = 'https://blog.example.invalid/base';

const _withBackend = ContentSourceStatus(remoteNamespace: _backend);

void main() {
  testWidgets('the list screen shows the row for this build', (tester) async {
    await _pump(tester, status: () => _withBackend);

    final row = tester.widget<Text>(
      find.byKey(const ValueKey('local-source-line')),
    );
    expect(row.data, localLibrarySourceLine(_en, _withBackend));
    // Named by namespace, so a screenshot says which backend the rows are
    // scoped to without repeating a display name that could drift from it.
    expect(row.data, contains(_backend));
    expect(row.data, contains('not uploaded'));
  });

  testWidgets('the new-article editor shows the same row', (tester) async {
    // The guard the wiring test needs first: the two copy branches really do
    // differ, or `expect(row.data, …withBackend)` below would pass on a screen
    // that renders nothing but the default. `deviceOnly` is a true sentence in
    // a build with no backend and a false one in a build with a backend, which
    // is why a defaulted parameter is not a safe way to route this value.
    expect(
      localLibrarySourceLine(_en, ContentSourceStatus.deviceOnly),
      isNot(localLibrarySourceLine(_en, _withBackend)),
    );

    await _pump(
      tester,
      status: () => _withBackend,
      location: RoutePaths.localNew,
    );

    final row = tester.widget<Text>(
      find.byKey(const ValueKey('local-source-line')),
    );
    expect(row.data, localLibrarySourceLine(_en, _withBackend));
    // It is the *editable* branch that carries the row: a loading or
    // missing-article editor has nothing to say about where a save would go.
    expect(find.byType(TextField), findsNWidgets(2));
  });

  testWidgets('an editor with nothing to save shows no row', (tester) async {
    await _pump(
      tester,
      status: () => _withBackend,
      location: RoutePaths.localArticle('local:0123456789abcdef'),
    );

    // `get` answers `null` here, so this is the deleted-elsewhere editor, and
    // the row deliberately does not appear: there is no save left to describe,
    // and a source line over "this article is gone" would read as a promise
    // that writing again has somewhere to go.
    expect(find.text(_en.localEditorErrorNotFound), findsOneWidget);
    expect(find.byKey(const ValueKey('local-source-line')), findsNothing);
  });

  testWidgets('a container without the source module still renders', (
    tester,
  ) async {
    // The real app router, in the state a boot in progress - or a test that
    // registers only the repository - is actually in: no registry yet. Looking
    // the service up unguarded used to fail here, and the failure
    // was not a message about a missing service, it was the editor not existing
    // at all. `deviceOnly` is what a container with no remote source can vouch
    // for, so that is what the row says while the container fills in.
    final appUser = AppUserCubit();
    addTearDown(appUser.close);
    serviceLocator.registerSingleton<LocalArticleRepository>(_EmptyLibrary());
    addTearDown(() => serviceLocator.unregister<LocalArticleRepository>());
    final handle = createAppRouter(
      appUserCubit: appUser,
      initialLocation: RoutePaths.localNew,
    );
    addTearDown(handle.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: handle.router,
      ),
    );
    await settle(tester);

    expect(find.byType(LocalEditorPage), findsOneWidget);
    final row = tester.widget<Text>(
      find.byKey(const ValueKey('local-source-line')),
    );
    expect(
      row.data,
      localLibrarySourceLine(_en, ContentSourceStatus.deviceOnly),
    );
  });

  testWidgets('a Local-only launch never hints at a backend', (tester) async {
    // The real Local-only router, not a hand-built one: for that router
    // `deviceOnly` is the whole truth, and this is the case where a fallback
    // default would look like a passing test.
    final router = createLocalOnlyRouter(
      repository: () => _EmptyLibrary(),
      exporter: () => RecordingLocalArticleExporter(),
      importer: () => RecordingLocalArticleImporter(cancelled: true),
      markdownImporter: () => RecordingLocalMarkdownImporter(cancelled: true),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await settle(tester);

    final row = tester.widget<Text>(
      find.byKey(const ValueKey('local-source-line')),
    );
    expect(
      row.data,
      localLibrarySourceLine(_en, ContentSourceStatus.deviceOnly),
    );
    expect(row.data, isNot(contains('://')));
    expect(row.data!.toLowerCase(), isNot(contains('http')));
    expect(
      find.byKey(const ValueKey('local-library-notion-source')),
      findsOneWidget,
    );
  });
}

/// One Local route, pumped as the whole app, with the status the host build
/// would report. [location] picks which screen the author is on.
Future<void> _pump(
  WidgetTester tester, {
  required ContentSourceStatus Function() status,
  String? location,
}) async {
  final router = GoRouter(
    initialLocation: location ?? RoutePaths.localLibrary,
    routes: localLibraryRoutes(
      repository: () => _EmptyLibrary(),
      exporter: () => RecordingLocalArticleExporter(),
      importer: () => RecordingLocalArticleImporter(cancelled: true),
      markdownImporter: () => RecordingLocalMarkdownImporter(cancelled: true),
      sourceStatus: status,
    ),
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    ),
  );
  await settle(tester);
}

/// An empty device library. Every screen under test renders from this alone -
/// no SQLite, so a missing row is a missing row and not a slow isolate.
class _EmptyLibrary implements LocalArticleRepository {
  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) async {
    return right(const <LocalArticle>[]);
  }

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) async {
    return right(null);
  }

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async {
    return right(article);
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    return right(article);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async {
    return right(null);
  }

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) async {
    return right(null);
  }

  @override
  Future<Either<Failure, void>> delete(String id) async {
    return right(null);
  }
}
