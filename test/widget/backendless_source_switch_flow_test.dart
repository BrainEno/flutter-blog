import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/blog/presentation/source/feed_source_line.dart';
import 'package:belog/features/local_library/presentation/local_library_source_line.dart';
import 'package:belog/features/user/presentation/pages/notion_source_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/settle.dart';

final _en = lookupAppLocalizations(const Locale('en'));

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  tearDown(() => lastSourceSwitchOutcome.value = null);

  testWidgets(
    'backendless Notion FeedSourceSheet switches back to Local and opens Notion setup',
    (tester) async {
      final registry = ContentSourceRegistry.forLaunch(apiOrigin: null);
      final workspace = ContentSourceTarget.notion('ds-backendless');
      registry.addSource(notionContentSource(dataSourceId: 'ds-backendless'));
      registry.activate(workspace);

      final switchedTargets = <ContentSourceTarget>[];
      final switcher = SourceSwitchService(
        registry: registry,
        applyTarget: (target) async {
          switchedTargets.add(target);
          registry.activate(target);
        },
        persistTarget: (_) async {},
      );

      var managedNotion = false;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: FeedSourceLine(
                status: ContentSourceStatus.of(registry),
                registry: registry,
                switcher: switcher,
                onManageNotion: () => managedNotion = true,
              ),
            ),
          ),
          GoRoute(
            path: '/local',
            builder: (_, _) => const Scaffold(body: Text('local library')),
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
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('feed-source-line')));
      await settle(tester);

      expect(
        find.byKey(const ValueKey('feed-source-switch-local')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('feed-source-manage-notion')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('feed-source-manage-notion')));
      await settle(tester);
      expect(managedNotion, isTrue);

      await tester.tap(find.byKey(const ValueKey('feed-source-line')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('feed-source-switch-local')));
      await settle(tester);

      expect(switchedTargets, [ContentSourceTarget.local]);
      expect(registry.activeTarget, ContentSourceTarget.local);
    },
  );

  test(
    'localLibrarySourceLine names active Notion workspace in backendless mode',
    () {
      const status = ContentSourceStatus(
        activeSourceId: ContentSourceId.notion,
        activeNamespace: 'notion:ds-123',
      );

      final line = localLibrarySourceLine(_en, status);
      expect(line, _en.localLibrarySourceLineNotion('notion:ds-123'));
      expect(line, contains('notion:ds-123'));
    },
  );

  testWidgets(
    'NotionSourcePage auto-extracts canonical UUID when pasting a Notion URL',
    (tester) async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final storage = _MockSecureStorage();
      when(
        () => storage.read(key: any(named: 'key')),
      ).thenAnswer((_) async => null);
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => storage.delete(key: any(named: 'key')),
      ).thenAnswer((_) async {});

      final credentials = NotionCredentialStore(storage: storage);
      final settings = NotionSourceSettings(database);
      final registry = ContentSourceRegistry.forLaunch(apiOrigin: null);

      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NotionSourcePage(
            credentialStore: credentials,
            settings: settings,
            registry: registry,
          ),
        ),
      );
      await settle(tester);

      const pastedUrl =
          'https://www.notion.so/workspace/Blog-0123456789abcdef0123456789abcdef?v=ffffffffffffffffffffffffffffffff';
      const expectedUuid = '01234567-89ab-cdef-0123-456789abcdef';

      final field = find.byKey(const Key('notion-source-data-source'));
      await tester.enterText(field, pastedUrl);
      await settle(tester);

      final textField = tester.widget<TextField>(field);
      expect(textField.controller!.text, expectedUuid);
      expect(find.text(_en.notionSourceDataSourceExtracted), findsOneWidget);

      await tester.tap(find.byKey(const Key('notion-source-save-data-source')));
      await settle(tester);

      expect(await settings.readDataSourceId(), expectedUuid);
    },
  );
}
