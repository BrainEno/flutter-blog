import 'dart:io' show FileSystemException;

import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/features/user/presentation/pages/about_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Deterministic package info so the version row and the diagnostics
/// header are assertable in tests.
Future<PackageInfo> _fakePackageInfo() async => PackageInfo(
  appName: 'belog',
  packageName: 'com.nodeman24.nowave',
  version: '9.9',
  buildNumber: '42',
);

/// An error whose text carries data that must never reach the dialog.
class _BoobyTrappedError implements Exception {
  @override
  String toString() => 'token=secret-token user=user@example.invalid';
}

void main() {
  setUp(AppLogger.clearDiagnostics);

  /// A surface tall enough for the whole page.
  ///
  /// The page is one scrolling column, and the version row and the
  /// diagnostics entry sit below the fold of the default 800x600 surface:
  /// they are built, but they are outside the root's bounds, so a tap on
  /// them lands on nothing - which is what a reader on a short screen would
  /// get if the entry were not reachable by scrolling. The test asks for a
  /// taller surface instead of scrolling, because what it is about is the
  /// diagnostics and not where on the page the entry sits.
  ///
  /// The width is the default one, so the layout - and every position in
  /// it - is the layout the reader sees.
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpAbout(WidgetTester tester) async {
    useTallSurface(tester);
    // The header reports the device's preferred locale (the app has no
    // localization delegates yet, so Localizations would misreport it).
    tester.platformDispatcher.localeTestValue = const Locale('zh');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AboutPage(packageInfoLoader: _fakePackageInfo),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('about page follows the selected theme and no-wave brand', (
    tester,
  ) async {
    useTallSurface(tester);
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.lightThemeMode,
          darkTheme: AppTheme.darkThemeMode,
          themeMode: mode,
          home: AboutPage(packageInfoLoader: _fakePackageInfo),
        ),
      );
      await tester.pumpAndSettle();
      final scaffold = tester.element(
        find.descendant(
          of: find.byType(AboutPage),
          matching: find.byType(Scaffold),
        ),
      );
      expect(
        Theme.of(scaffold).brightness,
        mode == ThemeMode.light ? Brightness.light : Brightness.dark,
      );
      expect(find.text('About No Wave'), findsOneWidget);
    }
  });

  testWidgets('long-pressing the version shows the sanitized diagnostics', (
    tester,
  ) async {
    await pumpAbout(tester);
    AppLogger.error(
      'refreshing the session failed',
      error: _BoobyTrappedError(),
    );
    AppLogger.request('GET', '/api/v1/articles', 503, 1203);

    await tester.longPress(find.text('应用版本：9.9+42'));
    await tester.pumpAndSettle();

    expect(find.text('诊断信息'), findsOneWidget);
    final reportText = tester.widget<SelectableText>(
      find.byType(SelectableText).first,
    );
    final report = reportText.data ?? '';
    // The sanitized context header leads the report (issue #49 follow-up).
    expect(report, contains('app belog 9.9+42'));
    expect(report, contains('build debug'));
    expect(report, contains('platform android'));
    expect(report, contains('locale zh'));
    // No API origin is compiled into the test binary, so the header must not
    // invent an empty one.
    expect(report.contains('api origin'), isFalse);
    expect(report, contains('refreshing the session failed'));
    expect(report, contains('GET /api/v1/articles -> 503'));
    // No credentials or personal data in what would be copied.
    expect(report.contains('secret-token'), isFalse);
    expect(report.contains('user@example.invalid'), isFalse);
  });

  testWidgets('the diagnostics entry is visible, not only a long-press', (
    tester,
  ) async {
    await pumpAbout(tester);
    AppLogger.request('GET', '/api/v1/articles', 503, 1203);

    final entry = find.text('查看诊断信息');
    expect(entry, findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();

    // Same dialog as the long-press shortcut, with the record in it.
    expect(find.text('诊断信息'), findsOneWidget);
    final reportText = tester.widget<SelectableText>(
      find.byType(SelectableText).first,
    );
    expect(reportText.data, contains('GET /api/v1/articles -> 503'));
  });

  testWidgets('the diagnostics entry is reachable by scrolling', (
    tester,
  ) async {
    // The default surface, where the About page is longer than the screen:
    // the entry is below the fold, and a reader who scrolls finds it. The
    // support feature is a labelled row, not a gesture nobody knows about
    // (issue #49) - and the page it lives on is a scrolling page, so
    // scrolling is how the page is read.
    tester.platformDispatcher.localeTestValue = const Locale('zh');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AboutPage(packageInfoLoader: _fakePackageInfo),
      ),
    );
    await tester.pumpAndSettle();
    AppLogger.request('GET', '/api/v1/articles', 503, 1203);

    final entry = find.text('查看诊断信息');
    expect(entry, findsOneWidget);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();

    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('诊断信息'), findsOneWidget);
    final reportText = tester.widget<SelectableText>(
      find.byType(SelectableText).first,
    );
    expect(reportText.data, contains('GET /api/v1/articles -> 503'));
  });

  testWidgets('openDiagnostics lands on the report directly', (tester) async {
    useTallSurface(tester);
    tester.platformDispatcher.localeTestValue = const Locale('zh');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    AppLogger.request('GET', '/api/v1/articles', 503, 1203);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AboutPage(
          packageInfoLoader: _fakePackageInfo,
          openDiagnostics: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('诊断信息'), findsOneWidget);
    expect(find.textContaining('GET /api/v1/articles -> 503'), findsOneWidget);
  });

  testWidgets('the version row shows the real manifest version', (
    tester,
  ) async {
    await pumpAbout(tester);

    expect(find.text('应用版本：9.9+42'), findsOneWidget);
    expect(find.textContaining('Version 1.9'), findsNothing);
  });

  testWidgets('an empty buffer explains itself instead of showing noise', (
    tester,
  ) async {
    await pumpAbout(tester);

    await tester.longPress(find.text('应用版本：9.9+42'));
    await tester.pumpAndSettle();

    expect(find.textContaining('诊断缓冲为空'), findsOneWidget);
  });

  testWidgets('clearing the buffer empties the dialog on the spot', (
    tester,
  ) async {
    await pumpAbout(tester);
    AppLogger.request('GET', '/api/v1/articles', 500, 42);

    await tester.longPress(find.text('应用版本：9.9+42'));
    await tester.pumpAndSettle();
    expect(find.textContaining('GET /api/v1/articles'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();

    expect(find.textContaining('诊断缓冲为空'), findsOneWidget);
    // The header survives the clear; only the records are gone.
    expect(find.textContaining('app belog 9.9+42'), findsOneWidget);
    expect(AppLogger.diagnosticsReport(), isEmpty);
  });

  testWidgets('sharing hands the reviewed text to the share sheet', (
    tester,
  ) async {
    await pumpAbout(tester);
    AppLogger.request('GET', '/api/v1/articles', 500, 42);

    await tester.longPress(find.text('应用版本：9.9+42'));
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsOneWidget);

    // Tapping closes the dialog and must not crash on surfaces without a
    // share target - copying stays available as the fallback.
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('诊断信息'), findsNothing);
    expect(AppLogger.diagnosticsReport(), isNotEmpty);
  });

  testWidgets('exporting hands a sanitized log file to the share sheet', (
    tester,
  ) async {
    final exported = <String>[];
    final titles = <String>[];
    useTallSurface(tester);
    tester.platformDispatcher.localeTestValue = const Locale('zh');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AboutPage(
          packageInfoLoader: _fakePackageInfo,
          exportDiagnostics: ({required report, required shareTitle}) async {
            exported.add(report);
            titles.add(shareTitle);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    AppLogger.error(
      'refreshing the session failed',
      error: _BoobyTrappedError(),
    );
    // A misbehaving caller: the static message itself embeds an address.
    AppLogger.error('sign-in for user@example.invalid failed');
    AppLogger.probeInconclusive('/api/v1/health', 3001, 3000);
    AppLogger.request('GET', '/api/v1/articles?token=secret-token', 503, 1203);

    await tester.tap(find.text('查看诊断信息'));
    await tester.pumpAndSettle();
    // The reviewed text on screen is already redacted.
    final shown =
        tester.widget<SelectableText>(find.byType(SelectableText).first).data ??
        '';
    expect(shown.contains('user@example.invalid'), isFalse);

    await tester.tap(find.text('导出日志文件'));
    await tester.pumpAndSettle();

    expect(find.text('诊断信息'), findsNothing);
    expect(titles, ['无浪潮诊断信息']);
    final report = exported.single;
    expect(report, contains('format belog-diagnostics/1'));
    expect(report, contains('app belog 9.9+42'));
    expect(report, contains('build debug'));
    expect(report, contains('probe GET /api/v1/health inconclusive'));
    expect(report, contains('request GET /api/v1/articles -> 503'));
    expect(report, contains('refreshing the session failed'));
    expect(report.contains('secret-token'), isFalse);
    expect(report.contains('user@example.invalid'), isFalse);
    expect(report.contains('password'), isFalse);
    // Exporting is read-only: the buffer is still there for a second try.
    expect(AppLogger.diagnosticsReport(), isNotEmpty);
  });

  testWidgets('a failed export tells the user and suggests copying', (
    tester,
  ) async {
    useTallSurface(tester);
    tester.platformDispatcher.localeTestValue = const Locale('zh');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AboutPage(
          packageInfoLoader: _fakePackageInfo,
          exportDiagnostics: ({required report, required shareTitle}) async =>
              throw const FileSystemException('disk full'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    AppLogger.request('GET', '/api/v1/articles', 500, 42);

    await tester.tap(find.text('查看诊断信息'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出日志文件'));
    await tester.pumpAndSettle();

    expect(find.text('导出日志文件失败，请尝试复制'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(
      AppLogger.diagnosticsReport(),
      contains('exporting the diagnostics failed'),
    );
  });

  testWidgets('closing the dialog keeps the buffer intact', (tester) async {
    await pumpAbout(tester);
    AppLogger.request('GET', '/api/v1/articles', 500, 42);

    await tester.longPress(find.text('应用版本：9.9+42'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    expect(find.text('诊断信息'), findsNothing);
    expect(AppLogger.diagnosticsReport(), isNotEmpty);
  });
}
