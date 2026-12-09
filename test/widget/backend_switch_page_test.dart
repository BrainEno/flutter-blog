import 'dart:async';

import 'package:belog/core/content_source/api_origin_allowlist.dart';
import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/features/user/presentation/pages/backend_switch_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The backend switch screen (ADR 0012).
///
/// Four things are pinned here, and all four were open before:
///
/// * the list is the compiled-in allowlist - nothing is typed, so a released
///   build cannot be pointed at an address its publisher did not name;
/// * the origin the app is talking to is marked as the one in use;
/// * the switch asks first, because it signs the reader out of the origin
///   they are on;
/// * a second tap while a switch is running does not start a second switch.
///   The screen's own flag is the courtesy; the coordinator is the rule, and
///   the rule has to hold for a second screen as well.
final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  final primary = Uri.parse('https://api.example.com');
  final other = Uri.parse('https://api-staging.example.com');

  ApiOriginAllowlist allowlist() => ApiOriginAllowlist.parse(
    raw: 'https://api.example.com,https://api-staging.example.com',
    defaultOrigin: primary,
  );

  BackendSwitchService switcher({
    BackendSwitchCoordinator? coordinator,
    Future<void> Function(Uri origin)? apply,
  }) => BackendSwitchService(
    allowlist: allowlist(),
    flushPendingBuffers: () async => true,
    signOut: () async => true,
    applyOrigin: apply ?? (origin) async {},
    coordinator: coordinator ?? BackendSwitchCoordinator(),
  );

  tearDown(() => lastBackendSwitchOutcome.value = null);

  testWidgets('the list is the allowlist, and the origin in use is marked', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        allowlist: allowlist(),
        registry: ContentSourceRegistry.forLaunch(apiOrigin: primary),
        switcher: switcher(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(primary.toString()), findsOneWidget);
    expect(find.text(other.toString()), findsOneWidget);
    // Exactly one origin is marked: the one the app is talking to.
    expect(find.text(_en.backendSwitchCurrentBadge), findsOneWidget);
  });

  testWidgets('the origin in use is not a destination', (tester) async {
    await tester.pumpWidget(
      _app(
        allowlist: allowlist(),
        registry: ContentSourceRegistry.forLaunch(apiOrigin: primary),
        switcher: switcher(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(primary.toString()));
    await tester.pumpAndSettle();

    // No confirmation: there is nowhere to go.
    expect(find.text(_en.backendSwitchConfirmTitle), findsNothing);
  });

  testWidgets('the switch asks before it signs the reader out', (tester) async {
    await tester.pumpWidget(
      _app(
        allowlist: allowlist(),
        registry: ContentSourceRegistry.forLaunch(apiOrigin: primary),
        switcher: switcher(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(other.toString()));
    await tester.pumpAndSettle();

    expect(find.text(_en.backendSwitchConfirmTitle), findsOneWidget);
    // Nothing has happened yet: the switch is waiting for the answer.
    expect(lastBackendSwitchOutcome.value, isNull);
  });

  testWidgets('a confirmed switch runs and says what it did', (tester) async {
    await tester.pumpWidget(
      _app(
        allowlist: allowlist(),
        registry: ContentSourceRegistry.forLaunch(apiOrigin: primary),
        switcher: switcher(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(other.toString()));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_en.backendSwitchConfirmAction));
    await tester.pumpAndSettle();

    expect(lastBackendSwitchOutcome.value, BackendSwitchOutcome.switched);
  });

  testWidgets('a cancelled switch changes nothing', (tester) async {
    await tester.pumpWidget(
      _app(
        allowlist: allowlist(),
        registry: ContentSourceRegistry.forLaunch(apiOrigin: primary),
        switcher: switcher(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(other.toString()));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_en.actionCancel));
    await tester.pumpAndSettle();

    expect(lastBackendSwitchOutcome.value, isNull);
  });

  testWidgets('a second tap while the switch runs starts no second switch', (
    tester,
  ) async {
    // The apply step waits: that is the window in which a second tap could
    // ask for a second switch.
    final gate = Completer<void>();
    final applied = <Uri>[];
    final coordinator = BackendSwitchCoordinator();
    final service = switcher(
      coordinator: coordinator,
      apply: (origin) async {
        applied.add(origin);
        await gate.future;
      },
    );

    await tester.pumpWidget(
      _app(
        allowlist: allowlist(),
        registry: ContentSourceRegistry.forLaunch(apiOrigin: primary),
        switcher: service,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(other.toString()));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_en.backendSwitchConfirmAction));
    await tester.pump();

    // The switch is running: the origin has been applied, and the tree is
    // still waiting for it.
    expect(applied, [other]);

    // A second tap, and a second request from somewhere else: neither may
    // start a second switch.
    await tester.tap(find.text(other.toString()));
    await tester.pump();
    final refused = await tester.runAsync(() => service.switchTo(other));
    expect(refused, BackendSwitchOutcome.switchInProgress);

    // The refusal left a record of its own: the reader who says "the app
    // ignored my tap" gets an answer.
    final record = coordinator.lastRecord!;
    expect(record.result, BackendSwitchOutcome.switchInProgress);
    expect(record.failureStage, BackendSwitchStage.refused);

    gate.complete();
    await tester.pumpAndSettle();

    expect(applied, [other], reason: 'the origin is applied once');
    expect(lastBackendSwitchOutcome.value, BackendSwitchOutcome.switched);
  });
}

/// The switch screen as the app shows it: English, the app's own delegates.
Widget _app({
  required ApiOriginAllowlist allowlist,
  required ContentSourceRegistry registry,
  required BackendSwitchService switcher,
}) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: BackendSwitchPage(
    allowlist: allowlist,
    registry: registry,
    switcher: switcher,
  ),
);
