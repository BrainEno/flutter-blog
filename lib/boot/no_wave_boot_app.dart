import 'dart:async';

import 'package:belog/app.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/boot/boot_sequence.dart';
import 'package:belog/boot/no_wave_splash_screen.dart';
import 'package:belog/boot/startup_failure_app.dart';
import 'package:belog/boot/startup_failure_cause.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/di/backend_switch.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/init_dependencies.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Runs everything the app needs before its first route; throws when the
/// injector itself cannot be built.
typedef BootRunner = Future<void> Function();

/// What `main()` starts: the curtain first, the app as soon as it is usable.
///
/// The ordering matters. `runApp` happens immediately, with no dependency work
/// in front of it, so the operating system's static launch image is replaced by
/// a live frame as fast as the engine can draw one. Boot then runs *inside* the
/// app, in parallel with the curtain animation, and the real tree is built
/// behind the closing columns so lifting them reveals content rather than a
/// black rectangle.
///
/// A boot failure does not get the theatrical treatment: it renders
/// [StartupFailureApp] as soon as it is known, because "your configuration is
/// broken" is the one message that must not wait three seconds.
class NoWaveBootApp extends StatefulWidget {
  const NoWaveBootApp({
    super.key,
    this.boot = runBootSequence,
    this.appBuilder,
  });

  /// What has to succeed before the app can be built. Injectable so a test can
  /// drive the boot screen without the service locator.
  final BootRunner boot;

  /// Builds the app behind the curtain. Defaults to the real root; a test
  /// supplies a stand-in for the same reason.
  final Widget Function()? appBuilder;

  @override
  State<NoWaveBootApp> createState() => _NoWaveBootAppState();
}

class _NoWaveBootAppState extends State<NoWaveBootApp> {
  final Completer<void> _booted = Completer<void>();

  bool _ready = false;
  bool _curtainGone = false;
  String? _failure;

  /// Whether the container is being replaced (a runtime backend switch,
  /// ADR 0012). The tree is taken away while it happens: the widgets below
  /// hold registrations that are about to disappear.
  bool _containerRebuilding = false;

