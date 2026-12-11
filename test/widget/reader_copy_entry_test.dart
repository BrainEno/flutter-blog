import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/features/blog/presentation/viewer/reader_app_bar.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'no_wave_design_test.dart' show article, testApp;

/// The copy entry in the reader is the source's answer, not a check on which
/// source is showing (ADR 0003, ADR 0014).
///
/// A workspace writes nothing to this device, so "keep this page" has one
/// honest shape: a copy into the library, announced with the things that will
/// not come across. A source that already keeps its reader's text does not
/// offer a second home for it, and a launch with no copier registered says so
/// rather than showing a button that cannot finish.
void main() {
  setUp(() => GetIt.instance.reset());
  tearDown(() => GetIt.instance.reset());

  ContentSource workspace() => notionContentSource(dataSourceId: 'ds-1');

  /// The device library: the article is already here, so there is nothing to
  /// copy in. Its capabilities say no to the entry on purpose.
  ContentSource device() => const ContentSource(
    target: ContentSourceTarget.local,
    capabilities: ContentSourceCapabilities.none,
  );

  Future<void> pumpReader(
    WidgetTester tester, {
    required ContentSource source,
    LocalArticleCopier? copier,
  }) async {
    if (copier != null) {
      GetIt.instance.registerSingleton<LocalArticleCopier>(copier);
    }
    await tester.pumpWidget(
      ContentSourceScope(
        source: source,
        child: testApp(
          Scaffold(
            body: const SizedBox(height: 240),
            appBar: ReaderAppBar(
              blog: article(),
              onRequestLogin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a workspace offers the copy entry', (tester) async {
    await pumpReader(tester, source: workspace(), copier: _Copier());

    expect(find.byKey(const ValueKey('reader-copy-local')), findsOneWidget);
  });

  testWidgets('a source that keeps its own copies does not', (tester) async {
    await pumpReader(tester, source: device(), copier: _Copier());

    expect(find.byKey(const ValueKey('reader-copy-local')), findsNothing);
  });

  testWidgets('the sheet names what will not come across', (tester) async {
    await pumpReader(tester, source: workspace(), copier: _Copier());

    await tester.tap(find.byKey(const ValueKey('reader-copy-local')));
    await tester.pumpAndSettle();

    expect(find.text('Copy this article into your library?'), findsOneWidget);
    // The fixture article has an author, and a device row has no such field.
    expect(
      find.textContaining('The author is not copied'),
      findsOneWidget,
    );
    // No cover on the fixture: a fixed disclaimer would train the reader to
    // skim the block that needs reading.
    expect(find.textContaining('The cover image is not copied'), findsNothing);
  });

  testWidgets('confirming copies, and the reader is told the outcome', (
    tester,
  ) async {
    final copier = _Copier();
    await pumpReader(tester, source: workspace(), copier: copier);

    await tester.tap(find.byKey(const ValueKey('reader-copy-local')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-copy-confirm')));
    await tester.pumpAndSettle();

    expect(copier.applied, 1);
    expect(find.text('Copied into your library.'), findsOneWidget);
  });

  testWidgets('backing out writes nothing', (tester) async {
    final copier = _Copier();
    await pumpReader(tester, source: workspace(), copier: copier);

    await tester.tap(find.byKey(const ValueKey('reader-copy-local')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-copy-cancel')));
    await tester.pumpAndSettle();

    expect(copier.applied, 0);
    expect(find.text('Copied into your library.'), findsNothing);
  });

  testWidgets('an edited copy is refused rather than overwritten', (
    tester,
  ) async {
    final copier = _Copier(conflict: true);
    await pumpReader(tester, source: workspace(), copier: copier);

    await tester.tap(find.byKey(const ValueKey('reader-copy-local')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-copy-confirm')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('You edited your copy'),
      findsOneWidget,
      reason: '「复制失败」会把读者推向重试，而重试正是要阻止的动作',
    );
    expect(find.text('Copied into your library.'), findsNothing);
  });

  testWidgets('a launch with no copier says so instead of failing', (
    tester,
  ) async {
    await pumpReader(tester, source: workspace());

    await tester.tap(find.byKey(const ValueKey('reader-copy-local')));
    await tester.pumpAndSettle();

    expect(
      find.text('This source could not be read, so nothing was copied.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

/// A copier that answers from the plan the feature would build, with no
/// database and no library behind it.
class _Copier implements LocalArticleCopier {
  _Copier({this.conflict = false});

  final bool conflict;

  int applied = 0;
  ArticleCopyDraft? lastDraft;

  @override
  Future<LocalArticleCopyPlan> plan(
    ArticleCopyDraft draft, {
    String? folder,
  }) async {
    lastDraft = draft;
    if (conflict) {
      return LocalArticleCopyPlan(
        kind: LocalArticleCopyKind.conflict,
        losses: const [LocalArticleCopyLossCodes.author],
      );
    }
    return LocalArticleCopyPlan(
      kind: LocalArticleCopyKind.create,
      losses: const [LocalArticleCopyLossCodes.author],
    );
  }

  @override
  Future<LocalArticleCopyReport> apply({
    required ArticleCopyDraft draft,
    required LocalArticleCopyPlan plan,
    String? folder,
  }) async {
    applied++;
    return LocalArticleCopyReport(
      kind: plan.kind,
      articleId: 'local:aaaa',
      losses: plan.losses,
    );
  }
}
