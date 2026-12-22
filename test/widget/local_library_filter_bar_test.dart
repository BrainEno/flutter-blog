import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_library_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

import '../support/recording_local_exporter.dart';
import '../support/recording_local_importer.dart';
import '../support/settle.dart';

final _en = lookupAppLocalizations(const Locale('en'));

class _FixtureLibrary implements LocalArticleRepository {
  _FixtureLibrary(this._articles);

  final List<LocalArticle> _articles;

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) async {
    final q = query?.trim().toLowerCase();
    return right(
      _articles.where((a) {
        if (folder != null && a.folder?.trim() != folder) return false;
        if (q != null && q.isNotEmpty) {
          return a.title.toLowerCase().contains(q) ||
              a.body.toLowerCase().contains(q);
        }
        return true;
      }).toList(),
    );
  }

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) async => right(null);

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async =>
      right(article);

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async => right(article);

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async =>
      right(null);

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) async =>
      right(null);

  @override
  Future<Either<Failure, void>> delete(String id) async => right(null);
}

void main() {
  final articles = [
    LocalArticle(
      id: 'local:1',
      title: 'Zebra Essay',
      body: 'Long essay on music',
      folder: 'essays',
      createdAt: DateTime.utc(2026, 2, 1),
      updatedAt: DateTime.utc(2026, 6, 10),
    ),
    LocalArticle(
      id: 'local:2',
      title: 'Alpha Field Note',
      body: 'Quick note from travel',
      folder: 'notes',
      createdAt: DateTime.utc(2026, 5, 1),
      updatedAt: DateTime.utc(2026, 5, 15),
    ),
  ];

  Future<void> pumpLibrary(
    WidgetTester tester, {
    VoidCallback? onOpenNotionSource,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LocalLibraryPage(
          repository: _FixtureLibrary(articles),
          exporter: RecordingLocalArticleExporter(),
          importer: RecordingLocalArticleImporter(cancelled: true),
          markdownImporter: RecordingLocalMarkdownImporter(cancelled: true),
          onOpenNotionSource: onOpenNotionSource,
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('folder chips filter articles and show count summary', (
    tester,
  ) async {
    await pumpLibrary(tester);

    expect(find.byKey(const ValueKey('local-folder-chip-all')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('local-folder-chip-essays')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('local-folder-chip-notes')),
      findsOneWidget,
    );
    expect(find.text(_en.localLibraryCountSummary(2)), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('local-folder-chip-essays')));
    await settle(tester);

    expect(find.text('Zebra Essay'), findsOneWidget);
    expect(find.text('Alpha Field Note'), findsNothing);
    expect(find.text(_en.localLibraryCountSummary(1)), findsOneWidget);
  });

  testWidgets('sort menu reorders visible articles by title', (tester) async {
    await pumpLibrary(tester);

    // Default updatedDesc puts Zebra Essay above Alpha Field Note.
    final zebraBefore = tester.getTopLeft(find.text('Zebra Essay')).dy;
    final alphaBefore = tester.getTopLeft(find.text('Alpha Field Note')).dy;
    expect(zebraBefore, lessThan(alphaBefore));

    await tester.tap(find.byKey(const ValueKey('local-library-sort-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('local-library-sort-titleAsc')));
    await settle(tester);

    final zebraAfter = tester.getTopLeft(find.text('Zebra Essay')).dy;
    final alphaAfter = tester.getTopLeft(find.text('Alpha Field Note')).dy;
    expect(alphaAfter, lessThan(zebraAfter));
  });

  testWidgets('search clear and reset filters restore all articles', (
    tester,
  ) async {
    await pumpLibrary(tester);

    await tester.enterText(find.byType(TextField), 'no-such-article');
    await settle(tester);

    expect(find.text(_en.localLibraryFilteredEmpty), findsOneWidget);
    expect(
      find.byKey(const ValueKey('local-library-search-clear')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('local-library-reset-filters')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('local-library-reset-filters')));
    await settle(tester);

    expect(find.text('Zebra Essay'), findsOneWidget);
    expect(find.text('Alpha Field Note'), findsOneWidget);
  });

  testWidgets('tapping the interactive source line triggers Notion setup', (
    tester,
  ) async {
    var opened = false;
    await pumpLibrary(tester, onOpenNotionSource: () => opened = true);

    await tester.tap(find.byKey(const ValueKey('local-source-line-action')));
    await settle(tester);

    expect(opened, isTrue);
  });
}
