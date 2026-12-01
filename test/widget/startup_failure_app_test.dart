import 'package:belog/boot/startup_failure_app.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpFailure(
  WidgetTester tester,
  String message, {
  bool storageBusy = false,
  // 与控件字段同型：`StartupFailureApp.onRetry` 就是 `VoidCallback?`。写成
  // `Future<void> Function()` 会让 `() => taps++` 变成
  // `return_of_invalid_type_from_closure`（CI 的 analyze 红过一次）。
  VoidCallback? onRetry,
}) {
  return tester.pumpWidget(
    StartupFailureApp(
      message: message,
      storageBusy: storageBusy,
      onRetry: onRetry,
    ),
  );
}

const _busyMessage =
    'SqliteException(5): while executing, database is locked (code 5)';

void main() {
  testWidgets('a startup failure is shown instead of a blank window', (
    tester,
  ) async {
    await pumpFailure(
      tester,
      'API base URL not configured. Set API_BASE_URL via '
      '--dart-define-from-file=env.json',
    );

    expect(find.text('无法启动 · Unable to start'), findsOneWidget);
    expect(find.textContaining('API base URL not configured'), findsOneWidget);
    expect(find.textContaining('env.example.json'), findsOneWidget);
    expect(find.textContaining('scripts/run_android.cmd'), findsOneWidget);
  });

  testWidgets('a busy store says wait, and never mentions the config', (
    tester,
  ) async {
    // 这条测试的由来：暂时占用曾经与配置错误共用同一句"你的配置坏了"，
    // 用户照着复制 env.example.json、重启 app，然后撞上同一个锁。
    await pumpFailure(tester, _busyMessage, storageBusy: true);

    expect(find.text('存储暂时繁忙 · Storage is busy'), findsOneWidget);
    expect(find.textContaining('本机的数据文件正被另一个窗口占用'), findsOneWidget);
    expect(
      find.textContaining('env.example.json'),
      findsNothing,
      reason: '叫一个只是被占用的存储去重装，是最坏的一种建议',
    );
    expect(
      find.textContaining('你的配置坏了'),
      findsNothing,
      reason: '原因不同的失败不能共用一句结论',
    );
    expect(find.text(_busyMessage), findsOneWidget);
  });

  testWidgets('the retry button appears only where retrying can help', (
    tester,
  ) async {
    var taps = 0;
    await pumpFailure(
      tester,
      _busyMessage,
      storageBusy: true,
      onRetry: () => taps++,
    );
    expect(find.text('重试 · Retry'), findsOneWidget);
    // 先滚到按钮再点：这块屏在 800x600 的测试画布上刚好可能把按钮挤出可视区，
    // 而被 `SingleChildScrollView` 裁掉的部分是点不到的。
    await tester.ensureVisible(find.text('重试 · Retry'));
    await tester.tap(find.text('重试 · Retry'));
    await tester.pump();
    expect(taps, 1, reason: '重试必须真的重跑一次启动，不是让用户杀进程');

    // 配置坏了按了也一样坏，所以那一侧连按钮都不给。
    await pumpFailure(tester, 'API_BASE_URL is missing');
    expect(find.text('重试 · Retry'), findsNothing);
    expect(find.textContaining('env.example.json'), findsOneWidget);
  });

  testWidgets('the screen is paper on ink, not a Material seed', (
    tester,
  ) async {
    await pumpFailure(tester, 'API base URL not configured');

    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      AppPalette.ink,
    );
    final scheme = tester
        .widget<MaterialApp>(find.byType(MaterialApp))
        .theme!
        .colorScheme;
    expect(scheme.surface, AppPalette.ink);
    expect(scheme.onSurface, AppPalette.paper);
    expect(
      scheme.primary,
      AppPalette.orange,
      reason: 'the purple colorSchemeSeed that shipped before this screen',
    );
  });

  testWidgets('the failure text can be selected and copied', (tester) async {
    await pumpFailure(tester, 'Invalid API_BASE_URL: ""');

    final selectable = tester.widgetList<SelectableText>(
      find.byType(SelectableText),
    );
    expect(
      selectable.map((widget) => widget.data),
      contains('Invalid API_BASE_URL: ""'),
    );
  });
}
