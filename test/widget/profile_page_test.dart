import 'dart:async';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/common/widgets/no_wave_action_row.dart';
import 'package:belog/core/common/widgets/no_wave_avatar.dart';
import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/nowave/session/session_identity.dart';
import 'package:belog/core/theme/app_theme_mode.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/core/theme/theme_preference_store.dart';
import 'package:belog/features/auth/domain/account_editorial_capacity.dart';
import 'package:belog/features/auth/domain/repositories/account_editorial_repository.dart';
import 'package:belog/features/auth/domain/repositories/auth_repository.dart';
import 'package:belog/features/auth/domain/usecases/current_user.dart';
import 'package:belog/features/auth/domain/usecases/user_login.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_out.dart';
import 'package:belog/features/auth/domain/usecases/user_sign_up.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/auth/presentation/bloc/editorial_capacity_cubit.dart';
import 'package:belog/features/messages/presentation/bloc/message_unread_badge_cubit.dart';
import 'package:belog/features/notifications/domain/entities/app_notification.dart';
import 'package:belog/features/notifications/domain/entities/notification_page.dart';
import 'package:belog/features/notifications/domain/repositories/notification_repository.dart';
import 'package:belog/features/notifications/presentation/bloc/notification_badge_cubit.dart';
import 'package:belog/features/user/domain/usecases/export_user_data.dart';
import 'package:belog/features/user/presentation/pages/profile_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/message_fakes.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockExporter extends Mock implements ExportUserData {}

/// The one editorial answer the profile menu reads (#377). A `null` capacity
/// stands for "the request did not answer", which is a [Failure] here rather
/// than a capacity: the row must not be invented from a network error.
class _FakeEditorialRepository implements AccountEditorialRepository {
  _FakeEditorialRepository(this.capacity);

  AccountEditorialCapacity? capacity;
  int calls = 0;

  @override
  Future<Either<Failure, AccountEditorialCapacity>> readCapacity(
    WriteScope scope,
  ) async {
    calls++;
    final answer = capacity;
    if (answer == null) return left(Failure('the read did not answer'));
    return right(answer);
  }
}

class _ThemeStore implements ThemePreferenceStore {
  _ThemeStore(this.mode);
  AppThemeMode mode;

  @override
  Future<AppThemeMode> load() async => mode;

  @override
  Future<void> save(AppThemeMode value) async => mode = value;
}

/// A signed-in session for the badge, with no stream traffic: these tests
/// navigate, they do not switch accounts.
class _BadgeIdentity implements NowaveSessionIdentity {
  @override
  String? get activeUserId => 'viewer';

  @override
  String? get accessToken => 'fake-token';

  @override
  int get sessionGeneration => 1;

  @override
  Stream<void> get identityChanges => const Stream<void>.empty();
}

/// Only the count matters here; the other inbox calls are never reached from
/// the profile page.
class _BadgeRepository implements NotificationRepository {
  _BadgeRepository({this.count = 3});

  int count;
  int calls = 0;

  @override
  Future<Either<Failure, int>> unreadCount({required WriteScope fence}) async {
    calls++;
    return right(count);
  }

  @override
  Future<Either<Failure, NotificationPage>> list({
    required WriteScope fence,
    int limit = 50,
    String? cursor,
  }) async => right(const NotificationPage(items: [], nextCursor: null));

  @override
  Future<Either<Failure, AppNotification>> markRead(
    String id, {
    required WriteScope fence,
  }) async => throw UnimplementedError('not asked from the profile page');

  @override
  Future<Either<Failure, int>> markAllRead({required WriteScope fence}) async =>
      throw UnimplementedError('not asked from the profile page');
}

