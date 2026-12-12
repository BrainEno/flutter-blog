import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/notion/notion_api_error.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/user/presentation/pages/notion_source_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

/// The Notion source's settings screen.
///
/// Four things are pinned here, and all four are the ones a credential
/// screen usually gets wrong:
///
/// * the token is **checked** against Notion before it is filed, and the
///   answer is said in the app's words rather than in Notion's;
/// * the saved token is **never shown** - the field is for typing a new one,
///   because a field that opens with the credential in it is a field that
///   ends up in a screenshot;
/// * the token goes to the platform's secure storage and the data source id
///   to the app's own metadata, and neither of them goes to the other;
/// * switching sources is offered here, and it does not sign the reader out
///   of the backend.
final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  late AppDatabase database;
  late _MockSecureStorage storage;
  late NotionCredentialStore credentials;
  late NotionSourceSettings settings;
  late ContentSourceRegistry registry;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    storage = _MockSecureStorage();
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((_) async => null);
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async {});
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((_) async {});
    credentials = NotionCredentialStore(storage: storage);
    settings = NotionSourceSettings(database);
    registry = ContentSourceRegistry.forLaunch(
      apiOrigin: Uri.parse('https://api.example.com'),
    );
  });

  tearDown(() => database.close());

  /// A surface tall enough for the whole page.
  ///
  /// The screen is a `ListView`, and a list builds its children lazily: a
  /// control that was never built cannot be found, let alone tapped. The
  /// page is longer than a phone, so the test asks for a taller one rather
  /// than scrolling to each control in turn.
  void useTallSurface(WidgetTester tester, {double height = 2400}) {
    tester.view.physicalSize = Size(1000, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// The screen, with the wiring handed in so the test does not need a
  /// container.
  Widget app({
    required SourceSwitchService switcher,
    NotionTokenCheck? check,
    NotionSchemaCheck? checkColumns,
  }) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: NotionSourcePage(
      credentialStore: credentials,
      settings: settings,
      registry: registry,
      switcher: switcher,
      checkToken: check,
      checkColumns: checkColumns,
    ),
  );

  /// A switcher that records what it was asked for, and does what the
  /// wiring does: names the source in the registry and activates the target
  /// before the tree comes back.
  SourceSwitchService switcher({
    List<ContentSourceTarget>? applied,
    Future<void> Function(ContentSourceTarget target)? onApply,
  }) => SourceSwitchService(
    registry: registry,
    applyTarget: (target) async {
      applied?.add(target);
      if (onApply != null) await onApply(target);
      if (target.sourceId == ContentSourceId.notion) {
        registry.addSource(notionContentSource(dataSourceId: target.identity));
      }
      registry.activate(target);
    },
    persistTarget: (target) async {},
  );

  testWidgets('the screen asks for a token and a data source', (tester) async {
    useTallSurface(tester);
    await tester.pumpWidget(app(switcher: switcher()));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('notion-source-token')), findsOneWidget);
    expect(find.byKey(const Key('notion-source-data-source')), findsOneWidget);
    // Nothing is saved yet, and the screen says so.
    expect(find.text(_en.notionSourceTokenMissing), findsOneWidget);
  });

  testWidgets('a token that works is checked and named', (tester) async {
    useTallSurface(tester);
    await tester.pumpWidget(
      app(switcher: switcher(), check: (token) async => {'name': 'Brain Eno'}),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-token')),
      'secret_abc',
    );
    await tester.tap(find.byKey(const Key('notion-source-validate')));
    await tester.pumpAndSettle();

    expect(
      find.text(_en.notionSourceTokenValidNamed('Brain Eno')),
      findsOneWidget,
    );
  });

  testWidgets('a token Notion refuses says why', (tester) async {
    useTallSurface(tester);
    await tester.pumpWidget(
      app(
        switcher: switcher(),
        check: (token) async => throw const NotionApiException(
          code: NotionApiException.codeUnauthorized,
          message: 'the token was not accepted',
          kind: FailureKind.auth,
          statusCode: 401,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-token')),
      'secret_abc',
    );
    await tester.tap(find.byKey(const Key('notion-source-validate')));
    await tester.pumpAndSettle();

    expect(find.text(_en.notionSourceTokenInvalid), findsOneWidget);
  });

  testWidgets('the saved token is never shown and the field is emptied', (
    tester,
  ) async {
    useTallSurface(tester);
    String? written;
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async {});

    await tester.pumpWidget(app(switcher: switcher()));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-token')),
      'secret_abc',
    );
    await tester.tap(find.byKey(const Key('notion-source-save-token')));
    await tester.pumpAndSettle();

    // The token went to the secure storage, under its own key.
    final captured = verify(
      () => storage.write(
        key: 'notion_token_v1',
        value: captureAny(named: 'value'),
      ),
    ).captured;
    written = captured.single as String;
    expect(written, 'secret_abc');
    // And the field is empty again: a credential that stays on the screen
    // after it has been filed is a credential that can end up in a
    // screenshot.
    final field = tester.widget<TextField>(
      find.byKey(const Key('notion-source-token')),
    );
    expect(field.controller?.text, isEmpty);
    expect(find.text(_en.notionSourceTokenConfigured), findsOneWidget);
  });

  testWidgets('the data source is filed in the metadata, not the vault', (
    tester,
  ) async {
    useTallSurface(tester);
    await tester.pumpWidget(app(switcher: switcher()));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-data-source')),
      'ds-1',
    );
    await tester.tap(find.byKey(const Key('notion-source-save-data-source')));
    await tester.pumpAndSettle();

    expect(await settings.readDataSourceId(), 'ds-1');
    // The vault was not touched: a table id is not a credential.
    verifyNever(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    );
  });

  testWidgets('the workspace can be chosen as the source', (tester) async {
    useTallSurface(tester);
    final applied = <ContentSourceTarget>[];
    final service = switcher(
      applied: applied,
      onApply: (target) async => registry.addSource(
        notionContentSource(dataSourceId: target.identity),
      ),
    );

    await tester.pumpWidget(app(switcher: service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-data-source')),
      'ds-1',
    );
    await tester.tap(find.byKey(const Key('notion-source-use-workspace')));
    await tester.pumpAndSettle();

    expect(applied.single, ContentSourceTarget.notion('ds-1'));
    expect(registry.activeSource.id, ContentSourceId.notion);
    expect(find.text(_en.notionSourceWorkspaceInUse), findsOneWidget);
  });

  testWidgets('the app can go back to the backend', (tester) async {
    useTallSurface(tester);
    final applied = <ContentSourceTarget>[];
    final service = switcher(
      applied: applied,
      onApply: (target) async {
        if (target.sourceId == ContentSourceId.notion) {
          registry.addSource(
            notionContentSource(dataSourceId: target.identity),
          );
        }
      },
    );

    await tester.pumpWidget(app(switcher: service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-data-source')),
      'ds-1',
    );
    await tester.tap(find.byKey(const Key('notion-source-use-workspace')));
    await tester.pumpAndSettle();
    expect(find.text(_en.notionSourceWorkspaceInUse), findsOneWidget);

    await tester.tap(find.byKey(const Key('notion-source-use-backend')));
    await tester.pumpAndSettle();

    expect(registry.activeSource.id, ContentSourceId.nowave);
    // The screen says the backend is in use: the workspace button is offered
    // again, and the backend button is not.
    expect(find.text(_en.notionSourceUseHint), findsOneWidget);
    final workspace = tester.widget<NoWaveButton>(
      find.byKey(const Key('notion-source-use-workspace')),
    );
    final backend = tester.widget<NoWaveButton>(
      find.byKey(const Key('notion-source-use-backend')),
    );
    expect(workspace.onPressed, isNotNull);
    expect(backend.onPressed, isNull);
  });

  testWidgets('a switch that did not happen leaves the workspace in use', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = switcher(
      onApply: (target) async {
        if (target.sourceId == ContentSourceId.notion) {
          registry.addSource(
            notionContentSource(dataSourceId: target.identity),
          );
          return;
        }
        throw StateError('the backend could not be reached');
      },
    );

    await tester.pumpWidget(app(switcher: service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-data-source')),
      'ds-1',
    );
    await tester.tap(find.byKey(const Key('notion-source-use-workspace')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('notion-source-use-backend')));
    await tester.pumpAndSettle();

    // The switch failed, so the app is still reading the workspace - and the
    // screen says so instead of offering the wrong button.
    expect(find.text(_en.notionSourceSwitchFailed), findsOneWidget);
    expect(find.text(_en.notionSourceWorkspaceInUse), findsOneWidget);
    final backend = tester.widget<NoWaveButton>(
      find.byKey(const Key('notion-source-use-backend')),
    );
    expect(backend.onPressed, isNotNull, reason: 'the reader can try again');
  });

  testWidgets('the token can be forgotten on this device', (tester) async {
    useTallSurface(tester);
    await tester.pumpWidget(app(switcher: switcher()));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('notion-source-token')),
      'secret_abc',
    );
    await tester.tap(find.byKey(const Key('notion-source-save-token')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('notion-source-revoke')));
    await tester.pumpAndSettle();

    verify(() => storage.delete(key: 'notion_token_v1')).called(1);
    expect(find.text(_en.notionSourceTokenRevoked), findsOneWidget);
  });
  group('the column names a workspace uses', () {
    // The screen cannot know what somebody else's table looks like, and a wrong
    // guess used to be invisible: the article simply had no date. These pin the
    // two things that make it fixable - the names are editable, and the table
    // is asked what it has.
    const realTableTypes = <String, String>{
      'Page': 'title',
      'Date': 'date',
      'Published': 'checkbox',
      'Tags': 'multi_select',
      'Excerpt': 'rich_text',
      'Slug': 'rich_text',
      'Rank': 'number',
    };

    testWidgets('the five fields the app reads by name are offered', (
      tester,
    ) async {
      useTallSurface(tester, height: 3600);
      await tester.pumpWidget(app(switcher: switcher()));
      await tester.pumpAndSettle();

      for (final key in const [
        'notion-source-column-date',
        'notion-source-column-tags',
        'notion-source-column-status',
        'notion-source-column-summary',
        'notion-source-column-slug',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
      // The title is not asked for, and the screen says why: Notion marks one
      // column per table as the title, and a real workspace whose title column
      // is called something else proved the mark is enough.
      expect(find.text(_en.notionSourceMappingHint), findsOneWidget);
    });

    testWidgets('what this device saved is what the fields open with', (
      tester,
    ) async {
      useTallSurface(tester, height: 3600);
      await settings.writePropertyMap({'date': 'Date', 'summary': 'Excerpt'});

      await tester.pumpWidget(app(switcher: switcher()));
      await tester.pumpAndSettle();

      final date = tester.widget<TextField>(
        find.byKey(const Key('notion-source-column-date')),
      );
      final summary = tester.widget<TextField>(
        find.byKey(const Key('notion-source-column-summary')),
      );
      expect(date.controller?.text, 'Date');
      expect(summary.controller?.text, 'Excerpt');
      // A field the device never configured opens empty rather than showing a
      // default nobody chose: a prefilled box reads as a decision.
      final tags = tester.widget<TextField>(
        find.byKey(const Key('notion-source-column-tags')),
      );
      expect(tags.controller?.text, isEmpty);
    });

    testWidgets('saving the names writes metadata and never the vault', (
      tester,
    ) async {
      useTallSurface(tester, height: 3600);
      await tester.pumpWidget(app(switcher: switcher()));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('notion-source-column-date')),
        'Date',
      );
      await tester.tap(find.byKey(const Key('notion-source-save-mapping')));
      await tester.pumpAndSettle();

      expect(await settings.readPropertyMap(), {'date': 'Date'});
      // Column names are not a credential, and the vault is not a place to put
      // things that will be read on every launch.
      verifyNever(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      );
      expect(find.text(_en.notionSourceMappingSaved), findsOneWidget);
    });

    testWidgets('the check names the column that is the wrong kind', (
      tester,
    ) async {
      useTallSurface(tester, height: 3600);
      // This is a real workspace's real table, read as it is: its publish flag
      // is a checkbox called `Published`, which is the name the default map
      // reads the article's date from. Before the mapping was visible, an
      // article from this table showed a modification time where its
      // publication date belonged, and the app never said a word.
      await settings.writeDataSourceId('ds-1');
      var asked = '';

      await tester.pumpWidget(
        app(
          switcher: switcher(),
          checkColumns: (dataSourceId) async {
            asked = dataSourceId;
            return realTableTypes;
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('notion-source-check-mapping')));
      await tester.pumpAndSettle();

      expect(asked, 'ds-1');
      expect(
        find.text(
          _en.notionSourceIssueType(
            _en.notionSourceFieldDate,
            'Published',
            'checkbox',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          _en.notionSourceIssueAbsent(_en.notionSourceFieldStatus, 'Status'),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          _en.notionSourceIssueAbsent(_en.notionSourceFieldSummary, 'Summary'),
        ),
        findsOneWidget,
      );
      // Nothing claimed the table was fine.
      expect(
        find.text(_en.notionSourceMappingOk(realTableTypes.length)),
        findsNothing,
      );
    });

    testWidgets('a table that matches every name is said to match', (
      tester,
    ) async {
      useTallSurface(tester, height: 3600);
      await settings.writeDataSourceId('ds-1');
      await settings.writePropertyMap({
        'date': 'Date',
        'tags': 'Tags',
        'status': '',
        'summary': 'Excerpt',
      });

      await tester.pumpWidget(
        app(switcher: switcher(), checkColumns: (_) async => realTableTypes),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('notion-source-check-mapping')));
      await tester.pumpAndSettle();

      expect(
        find.text(_en.notionSourceMappingOk(realTableTypes.length)),
        findsOneWidget,
      );
    });

    testWidgets('the check reads the names as typed, before they are saved', (
      tester,
    ) async {
      useTallSurface(tester, height: 3600);
      await settings.writeDataSourceId('ds-1');

      await tester.pumpWidget(
        app(
          switcher: switcher(),
          checkColumns: (_) async {
            return realTableTypes;
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('notion-source-column-date')),
        'Published',
      );
      await tester.tap(find.byKey(const Key('notion-source-check-mapping')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          _en.notionSourceIssueType(
            _en.notionSourceFieldDate,
            'Published',
            'checkbox',
          ),
        ),
        findsOneWidget,
      );
      // And nothing was written: asking whether a configuration is right must
      // not be the thing that makes it live.
      expect(await settings.readPropertyMap(), isEmpty);
    });

    testWidgets(
      'with no data source there is nothing to check, and it says so',
      (tester) async {
        useTallSurface(tester, height: 3600);
        await tester.pumpWidget(
          app(
            switcher: switcher(),
            checkColumns: (_) async => fail('no request should be made'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('notion-source-check-mapping')));
        await tester.pumpAndSettle();

        expect(find.text(_en.notionSourceMappingNoDataSource), findsOneWidget);
      },
    );

    testWidgets(
      'a schema Notion will not answer is not reported as a clean table',
      (tester) async {
        useTallSurface(tester, height: 3600);
        await settings.writeDataSourceId('ds-1');

        await tester.pumpWidget(
          app(
            switcher: switcher(),
            checkColumns: (_) async => throw const NotionApiException(
              code: NotionApiException.codeUnauthorized,
              message: 'the token was not accepted',
              kind: FailureKind.auth,
              statusCode: 401,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('notion-source-check-mapping')));
        await tester.pumpAndSettle();

        expect(find.text(_en.notionSourceMappingOk(0)), findsNothing);
        expect(find.text(_en.notionSourceTokenInvalid), findsOneWidget);
      },
    );
  });
}
