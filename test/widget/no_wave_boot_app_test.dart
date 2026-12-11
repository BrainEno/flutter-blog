import 'dart:async';

import 'package:belog/boot/no_wave_boot_app.dart';
import 'package:belog/boot/no_wave_splash_screen.dart';
import 'package:belog/boot/startup_failure_app.dart';
import 'package:belog/boot/startup_failure_cause.dart';
import 'package:belog/di/api_base_url_setting.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app stand-in: the real one reads `serviceLocator`, which a unit test
/// must not build, and none of these assertions are about the router. It is a
/// full `MaterialApp` because that is what the real root is - the curtain and
/// the app each own their localizations, and neither inherits the other's.
Widget _stubApp() => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: const Scaffold(body: Text('app')),
);

void main() {
  setUp(() {
    NoWaveSplashScreen.resetForTest();
    containerStatus.value = const ContainerStatus(
      generation: 0,
      rebuilding: false,
    );
  });

  tearDown(() {
    containerStatus.value = const ContainerStatus(
      generation: 0,
      rebuilding: false,
    );
  });

  testWidgets('the curtain is up before boot reports, and the app is not', (
    tester,
  ) async {
    final boot = Completer<void>();
    await tester.pumpWidget(
      NoWaveBootApp(boot: () => boot.future, appBuilder: _stubApp),
    );
    await tester.pump();

    expect(find.byType(NoWaveSplashScreen), findsOneWidget);
    expect(
      find.text('app'),
      findsNothing,
      reason: 'the app is only built once the injector is ready',
    );

    boot.complete();
    await tester.pump();
    await tester.pump();

    expect(
      find.text('app'),
      findsOneWidget,
      reason: 'it is built behind the curtain, so lifting it reveals content',
    );
    // The route has an IgnorePointer of its own, so the assertion looks for
    // the guard that actually ignores instead of for the first ancestor.
    final guard = find.ancestor(
      of: find.text('app'),
      matching: find.byWidgetPredicate(
        (widget) => widget is IgnorePointer && widget.ignoring,
      ),
    );
    expect(
      guard,
      findsOneWidget,
      reason: 'a tap during the curtain must not reach the app',
    );

    await tester.pumpAndSettle();

    expect(find.byType(NoWaveSplashScreen), findsNothing);
    expect(find.text('app'), findsOneWidget);
    expect(
      guard,
      findsNothing,
      reason: 'once the curtain is gone the app takes its own taps',
    );
  });

  testWidgets('a boot failure replaces the curtain at once', (tester) async {
    await tester.pumpWidget(
      NoWaveBootApp(
        boot: () async => throw StateError('API_BASE_URL is missing'),
        appBuilder: _stubApp,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(StartupFailureApp), findsOneWidget);
    expect(find.byType(NoWaveSplashScreen), findsNothing);
    expect(
      find.textContaining('API_BASE_URL is missing'),
      findsOneWidget,
      reason: 'the reason is the whole point of this screen',
    );
  });

  testWidgets('a bad origin gets the rebuild advice and no retry button', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      NoWaveBootApp(
        boot: () async {
          attempts++;
          throw ApiBaseUrlConfigError('Invalid API_BASE_URL: "ftp://x".');
        },
        appBuilder: _stubApp,
      ),
    );
    await tester.pump();
    await tester.pump();

    final screen = tester.widget<StartupFailureApp>(
      find.byType(StartupFailureApp),
    );
    expect(screen.cause, StartupFailureCause.configInvalid);
    expect(screen.onRetry, isNull, reason: 'a rebuild cannot be waited out');
    expect(find.text('API 地址不可用 · API origin unusable'), findsOneWidget);
    expect(find.text('重试 · Retry'), findsNothing);
    expect(find.textContaining('only a rebuild picks it up'), findsOneWidget);
    expect(attempts, 1, reason: '报错页不该顺手再跑一次 boot');
  });

  testWidgets('an unclassified failure does not blame env.json', (
    tester,
  ) async {
    // The reversal of a test this file used to carry, which asserted the
    // opposite ("分类只在报错像存储占用时才改文案；其余一切照原样") and keyed on this
    // exact message. Classification is by type now, so a throw that merely
    // *mentions* API_BASE_URL is "something else" - which is also what ADR 0004
    // implies for the app: `API_BASE_URL` absent is never an exception at all,
    // it is a local-only launch, so this text is a shape no launch produces.
    await tester.pumpWidget(
      NoWaveBootApp(
        boot: () async => throw StateError('API_BASE_URL is missing'),
        appBuilder: _stubApp,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      tester.widget<StartupFailureApp>(find.byType(StartupFailureApp)).cause,
      StartupFailureCause.unknown,
    );
    expect(find.textContaining('env.example.json'), findsNothing);
    expect(find.textContaining('flutter run --debug'), findsNothing);
  });

  testWidgets('the failure screen is paper on ink, never a Material seed', (
    tester,
  ) async {
    await tester.pumpWidget(
      NoWaveBootApp(
        boot: () async => throw StateError('unreadable storage'),
        appBuilder: _stubApp,
      ),
    );
    await tester.pump();
    await tester.pump();

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, AppPalette.ink);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final scheme = app.theme!.colorScheme;
    expect(scheme.surface, AppPalette.ink);
    expect(scheme.onSurface, AppPalette.paper);
    expect(
      scheme.primary,
      AppPalette.orange,
      reason: 'the old purple seed is what this screen is being rescued from',
    );
  });

  testWidgets('the tree is taken away while the container is rebuilt', (
    tester,
  ) async {
    await tester.pumpWidget(
      NoWaveBootApp(boot: () async {}, appBuilder: _stubApp),
    );
    await tester.pumpAndSettle();
    expect(find.text('app'), findsOneWidget);

    // A runtime switch replaces every registration the widgets below hold,
    // so the tree goes away before the container changes and comes back
    // after it.
    containerStatus.value = const ContainerStatus(
      generation: 1,
      rebuilding: true,
    );
    await tester.pump();

    expect(
      find.text('app'),
      findsNothing,
      reason: 'a widget must never hold a registration that is about to go',
    );

    containerStatus.value = const ContainerStatus(
      generation: 2,
      rebuilding: false,
    );
    await tester.pump();

    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('a container that could not be put back shows the failure', (
    tester,
  ) async {
    await tester.pumpWidget(
      NoWaveBootApp(boot: () async {}, appBuilder: _stubApp),
    );
    await tester.pumpAndSettle();
    expect(find.text('app'), findsOneWidget);

    // The rebuild failed and the previous container could not be restored,
    // so there is nothing to render: the app says so instead of building a
    // tree out of registrations that are not there.
    containerStatus.value = const ContainerStatus(
      generation: 1,
      rebuilding: false,
      failure: 'the container could not be restored',
    );
    await tester.pump();

    expect(find.byType(StartupFailureApp), findsOneWidget);
    expect(find.text('app'), findsNothing);
    expect(
      find.textContaining('the container could not be restored'),
      findsOneWidget,
    );
  });

  testWidgets('a busy store is retried, and the retry does reach boot again', (
    tester,
  ) async {
    // 分类发生在启动层，重试也从这里发起：视图不认识 SQLite，只负责把
    // "可以再试一次"这句话变成一个按钮。
    var attempts = 0;
    await tester.pumpWidget(
      NoWaveBootApp(
        boot: () async {
          attempts++;
          if (attempts == 1) {
            throw StateError(
              'SqliteException(5): while executing, database is locked (code 5)',
            );
          }
        },
        appBuilder: _stubApp,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(StartupFailureApp), findsOneWidget);
    expect(find.text('存储暂时繁忙 · Storage is busy'), findsOneWidget);
    expect(
      find.textContaining('env.example.json'),
      findsNothing,
      reason: '这一次坏的不是配置',
    );

    // 只在报错屏还挂着的时候滚动：那一支没有幕布的周期 ticker，
    // `ensureVisible` 内部的 settle 才敢用（重试之后就不敢了）。
    await tester.ensureVisible(find.text('重试 · Retry'));
    await tester.tap(find.text('重试 · Retry'));
    await tester.pump();
    await tester.pump();

    expect(attempts, 2, reason: '按钮按下必须重跑 boot，而不是只把幕布掀开');
    expect(
      find.byType(StartupFailureApp),
      findsNothing,
      reason: '重跑期间报错页必须跟着下去',
    );
    // 这里不断言幕布：第二次 boot 已经成功，`_ready` 一旦为真，app 就先进树、
    // 幕布只是还没抬完（CI 第一轮红的就是我去猜幕布状态）。断言只挑这条接线保证
    // 得了的两件事：boot 又跑了一次，失败页让位给了 app。
    expect(
      find.text('app'),
      findsOneWidget,
      reason: '这一次不是只把幕布掀开：boot 成功之后 app 已经插在占位层上',
    );
  });
}