class _Harness {
  _Harness(
    this.user, {
    AppThemeMode mode = AppThemeMode.light,
    int unread = 3,
    List<int> messageUnreadCounts = const [],
    AccountEditorialCapacity? editorial,
  }) {
    store = _ThemeStore(mode);
    theme = ThemeBloc(store);
    appUser = AppUserCubit()..updateUser(user);
    final repository = _MockAuthRepository();
    auth = AuthBloc(
      userSignUp: UserSignUp(repository),
      userLogin: UserLogin(repository),
      userSignOut: UserSignOut(repository),
      currentUser: CurrentUser(repository),
      appUserCubit: appUser,
      sessionGeneration: () => 0,
      hasActiveSession: () => false,
      isCurrentSessionUser: (_) => true,
    );
    notifications = _BadgeRepository(count: unread);
    badge = NotificationBadgeCubit(
      repository: notifications,
      identity: _BadgeIdentity(),
    );
    messages = FakeMessageRepository();
    messages.conversationsResult = [
      for (var index = 0; index < messageUnreadCounts.length; index++)
        testConversation(
          id: 'message-badge-$index',
          participants: ['viewer', 'author-$index'],
          unreadCount: messageUnreadCounts[index],
        ),
    ];
    messageBadge = MessageUnreadBadgeCubit(
      repository: messages,
      identity: _BadgeIdentity(),
    );
    editorialRepository = _FakeEditorialRepository(editorial);
    editorialCubit = EditorialCapacityCubit(
      repository: editorialRepository,
      identity: _BadgeIdentity(),
    );
    final profilePage = ProfilePage(
      badgeCubit: badge,
      messageBadgeCubit: messageBadge,
      editorialCubit: editorialCubit,
    );
    router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (_, _) => profilePage,
          routes: [
            for (final path in [
              'edit',
              'change-password',
              'change-email',
              'email-verification',
              'my-articles',
              'history',
              'notifications',
              'messages',
              'sessions',
              'featured-shelf',
              'taxonomy-admin',
              'about',
              'editor',
            ])
              GoRoute(
                path: path,
                builder: (_, _) => Scaffold(body: Text('destination: $path')),
              ),
          ],
        ),
      ],
    );
  }

  final User user;
  late final _ThemeStore store;
  late final ThemeBloc theme;
  late final AppUserCubit appUser;
  late final AuthBloc auth;
  late final _BadgeRepository notifications;
  late final NotificationBadgeCubit badge;
  late final FakeMessageRepository messages;
  late final MessageUnreadBadgeCubit messageBadge;
  late final _FakeEditorialRepository editorialRepository;
  late final EditorialCapacityCubit editorialCubit;
  late final GoRouter router;

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeBloc>.value(value: theme),
          BlocProvider<AppUserCubit>.value(value: appUser),
          BlocProvider<AuthBloc>.value(value: auth),
        ],
        child: BlocBuilder<ThemeBloc, ThemeState>(
          builder: (context, state) => MaterialApp.router(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.lightThemeMode,
            darkTheme: AppTheme.darkThemeMode,
            themeMode: state.themeMode,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dispose() async {
    router.dispose();
    await editorialCubit.close();
    await messageBadge.close();
    await badge.close();
    await auth.close();
    await appUser.close();
    await theme.close();
  }
}

User _user({String name = 'A reader'}) => User(
  id: 'viewer',
  email: 'viewer@example.invalid',
  name: name,
  avatarUrl: 'file:///not-a-portrait.png',
  website: 'https://example.invalid/a-long-profile-address',
  updatedAt: DateTime.utc(2025),
);

/// The badge whose own screen-reader label is exactly [label].
///
/// The label is read from the widget rather than from the announcement a
/// screen reader would read out: the badge's annotation is merged into the
/// row's own node, so the announcement carries the row's title and the badge
/// together, and a search for the label in it finds a sentence rather than
/// the label. Matching the label whole is also what tells the two badges
/// apart - "5 unread" is a prefix of "At least 5 unread messages in ...", so
/// a partial match would find both.
Finder _badgeWithLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == label,
);

