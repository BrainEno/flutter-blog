import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/features/blog/presentation/source/feed_source_line.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// The line above the feed that says where these articles come from, and the
/// sheet it opens (P5, first slice).
///
/// What is pinned, and why each one is the point rather than a detail:
///
/// * the line names the source the launch is reading, and prints the namespace
///   the rows are filed under - the two must come from the same registry, or the
///   line is decoration;
/// * a launch with no remote source says "this device" rather than naming a
///   backend it does not have;
/// * **nothing on the line claims the source can be reached** - that is
///   [ContentSourceStatus]'s own rule (ADR 0007), and a screen is exactly where
///   it gets re-added by accident;
/// * the sheet lists the sources the registry holds, marks the one in use as not
///   a destination, and sends the device library to its own page instead of
///   pretending it is a switch;
/// * a switch that was refused changes nothing and files its answer for the tree
///   that replaces this one.
final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  final origin = Uri.parse('https://api.example.com');
  final workspace = ContentSourceTarget.notion('ds-1');

  late ContentSourceRegistry registry;
  late List<ContentSourceTarget> requested;

  setUp(() {
    requested = [];
    registry = ContentSourceRegistry.forLaunch(apiOrigin: origin);
  });

  tearDown(() => lastSourceSwitchOutcome.value = null);

  /// A switcher that does the wiring's job - open the workspace, then name it -
  /// so the registry answers afterwards the way the app's does.
  ///
  /// [refuse] stands for a workspace this device cannot read: the wiring throws
  /// a refusal before it activates anything, which is what "nothing changed"
  /// means here.
  SourceSwitchService switcher({bool refuse = false}) => SourceSwitchService(
    registry: registry,
    applyTarget: (target) async {
      requested.add(target);
      if (refuse) {
        throw const SourceSwitchRefusal(SourceSwitchRefusal.codeTokenMissing);
      }
      if (target.sourceId == ContentSourceId.notion) {
        registry.addSource(notionContentSource(dataSourceId: target.identity));
      }
      registry.activate(target);
    },
    persistTarget: (target) async {},
  );

  Future<void> pump(WidgetTester tester, Widget line) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: line),
        ),
        GoRoute(
          path: '/local',
          builder: (_, _) => const Scaffold(body: Text('the device library')),
        ),
      ],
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
    await tester.pumpAndSettle();
  }

  /// Every word currently drawn, so a reachability claim cannot hide in one of
  /// the sentences the line composes.
  List<String> words(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data ?? '')
      .where((value) => value.isNotEmpty)
      .toList();

  Widget line({ContentSourceStatus? status, SourceSwitchService? service}) =>
      FeedSourceLine(
        status: status ?? ContentSourceStatus.of(registry),
        registry: registry,
        switcher: service ?? switcher(),
      );

  /// Opens the sheet. A row lives **in** the sheet, so any test that acts on one
  /// has to go through the line first - the first draft of the three tests
  /// below tapped a row that was never on screen, and CI said so.
  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('feed-source-line')));
    await tester.pumpAndSettle();
  }

  testWidgets('the line names the backend it is reading', (tester) async {
    await pump(tester, line());

    expect(
      find.text(_en.feedSourceLineReading(_en.feedSourceNameNowave)),
      findsOneWidget,
    );
    // The namespace, not a display name somebody chose: it is the value the
    // cached rows are keyed by, so the line and the storage cannot disagree.
    expect(find.textContaining('api.example.com'), findsOneWidget);
  });

  testWidgets('a workspace launch says so, and names the workspace', (
    tester,
  ) async {
    registry.addSource(notionContentSource(dataSourceId: workspace.identity));
    registry.activate(workspace);

    await pump(tester, line());

    expect(
      find.text(_en.feedSourceLineReading(_en.feedSourceNameNotion)),
      findsOneWidget,
    );
    expect(find.textContaining('ds-1'), findsOneWidget);
    // The backend is still wired - the reader was not signed out to get here -
    // and the line says what is being *read*, which is the question asked.
    expect(find.text(_en.feedSourceNameNowave), findsNothing);
  });

  testWidgets('a launch with no remote source says the device, not a backend', (
    tester,
  ) async {
    await pump(tester, line(status: ContentSourceStatus.deviceOnly));

    expect(find.text(_en.feedSourceLineDeviceOnly), findsOneWidget);
    expect(find.text(_en.feedSourceNameNowave), findsNothing);
  });

  testWidgets('nothing on the line claims the source can be reached', (
    tester,
  ) async {
    await pump(tester, line());

    for (final word in words(tester)) {
      final lower = word.toLowerCase();
      expect(lower, isNot(contains('connected')), reason: word);
      expect(lower, isNot(contains('offline')), reason: word);
      expect(lower, isNot(contains('reachable')), reason: word);
      expect(lower, isNot(contains('connection')), reason: word);
    }
  });

  testWidgets('the sheet lists every remote source and marks the one in use', (
    tester,
  ) async {
    registry.addSource(notionContentSource(dataSourceId: workspace.identity));
    await pump(tester, line());

    await openSheet(tester);

    expect(find.text(_en.feedSourceSheetTitle), findsOneWidget);
    expect(find.text(_en.feedSourceNameNowave), findsOneWidget);
    expect(
      find.byKey(const ValueKey('feed-source-target-notion')),
      findsOneWidget,
    );
    // Exactly one row is marked: the one the app is reading. And it is the
    // backend's, because that is the active target this registry was built with.
    expect(find.text(_en.feedSourceSheetCurrent), findsOneWidget);
    expect(
      find.text(_en.feedSourceSheetSwitchTo(_en.feedSourceNameNotion)),
      findsOneWidget,
    );
  });

  testWidgets('choosing the workspace switches to it and files the answer', (
    tester,
  ) async {
    registry.addSource(notionContentSource(dataSourceId: workspace.identity));
    await pump(tester, line());
    await openSheet(tester);

    await tester.tap(find.byKey(const ValueKey('feed-source-target-notion')));
    await tester.pumpAndSettle();

    expect(requested, [workspace]);
    expect(registry.activeTarget, workspace);
    // The sheet cannot report the result itself: a switch drops the scope it
    // was opened from, so the answer waits for the tree that comes after.
    expect(lastSourceSwitchOutcome.value, SourceSwitchOutcome.switched);
    expect(find.text(_en.feedSourceSheetTitle), findsNothing);
  });

  testWidgets('a refused switch changes nothing and says which it was', (
    tester,
  ) async {
    registry.addSource(notionContentSource(dataSourceId: workspace.identity));
    final before = registry.activeTarget;

    await pump(tester, line(service: switcher(refuse: true)));
    await openSheet(tester);
    await tester.tap(find.byKey(const ValueKey('feed-source-target-notion')));
    await tester.pumpAndSettle();

    expect(requested, [workspace]);
    expect(registry.activeTarget, before);
    expect(lastSourceSwitchOutcome.value, SourceSwitchOutcome.notConfigured);
    // The line is the same line it was: a screen that flipped its own label
    // after a switch that did not happen would be the app inventing a change.
    expect(
      find.text(_en.feedSourceLineReading(_en.feedSourceNameNowave)),
      findsOneWidget,
    );
  });

  testWidgets('the device library row navigates instead of switching', (
    tester,
  ) async {
    registry.addSource(notionContentSource(dataSourceId: workspace.identity));
    await pump(tester, line());
    await openSheet(tester);

    await tester.tap(find.byKey(const ValueKey('feed-source-local-library')));
    await tester.pumpAndSettle();

    // The device library is not an activatable reading source - its
    // capabilities are `none` - so a row for it must never reach the service.
    expect(requested, isEmpty);
    expect(find.text('the device library'), findsOneWidget);
    expect(lastSourceSwitchOutcome.value, isNull);
  });
}
