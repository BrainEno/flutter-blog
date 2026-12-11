import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/user/presentation/pages/profile_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'router_test.dart' show Harness, sampleUser;

/// The profile menu is rendered by capability, not by source.
///
/// ADR 0003 asks for exactly this: a row a source cannot honour is not
/// offered, and a source without an account does not get a sign-in button
/// that could never succeed. The rows below are the account's own, so a
/// source that has no account offers none of them.
void main() {
  setUp(() => GetIt.instance.reset());

  /// The workspace source: pages to read, and no account, no inbox and no
  /// publishing.
  ContentSource workspace() => notionContentSource(dataSourceId: 'ds-1');

  Future<void> pumpProfile(
    WidgetTester tester, {
    required ContentSource source,
    required bool signedIn,
  }) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    if (signedIn) harness.appUserCubit.updateUser(sampleUser());
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeBloc>.value(value: harness.themeBloc),
          BlocProvider<AppUserCubit>.value(value: harness.appUserCubit),
          BlocProvider<AuthBloc>.value(value: harness.authBloc),
        ],
        child: ContentSourceScope(
          source: source,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.lightThemeMode,
            home: const ProfilePage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a source without an inbox offers no inbox rows', (tester) async {
    await pumpProfile(tester, source: workspace(), signedIn: true);

    expect(find.text('Notifications'), findsNothing);
    expect(find.text('Messages'), findsNothing);
    // The group itself goes: a titled group with nothing under it says the
    // reader has an inbox and has nothing in it.
    expect(find.text('Inbox'), findsNothing);
  });

  testWidgets('a source without an account offers no account rows', (
    tester,
  ) async {
    await pumpProfile(tester, source: workspace(), signedIn: true);

    expect(find.text('Edit profile'), findsNothing);
    expect(find.text('Change password'), findsNothing);
    expect(find.text('Sign-in sessions'), findsNothing);
    // The reading history is the device's own, and the workspace keeps one.
    expect(find.text('Reading history'), findsOneWidget);
  });

  testWidgets('a source that cannot publish offers no writing button', (
    tester,
  ) async {
    await pumpProfile(tester, source: workspace(), signedIn: true);

    expect(find.byKey(const Key('profile-write-article')), findsNothing);
    expect(find.text('Write a new article'), findsNothing);
  });

  testWidgets(
    'a reader who is not signed in is not offered a sign-in for a source '
    'that has no account',
    (tester) async {
      await pumpProfile(tester, source: workspace(), signedIn: false);

      expect(find.text('This source has no account'), findsOneWidget);
      expect(find.text('Sign in'), findsNothing);
      // The app's own rows are still there: the way back to the source
      // settings does not need an account.
      expect(find.text('Notion workspace'), findsOneWidget);
    },
  );

  testWidgets('a source with an account still offers the sign-in', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeBloc>.value(value: harness.themeBloc),
          BlocProvider<AppUserCubit>.value(value: harness.appUserCubit),
          BlocProvider<AuthBloc>.value(value: harness.authBloc),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.lightThemeMode,
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No registry: the container has not decided anything, so the sign-in
    // stays - it is the only way into an account the app does not know about.
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('This source has no account'), findsNothing);
  });
}