void main() {
  for (final locale in [const Locale('zh'), const Locale('en')]) {
    for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
      testWidgets('profile fits 320px and 2x text: $locale ${mode.name}', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final semantics = tester.ensureSemantics();
        try {
          final user = _user(name: 'A long author name with several words');
          final harness = _Harness(user, mode: mode);
          addTearDown(harness.dispose);
          final l10n = lookupAppLocalizations(locale);
          await harness.pump(tester, locale: locale, textScale: 2);

          expect(find.text(user.name), findsOneWidget);
          expect(find.text(user.website), findsOneWidget);
          expect(find.byType(NoWaveAvatar), findsOneWidget);
          expect(find.byIcon(Icons.person_outline), findsOneWidget);
          expect(
            find.bySemanticsLabel(l10n.avatarOf(user.name)),
            findsOneWidget,
          );
          for (final label in [
            l10n.notificationsTitle,
            l10n.messagesTitle,
            l10n.menuMyArticles,
            l10n.publishQueueTitle,
            l10n.menuReadingHistory,
            l10n.menuEditProfile,
            l10n.accountEmailTitle,
            l10n.emailVerifyTitle,
            l10n.menuChangePassword,
            l10n.accountSessionsTitle,
            l10n.exportMyData,
            l10n.notionSourceMenuLabel,
            l10n.menuAbout,
            l10n.logout,
          ]) {
            await tester.scrollUntilVisible(find.text(label), 140);
            expect(find.text(label), findsOneWidget);
          }
          // Every row of the page, once: the Notion source is one of them,
          // and a row that rendered twice would be a page that lies about
          // what it offers.
          expect(find.byType(NoWaveActionRow), findsNWidgets(14));
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      });
    }
  }

  testWidgets('a refused account is not offered the featured shelf row', (
    tester,
  ) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final harness = _Harness(_user());
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.scrollUntilVisible(find.text(l10n.menuAbout), 140);
    expect(find.text(l10n.featuredShelfTitle), findsNothing);
    // The read happened once: a refused account is not asked again on every
    // rebuild, and nothing polls it.
    expect(harness.editorialRepository.calls, 1);
  });

  testWidgets('an editor is offered the row, and unknown role keeps it', (
    tester,
  ) async {
    for (final capacity in [
      AccountEditorialCapacity.granted,
      AccountEditorialCapacity.unknown,
    ]) {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final harness = _Harness(_user(), editorial: capacity);
      addTearDown(harness.dispose);
      await harness.pump(tester);
      final label = l10n.featuredShelfTitle;
      // `unknown` is deliberately the same as `granted` here: nobody has been
      // told "no", and hiding the entry from a deployment that never answered
      // the question would lock an editor out of a server that would accept.
      expect(find.text(label), findsOneWidget);
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('destination: featured-shelf'), findsOneWidget);
      harness.router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePage), findsOneWidget);
    }
  });

  testWidgets('the catalogue row follows the same role rule', (tester) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final capacity in [
      AccountEditorialCapacity.granted,
      AccountEditorialCapacity.unknown,
    ]) {
      final harness = _Harness(_user(), editorial: capacity);
      addTearDown(harness.dispose);
      await harness.pump(tester);
      final label = l10n.taxonomyAdminTitle;
      expect(find.text(label), findsOneWidget);
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('destination: taxonomy-admin'), findsOneWidget);
      harness.router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePage), findsOneWidget);
    }

    final denied = _Harness(
      _user(),
      editorial: AccountEditorialCapacity.denied,
    );
    addTearDown(denied.dispose);
    await denied.pump(tester);
    // `denied` is the only answer that hides a row: the server said no, so the
    // app does not offer a control it has been told will be refused.
    expect(find.text(l10n.taxonomyAdminTitle), findsNothing);
    expect(find.text(l10n.featuredShelfTitle), findsNothing);
  });

  testWidgets('theme toggle changes and persists the selected mode', (
    tester,
  ) async {
    final harness = _Harness(_user());
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await tester.tap(find.byTooltip('Switch to dark theme'));
    await tester.pumpAndSettle();
    expect(harness.theme.state.themeMode, ThemeMode.dark);
    expect(harness.store.mode, AppThemeMode.dark);
    expect(find.byTooltip('Switch to light theme'), findsOneWidget);
    await tester.tap(find.byTooltip('Switch to light theme'));
    await tester.pumpAndSettle();
    expect(harness.store.mode, AppThemeMode.light);
  });

  testWidgets('profile actions navigate to the intended destinations', (
    tester,
  ) async {
    final harness = _Harness(_user());
    addTearDown(harness.dispose);
    await harness.pump(tester);
    for (final entry in <String, String>{
      'Messages': 'messages',
      'My articles': 'my-articles',
      'Reading history': 'history',
      'Edit profile': 'edit',
      'Change e-mail': 'change-email',
      'Verify e-mail': 'email-verification',
      'Change password': 'change-password',
      'Sign-in sessions': 'sessions',
      'About': 'about',
    }.entries) {
      // The whole menu is one child of the list, so every row is built
      // already; bring the row on screen before tapping it.
      await tester.ensureVisible(find.text(entry.key));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(find.text('destination: ${entry.value}'), findsOneWidget);
      harness.router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePage), findsOneWidget);
    }
  });

  testWidgets('a signed-in reader can start a new article from the profile', (
    tester,
  ) async {
    final harness = _Harness(_user());
    addTearDown(harness.dispose);
    await harness.pump(tester);
    final write = find.byKey(const Key('profile-write-article'));
    expect(write, findsOneWidget);
    expect(find.text('Write a new article'), findsOneWidget);
    await tester.ensureVisible(write);
    await tester.pumpAndSettle();
    await tester.tap(write);
    await tester.pumpAndSettle();
    expect(find.text('destination: editor'), findsOneWidget);
    harness.router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
  });

  testWidgets('the notification row shows the server unread count', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final harness = _Harness(_user(), unread: 3);
    addTearDown(harness.dispose);
    try {
      await harness.pump(tester);
      final l10n = lookupAppLocalizations(const Locale('en'));

      await tester.scrollUntilVisible(find.text(l10n.notificationsTitle), 100);

      // The number comes from the count endpoint, not from a loaded page.
      expect(harness.notifications.calls, 1);
      expect(find.text('3'), findsOneWidget);
      // A screen reader hears the meaning, not just "3".
      expect(_badgeWithLabel(l10n.notificationsUnreadCount(3)), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      // A handle left open fails the test even when every expectation passed.
      semantics.dispose();
    }
  });

  testWidgets('messages badge sums recent counts and refreshes on return', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final harness = _Harness(_user(), messageUnreadCounts: [2, 3]);
    addTearDown(harness.dispose);
    try {
      await harness.pump(tester);
      final l10n = lookupAppLocalizations(const Locale('en'));
      final messagesRow = find.widgetWithText(
        NoWaveActionRow,
        l10n.messagesTitle,
      );
      await tester.scrollUntilVisible(messagesRow, 100);
      await tester.ensureVisible(messagesRow);
      await tester.pumpAndSettle();

      expect(harness.messages.calls, ['conversations']);
      // The message count is a lower bound - it sums only the newest
      // conversations - so the badge says "at least", and the plain
      // number must not be shown as if it were the whole mailbox (#429).
      expect(find.text('≥5'), findsOneWidget);
      expect(find.text('5'), findsNothing);
      expect(find.text(l10n.messagesMenuHint), findsOneWidget);
      expect(
        _badgeWithLabel(l10n.messagesUnreadRecentCount(5)),
        findsOneWidget,
      );

      await tester.tap(messagesRow);
      await tester.pumpAndSettle();
      expect(find.text('destination: messages'), findsOneWidget);

      harness.messages.conversationsResult = [
        testConversation(
          id: 'message-badge-updated',
          participants: const ['viewer', 'author'],
          unreadCount: 1,
        ),
      ];
      harness.router.pop();
      await tester.pumpAndSettle();

      expect(harness.messages.calls, ['conversations', 'conversations']);
      expect(find.text('≥5'), findsNothing);
      expect(find.text('≥1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('a clear inbox shows no badge at all', (tester) async {
    final harness = _Harness(_user(), unread: 0);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));

    await tester.scrollUntilVisible(find.text(l10n.notificationsTitle), 100);

    expect(harness.notifications.calls, 1);
    expect(find.text('0'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a large count is capped so the row stays one line', (
    tester,
  ) async {
    final harness = _Harness(_user(), unread: 150);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));

    await tester.scrollUntilVisible(find.text(l10n.notificationsTitle), 100);

    expect(find.text('99+'), findsOneWidget);
    expect(find.text('150'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // #429: the notification badge is exact - the server counts - and the
  // message badge is a lower bound, because the API has no global count and
  // no cursor on the conversation list. Showing the two the same way would
  // let a reader take "3" for the whole mailbox and then find more unread
  // messages than the badge said. The two badges therefore have to look
  // different, and the approximate one must not wear the exact one's
  // clothes.
  testWidgets('the two badges do not claim the same kind of precision', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    // Both badges show 5. The exact one may say "5"; the approximate one
    // may not.
    final harness = _Harness(_user(), unread: 5, messageUnreadCounts: [5]);
    addTearDown(harness.dispose);
    try {
      await harness.pump(tester);
      final l10n = lookupAppLocalizations(const Locale('en'));

      final notificationsRow = find.widgetWithText(
        NoWaveActionRow,
        l10n.notificationsTitle,
      );
      final messagesRow = find.widgetWithText(
        NoWaveActionRow,
        l10n.messagesTitle,
      );
      await tester.scrollUntilVisible(notificationsRow, 100);
      await tester.ensureVisible(notificationsRow);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(messagesRow, 100);
      await tester.ensureVisible(messagesRow);
      await tester.pumpAndSettle();

      // The exact badge shows the number it was given.
      expect(find.text('5'), findsOneWidget);
      // The approximate badge shows a lower bound, and never the bare
      // number that would read as a total.
      expect(find.text('≥5'), findsOneWidget);

      // The screen reader is told the difference too. The badge's own label
      // is matched whole: "5 unread" is a prefix of the message one, which
      // says "At least 5 unread messages in ...", so a partial match would
      // find both and prove nothing. The row's title and hint are announced
      // with the badge, so the merged announcement is longer than the label
      // - which is why the label the widget carries is what is checked.
      expect(_badgeWithLabel(l10n.notificationsUnreadCount(5)), findsOneWidget);
      expect(
        _badgeWithLabel(l10n.messagesUnreadRecentCount(5)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('closing the inbox re-reads the count', (tester) async {
    final harness = _Harness(_user(), unread: 3);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));

    // Scroll it fully into view, not merely on screen: a row clipped by the
    // viewport edge takes the tap with it and nothing navigates.
    final inboxRow = find.widgetWithText(
      NoWaveActionRow,
      l10n.notificationsTitle,
    );
    await tester.scrollUntilVisible(inboxRow, 100);
    await tester.ensureVisible(inboxRow);
    await tester.pumpAndSettle();
    await tester.tap(inboxRow);
    await tester.pumpAndSettle();
    expect(find.text('destination: notifications'), findsOneWidget);

    // Reading notifications there is what changes the count.
    harness.notifications.count = 0;
    harness.router.pop();
    await tester.pumpAndSettle();

    expect(harness.notifications.calls, 2);
    expect(find.text('3'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('export remains guarded while in flight and reports failures', (
    tester,
  ) async {
    final user = _user();
    final harness = _Harness(user);
    final exporter = _MockExporter();
    final pending = Completer<Either<Failure, void>>();
    final l10n = lookupAppLocalizations(const Locale('en'));
    when(
      () => exporter.exportAndShare(
        user: user,
        shareTitle: l10n.exportShareTitle,
      ),
    ).thenAnswer((_) => pending.future);
    GetIt.instance.registerSingleton<ExportUserData>(exporter);
    addTearDown(() async {
      await harness.dispose();
      await GetIt.instance.reset();
    });
    await harness.pump(tester);
    // The export row is second to last in the menu; on the default
    // test surface it sits below the fold, so it has to be scrolled fully into
    // view before the tap can reach it.
    await tester.ensureVisible(find.text(l10n.exportMyData));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.exportMyData));
    await tester.pump();
    expect(find.byType(NoWaveLoadingLabel), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(NoWaveLoadingLabel), findsOneWidget);
    verify(
      () => exporter.exportAndShare(
        user: user,
        shareTitle: l10n.exportShareTitle,
      ),
    ).called(1);

    pending.complete(left(Failure.networkOffline()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(NoWaveLoadingLabel), findsNothing);
    expect(
      find.text('No network connection — check your settings'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
