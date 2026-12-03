import 'package:belog/boot/startup_failure_app.dart';
import 'package:belog/boot/startup_failure_cause.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpFailure(
  WidgetTester tester,
  String message, {
  // Required, like the widget's own field: the failure this screen keeps
  // having is answering several causes with one instruction, and a defaulted
  // test fixture would let that happen silently again.
  required StartupFailureCause cause,
  // 与控件字段同型：`StartupFailureApp.onRetry` 就是 `VoidCallback?`。写成
  // `Future<void> Function()` 会让 `() => taps++` 变成
  // `return_of_invalid_type_from_closure`（CI 的 analyze 红过一次）。
  VoidCallback? onRetry,
}) {
  return tester.pumpWidget(
    StartupFailureApp(message: message, cause: cause, onRetry: onRetry),
  );
}

const _busyMessage =
    'SqliteException(5): while executing, database is locked (code 5)';

const _configMessage =
    'Bad state: Invalid API_BASE_URL: "https://api.example.com?debug=1". '
    'Must be a valid HTTP(S) origin without a query or fragment.';

const _command = 'flutter run --debug --dart-define-from-file=env.json';

void main() {
  testWidgets('a malformed origin is named as such, not as a missing file', (
    tester,
  ) async {
    await pumpFailure(
      tester,
      _configMessage,
      cause: StartupFailureCause.configInvalid,
    );

    expect(find.text('API 地址不可用 · API origin unusable'), findsOneWidget);
    expect(find.textContaining('Invalid API_BASE_URL'), findsOneWidget);
    // The accepted shape is spelled out here instead of left to the exception,
    // because "must be a valid origin" is not something a reader can act on:
    // a path is allowed, a query is not.
    expect(
      find.textContaining('不能带查询参数或 #片段（带路径是可以的）'),
      findsOneWidget,
    );
    expect(
      find.textContaining('no query or fragment (a path is fine)'),
      findsOneWidget,
    );
    // A build-time define is only fixed by a rebuild, so the command that does
    // it belongs on the screen.
    expect(find.text(_command), findsOneWidget);
    expect(
      find.textContaining('env.example.json'),
      findsNothing,
      reason: 'the file is already there - the value is what is wrong, and '
          '"copy the template" is how this screen used to answer a malformed '
          'origin as if it were an absent one',
    );
    expect(
      find.text('无法启动 · Unable to start'),
      findsNothing,
      reason: 'the cause is known here, so the generic headline would be a '
          'worse answer than the one this screen can give',
    );
  });

  testWidgets('a busy store says wait, and never mentions the config', (
    tester,
  ) async {
    // 这条测试的由来：暂时占用曾经与配置错误共用同一句"你的配置坏了"，
    // 用户照着复制 env.example.json、重启 app，然后撞上同一个锁。
    await pumpFailure(
      tester,
      _busyMessage,
      cause: StartupFailureCause.storageBusy,
    );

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
    expect(
      find.text(_command),
      findsNothing,
      reason: '等待能解决的事，不该被写成要重新构建',
    );
    expect(find.text(_busyMessage), findsOneWidget);
  });

  testWidgets('an unknown cause borrows neither block', (tester) async {
    await pumpFailure(
      tester,
      'Exception: PathProvider: no external files dir',
      cause: StartupFailureCause.unknown,
    );

    expect(find.text('无法启动 · Unable to start'), findsOneWidget);
    expect(find.textContaining('启动停在配置之外的某一步'), findsOneWidget);
    expect(find.textContaining('env.example.json'), findsNothing);
    expect(
      find.text(_command),
      findsNothing,
      reason: '这一支连「重新构建」都不是答案，把命令印上去等于邀请用户去试死路',
    );
    expect(
      find.textContaining('env.json is not what needs changing'),
      findsOneWidget,
    );
  });

  testWidgets('the retry button appears only where retrying can help', (
    tester,
  ) async {
    var taps = 0;
    await pumpFailure(
      tester,
      _busyMessage,
      cause: StartupFailureCause.storageBusy,
      onRetry: () => taps++,
    );
    expect(find.text('重试 · Retry'), findsOneWidget);
    // 先滚到按钮再点：这块屏在 800x600 的测试画布上刚好可能把按钮挤出可视区，
    // 而被 `SingleChildScrollView` 裁掉的部分是点不到的。
    await tester.ensureVisible(find.text('重试 · Retry'));
    await tester.tap(find.text('重试 · Retry'));
    await tester.pump();
    expect(taps, 1, reason: '重试必须真的重跑一次启动，不是让用户杀进程');

    // 配置坏了按了也一样坏，未知那支也没被证明会自己好：两支都不给按钮。
    for (final cause in [
      StartupFailureCause.configInvalid,
      StartupFailureCause.unknown,
    ]) {
      await pumpFailure(tester, _configMessage, cause: cause);
      expect(
        find.text('重试 · Retry'),
        findsNothing,
        reason: '$cause does not clear by waiting',
      );
    }
  });

  testWidgets('each cause owns its headline and no other cause borrows it', (
    tester,
  ) async {
    // One assertion per headline: re-merging two branches fails here rather
    // than in someone's bug report.
    const titles = {
      StartupFailureCause.storageBusy: '存储暂时繁忙 · Storage is busy',
      StartupFailureCause.configInvalid: 'API 地址不可用 · API origin unusable',
      StartupFailureCause.unknown: '无法启动 · Unable to start',
    };
    expect(titles.values.toSet(), hasLength(titles.length));

    for (final entry in titles.entries) {
      await pumpFailure(tester, 'probe', cause: entry.key);
      expect(find.text(entry.value), findsOneWidget, reason: '${entry.key}');
      for (final other in titles.entries) {
        if (other.key == entry.key) continue;
        expect(
          find.text(other.value),
          findsNothing,
          reason: '${other.key} must not answer ${entry.key}',
        );
      }
    }
  });

  testWidgets('the screen is paper on ink, not a Material seed', (
    tester,
  ) async {
    await pumpFailure(
      tester,
      _configMessage,
      cause: StartupFailureCause.configInvalid,
    );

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

  testWidgets('the failure text and the fix command can both be copied', (
    tester,
  ) async {
    await pumpFailure(
      tester,
      _configMessage,
      cause: StartupFailureCause.configInvalid,
    );

    final selectable = tester.widgetList<SelectableText>(
      find.byType(SelectableText),
    );
    expect(
      selectable.map((widget) => widget.data),
      containsAll(<String>[_configMessage, _command]),
      reason: 'the user reads this on the device and types it on a keyboard, '
          'so both lines have to be liftable',
    );
  });
}
