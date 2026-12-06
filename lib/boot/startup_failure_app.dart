import 'package:belog/boot/startup_failure_cause.dart';
import 'package:belog/core/common/widgets/no_wave_wordmark.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// The app's first frame when startup cannot reach a usable app.
///
/// `runBootSequence` throws for what can actually end a launch before a frame:
/// a compiled-in `API_BASE_URL` that is not a usable origin, and local storage
/// that will not open. An *absent* origin is not one of them - ADR 0004 made
/// that a local-only launch, so this screen never sees "no config" and must not
/// talk about it. An exception used to end `main` with nothing on screen: a
/// blank window and one console line, which reads as "the app is broken" rather
/// than naming the cause.
///
/// [cause] decides the advice, and it is required rather than defaulted: the
/// bug this file keeps having is one screen answering several different
/// failures with the same instruction.
///
/// It deliberately depends on nothing from the injector: the injector is what
/// failed. It is also the one screen that prints both languages at once, since
/// the locale preference and the ARB delegates may not have run either - see
/// the allowlist note in `test/unit/core/ui_copy_literals_test.dart`.
///
/// The palette is the brand's, not Material's: ink paper and orange, square
/// corners. A purple Material default here would read as a different app at the
/// exact moment the user is already worried.
class StartupFailureApp extends StatelessWidget {
  const StartupFailureApp({
    super.key,
    required this.message,
    required this.cause,
    this.onRetry,
  });

  /// Why startup stopped. Text from our own validation or a storage error;
  /// client configuration carries no secrets by contract.
  final String message;

  /// Which advice this failure has earned. Classified by
  /// [classifyStartupFailure] in the launcher, not here: this widget must not
  /// learn SQLite's or `Uri`'s error text, and matching on strings is how a
  /// message reworded for clarity silently changes what users are told to do.
  final StartupFailureCause cause;

  /// Offered only for the failure that can clear by itself. A malformed config
  /// does not: a retry button there is an invitation to press the same dead end
  /// again.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = _theme;
    final busy = cause == StartupFailureCause.storageBusy;
    final config = cause == StartupFailureCause.configInvalid;
    return MaterialApp(
      title: 'No Wave',
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Scaffold(
        backgroundColor: AppPalette.ink,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(NoWaveSpacing.large),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: NoWaveSizes.failureColumn,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const NoWaveWordmark(
                      size: NoWaveSizes.splashWordmark,
                      color: AppPalette.paper,
                    ),
                    const SizedBox(height: NoWaveSpacing.section),
                    Text(
                      // 标题跟着原因换：一次几百毫秒就能过去的等待被写成
                      // "无法启动"，用户读到的仍然是"这台机器上的 app 坏了"。
                      _title(cause),
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: NoWaveSpacing.small),
                    SelectableText(message, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: NoWaveSpacing.large),
                    if (busy) ...[
                      Text(
                        '本机的数据文件正被另一个窗口占用（多半是它还有一次升级没做完）。'
                        '等那个窗口结束后再试一次就行，不用改动任何配置。',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: NoWaveSpacing.small),
                      Text(
                        'Local storage is busy: another window is opening it, '
                        'probably finishing an upgrade. Wait for it, then retry - '
                        'nothing about this build is misconfigured.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (onRetry != null) ...[
                        const SizedBox(height: NoWaveSpacing.large),
                        NoWaveButton(label: '重试 · Retry', onPressed: onRetry),
                      ],
                    ] else if (config) ...[
                      Text(
                        '这个构建编译进来的地址不是一个可用的 origin：要 http(s):// 开头、'
                        '要有主机名，不能带查询参数或 #片段（带路径是可以的）。'
                        '配置文件你已经有了，问题在它的值——改完要重新构建才会生效。',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: NoWaveSpacing.small),
                      Text(
                        'The origin compiled into this build is unusable: it needs '
                        'http(s)://, a host, and no query or fragment (a path is '
                        'fine). The config file is already there - the value is what '
                        'needs fixing, and only a rebuild picks it up.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: NoWaveSpacing.small),
                      const SelectableText(
                        'flutter run --debug --dart-define-from-file=env.json',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          color: AppPalette.mutedOnInk,
                        ),
                      ),
                    ] else ...[
                      Text(
                        '启动停在配置之外的某一步。上面那一行原始错误就是全部线索——'
                        '把它抄进 issue 比任何猜测都有用。这里要改的不是 env.json。',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: NoWaveSpacing.small),
                      Text(
                        'Startup stopped somewhere other than its configuration. The '
                        'line above is the whole clue - quoting it in a report beats '
                        'guessing, and env.json is not what needs changing here.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The headline for [cause], and nothing else: each cause gets the noun the
/// user should repeat back, so a transient wait is never described as a broken
/// installation and a broken value is never described as an empty one.
String _title(StartupFailureCause cause) {
  return switch (cause) {
    StartupFailureCause.storageBusy => '存储暂时繁忙 · Storage is busy',
    StartupFailureCause.configInvalid => 'API 地址不可用 · API origin unusable',
    StartupFailureCause.unknown => '无法启动 · Unable to start',
  };
}

/// Paper on ink, one accent. No seed colour: a generated scheme is exactly how
/// the purple got in.
final ThemeData _theme = ThemeData(
  useMaterial3: true,
  colorScheme: const ColorScheme.dark(
    primary: AppPalette.orange,
    onPrimary: AppPalette.ink,
    secondary: AppPalette.orange,
    surface: AppPalette.ink,
    onSurface: AppPalette.paper,
    error: AppPalette.errorOnInk,
    onError: AppPalette.ink,
  ),
  scaffoldBackgroundColor: AppPalette.ink,
  textTheme: const TextTheme(
    headlineSmall: TextStyle(color: AppPalette.paper),
    bodyMedium: TextStyle(color: AppPalette.paper),
  ),
);