  /// Which advice the failure behind [_failure] has earned. Decided once, in
  /// [_run], so the retry affordance and the screen cannot disagree.
  StartupFailureCause _failureCause = StartupFailureCause.unknown;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
    containerStatus.addListener(_onContainerStatus);
  }

  /// Rebuilds the tree when the container was replaced.
  ///
  /// A switch replaces every singleton - the session manager, the client,
  /// the stores - so a tree still holding the old ones would keep talking to
  /// the backend the switch left.
  void _onContainerStatus() {
    if (!mounted) return;
    final status = containerStatus.value;
    final failure = status.failure;
    if (failure != null) {
      // The rebuild failed and the previous container could not be put back,
      // so there is nothing to render. The failure screen says so instead of
      // building a tree out of registrations that are not there.
      setState(() {
        _containerRebuilding = false;
        _failure = failure;
        _failureCause = StartupFailureCause.unknown;
      });
      return;
    }
    setState(() => _containerRebuilding = status.rebuilding);
  }

  @override
  void dispose() {
    containerStatus.removeListener(_onContainerStatus);
    super.dispose();
  }

  Future<void> _run() async {
    try {
      await widget.boot();
    } catch (error, stackTrace) {
      _logBootFailure(error, stackTrace);
      if (!mounted) return;
      setState(() {
        _failure = '$error';
        // Classified here, not in the view: the screen should not learn
        // SQLite's error text. `classifyStartupFailure` matches on
        // `isDatabaseBusy` - the predicate the launch retry already waits on -
        // so the retry affordance and the storage layer cannot disagree about
        // what counted as transient.
        _failureCause = classifyStartupFailure(error);
      });
      return;
    }
    if (!mounted) return;
    if (!_booted.isCompleted) _booted.complete();
    setState(() => _ready = true);
  }

  /// Kept out of the catch block so a logging failure cannot mask the boot
  /// failure that is being reported.
  void _logBootFailure(Object error, StackTrace stackTrace) {
    AppLogger.error('Startup failed', error: error, stackTrace: stackTrace);
  }

  /// Runs boot again, for the one failure expected to clear on its own.
  ///
  /// Safe to re-run because the failure this offers it for happens before the
  /// injector registers anything: `openForLaunch` is the first storage step of
  /// `initDependencies`, so there is no half-built container to unwind.
  void _retryBoot() {
    if (!mounted) return;
    setState(() {
      _failure = null;
      _failureCause = StartupFailureCause.unknown;
    });
    unawaited(_run());
  }

  void _handleCurtainFinished() {
    if (!mounted || _curtainGone) return;
    setState(() => _curtainGone = true);
  }

  Widget _buildApp() {
    final builder = widget.appBuilder;
    if (builder != null) return builder();
    // The source the whole tree belongs to. Every screen that offers a
    // shared entry point asks this scope what the source can do, so no
    // screen has to know which source it is talking to (ADR 0003).
    final registry = serviceLocator<ContentSourceRegistry>();
    final source = registry.activeSource;
    if (!source.capabilities.remoteRoutes) {
      // No account and no remote reading routes are active, so the providers
      // that read them are not created at all.
      return ContentSourceScope(
        source: source,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ThemeBloc>.value(value: serviceLocator<ThemeBloc>()),
            BlocProvider<LocaleBloc>.value(value: serviceLocator<LocaleBloc>()),
          ],
          child: const NoWaveApp(localOnly: true),
        ),
      );
    }
    return ContentSourceScope(
      source: source,
      child: MultiBlocProvider(
        providers: [
          // These are GetIt lazy singletons. `create` would make each provider
          // believe it owns the instance and close it when this root unmounts;
          // then a later root rebuild receives a permanently closed singleton.
          BlocProvider<ThemeBloc>.value(value: serviceLocator<ThemeBloc>()),
          BlocProvider<LocaleBloc>.value(value: serviceLocator<LocaleBloc>()),
          if (serviceLocator.isRegistered<AuthBloc>())
            BlocProvider<AuthBloc>.value(value: serviceLocator<AuthBloc>()),
          BlocProvider<AppUserCubit>.value(
            value: serviceLocator<AppUserCubit>(),
          ),
        ],
        child: const NoWaveApp(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final failure = _failure;
    if (failure != null) {
      // Only the transient cause retries: a rebuild cannot be waited out, and
      // an unknown cause has not been shown to clear.
      final cause = _failureCause;
      return StartupFailureApp(
        message: failure,
        cause: cause,
        onRetry: cause == StartupFailureCause.storageBusy ? _retryBoot : null,
      );
    }

    // Both children keep their position across rebuilds: the app is inserted
    // where the ink placeholder was, and the curtain is only removed once it
    // has already left the screen. Inserting the app *behind* the curtain is
    // what makes the lift a reveal instead of a swap.
    //
    // The Directionality is for the placeholder, not for the app: each child
    // brings its own `MaterialApp`, but the `Stack` itself sits above both and
    // has no ancestor to read a text direction from at the root of `runApp`.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_ready && !_containerRebuilding)
            ExcludeSemantics(
              excluding: !_curtainGone,
              child: IgnorePointer(ignoring: !_curtainGone, child: _buildApp()),
            )
          else
            const ColoredBox(color: AppPalette.ink),
          if (!_curtainGone) _curtain(),
        ],
      ),
    );
  }

  /// The curtain needs its own localization scope: the app's `LocaleBloc` has
  /// not necessarily been restored yet, and its catalogs must not be read
  /// through a router that does not exist yet.
  Widget _curtain() {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _curtainTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      localeListResolutionCallback: resolveAppLocale,
      supportedLocales: const [Locale('zh'), Locale('en')],
      home: NoWaveSplashScreen(
        ready: _booted.future,
        onFinished: _handleCurtainFinished,
      ),
    );
  }
}

/// Ink, paper and one orange accent - the only theme the curtain needs.
final ThemeData _curtainTheme = ThemeData(
  useMaterial3: true,
  colorScheme: const ColorScheme.dark(
    primary: AppPalette.orange,
    onPrimary: AppPalette.paper,
    secondary: AppPalette.orange,
    surface: AppPalette.ink,
    onSurface: AppPalette.paper,
    error: AppPalette.errorOnInk,
    onError: AppPalette.ink,
  ),
  scaffoldBackgroundColor: AppPalette.ink,
);
