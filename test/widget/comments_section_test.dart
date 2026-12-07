import 'dart:async';

import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/core/nowave/session/session_identity.dart';

import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/common/widgets/no_wave_avatar.dart';
import 'package:belog/core/design/components/no_wave_loading_label.dart';
import 'package:belog/core/design/components/no_wave_button.dart';
import 'package:belog/core/design/components/no_wave_link_button.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/utils/format_date.dart';
import 'package:belog/features/blog/domain/entities/comment.dart';
import 'package:belog/features/blog/domain/entities/comment_page.dart';
import 'package:belog/features/blog/domain/usecases/comment.dart';
import 'package:belog/features/blog/presentation/bloc/comment/comment_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/comment/comment_event.dart';
import 'package:belog/features/blog/presentation/bloc/comment/comment_state.dart';
import 'package:belog/features/blog/presentation/widgets/comments_section.dart';
import 'package:belog/features/blog/presentation/comments/comment_tile.dart';
import 'package:belog/features/blog/presentation/comments/comment_composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:uuid/uuid.dart';

const _fence = NowaveSessionFence(userId: 'u1', generation: 1);

class _Identity implements NowaveSessionIdentity {
  @override
  String? get activeUserId => 'viewer-1';
  @override
  String? get accessToken => 'token';
  @override
  int get sessionGeneration => 1;
  @override
  Stream<void> get identityChanges => const Stream.empty();
}

class MockGetComments extends Mock implements GetComments {}

class MockCreateComment extends Mock implements CreateComment {}

class MockDeleteComment extends Mock implements DeleteComment {}

class MockCommentBloc extends Mock implements CommentBloc {}

class MockUuid extends Mock implements Uuid {}

void _ignoreAuthor(String userId) {}

Comment _comment(
  String id, {
  String authorId = 'someone-else',
  String content = '写得真好',
  String? parentId,
  DateTime? editedAt,
  bool isPlainText = false,
  List<Comment> replies = const [],
}) => Comment(
  id: id,
  articleId: 'server-uuid-1',
  authorId: authorId,
  parentCommentId: parentId,
  content: content,
  createdAt: DateTime.utc(2025, 6, 1),
  editedAt: editedAt,
  isPlainText: isPlainText,
  replies: replies,
);

CommentPage _page(List<Comment> items, {String? cursor}) =>
    CommentPage(items: items, nextCursor: cursor);

User _user() => User(
  id: 'viewer-1',
  email: 'viewer@example.invalid',
  name: '读者',
  updatedAt: DateTime.utc(2024),
);

Future<void> _pumpSection(
  WidgetTester tester, {
  required AppUserCubit appUserCubit,
  required CommentBloc commentBloc,
  Locale locale = const Locale('zh'),
  double textScale = 1,
  double horizontalPadding = 0,
  VoidCallback? onRequestLogin,
  String? articleAuthorId,
}) {
  return tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<AppUserCubit>.value(value: appUserCubit),
        BlocProvider<CommentBloc>.value(value: commentBloc),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: textScale == 1
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: CommentsSection(
                slug: 'my-slug',
                onOpenAuthor: _ignoreAuthor,
                onRequestLogin: onRequestLogin,
                articleAuthorId: articleAuthorId,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  late MockGetComments getComments;
  late MockCreateComment createComment;
  late MockDeleteComment deleteComment;
  late AppUserCubit appUserCubit;
  late MockUuid uuid;

  setUpAll(() {
    registerFallbackValue(_fence);
    registerFallbackValue(
      CreateCommentParams(slug: '', content: '', idempotencyKey: ''),
    );
    registerFallbackValue(const CommentDeleteRequested('fallback'));
  });

  setUp(() {
    getComments = MockGetComments();
    createComment = MockCreateComment();
    deleteComment = MockDeleteComment();
    appUserCubit = AppUserCubit();
    uuid = MockUuid();
    when(() => uuid.v4()).thenAnswer((_) => 'key-0');
  });

  tearDown(() async {
    await appUserCubit.close();
  });

  /// The bloc must be created inside the test body: its event queue is
  /// zone-bound, so a bloc built in setUp (outside the widget test's
  /// fake-async zone) would never deliver events and the section would
  /// spin its loading indicator forever.
  CommentBloc buildBloc() => CommentBloc(
    getComments: getComments,
    createComment: createComment,
    deleteComment: deleteComment,
    slug: 'my-slug',
    uuidGenerator: uuid,
    sessionIdentity: _Identity(),
  );

  testWidgets('renders the thread with nested replies (plain text)', (
    tester,
  ) async {
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([
          _comment(
            'c1',
            replies: [_comment('c2', content: '同感', parentId: 'c1')],
          ),
          _comment('c3', content: '沙发'),
        ]),
      ),
    );

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    expect(find.text('写得真好'), findsOneWidget);
    expect(find.text('同感'), findsOneWidget);
    expect(find.text('沙发'), findsOneWidget);
    // Two roots + one nested reply share the same neutral portrait component.
    expect(find.text('已加载 3 条'), findsOneWidget);
    expect(find.byType(NoWaveAvatar), findsNWidgets(3));
  });

  testWidgets('a comment keeps one text column and four type steps', (
    tester,
  ) async {
    // Signed in, so the first action reads as a plain reply.
    appUserCubit.updateUser(_user());
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([
          _comment(
            'c1',
            replies: [_comment('c2', content: '同感', parentId: 'c1')],
          ),
        ]),
      ),
    );
    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('zh'));
    final name = l10n.anonymousReader;
    final date = formatDate(const Locale('zh'), DateTime.utc(2025, 6, 1));
    Finder tile(String id) => find.byWidgetPredicate(
      (widget) => widget is CommentTile && widget.comment.id == id,
    );
    Finder inTile(String id, Finder matching) =>
        find.descendant(of: tile(id), matching: matching).first;
    double left(Finder finder) => tester.getTopLeft(finder).dx;

    final rootName = inTile('c1', find.text(name));
    final rootDate = inTile('c1', find.text(date));
    final rootBody = inTile('c1', find.text('写得真好'));
    final rootReply = inTile('c1', find.widgetWithText(NoWaveLinkButton, '回复'));
    final replyName = inTile('c2', find.text(name));
    final replyBody = inTile('c2', find.text('同感'));

    // The thread is one card; the face sits its inset in from the card's
    // edge, and who, when, what and the actions all start on one text
    // column beside it.
    final card = find.byKey(const ValueKey('comment-thread-c1'));
    expect(left(card), 0);
    expect(
      find.descendant(of: card, matching: find.text('同感')),
      findsOneWidget,
      reason: 'a reply stays inside its thread card',
    );
    const inset = CommentTile.cardInset;
    expect(left(find.byType(NoWaveAvatar).first), inset);
    for (final part in [rootName, rootDate, rootBody, rootReply]) {
      expect(left(part), inset + CommentTile.rootTextColumn);
    }
    // A reply's face hangs from that column; its own words share a column.
    expect(
      left(find.byType(NoWaveAvatar).last),
      inset + CommentTile.rootTextColumn,
    );
    expect(left(replyName), left(replyBody));
    expect(left(replyBody), greaterThan(inset + CommentTile.rootTextColumn));
    // The rail the replies hang from runs under the centre of the face.
    final rail = tester.getRect(
      find.byKey(const ValueKey('comment-replies-c1')),
    );
    expect(
      rail.left + NoWaveStroke.focus / 2,
      closeTo(tester.getCenter(find.byType(NoWaveAvatar).first).dx, 0.5),
    );
    // The avatar is centred on the stacked name and date, not on one line.
    final head = tester
        .getRect(rootName)
        .expandToInclude(tester.getRect(rootDate));
    expect(
      tester.getCenter(find.byType(NoWaveAvatar).first).dy,
      closeTo(head.center.dy, 1),
    );

    // Size and weight before colour: bold name, large body, small date;
    // a reply's words a step under its parent's.
    TextStyle style(Finder finder) => tester.widget<Text>(finder).style!;
    expect(style(rootName).fontWeight, FontWeight.w700);
    expect(style(rootBody).fontWeight, isNot(FontWeight.w700));
    expect(style(rootDate).fontSize, lessThan(style(rootName).fontSize!));
    expect(style(rootName).fontSize, lessThan(style(rootBody).fontSize!));
    expect(style(replyBody).fontSize, lessThan(style(rootBody).fontSize!));
  });

  testWidgets('each thread is its own card and the author is marked', (
    tester,
  ) async {
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([
          _comment(
            'c1',
            replies: [
              _comment(
                'c2',
                authorId: 'writer',
                content: '谢谢',
                parentId: 'c1',
                replies: [
                  _comment(
                    'c3',
                    content: '第三层',
                    parentId: 'c2',
                    replies: [_comment('c5', content: '第四层', parentId: 'c3')],
                  ),
                ],
              ),
            ],
          ),
          _comment('c4', content: '沙发'),
        ]),
      ),
    );
    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(
      tester,
      appUserCubit: appUserCubit,
      commentBloc: bloc,
      articleAuthorId: 'writer',
    );
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('zh'));
    final first = find.byKey(const ValueKey('comment-thread-c1'));
    final second = find.byKey(const ValueKey('comment-thread-c4'));
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    // Two cards with a visible gap of the darker paper between them.
    expect(
      tester.getRect(second).top,
      greaterThan(tester.getRect(first).bottom),
    );
    for (final body in ['写得真好', '谢谢', '第三层', '第四层']) {
      expect(
        find.descendant(of: first, matching: find.text(body)),
        findsOneWidget,
      );
    }
    // Only the article's author carries the badge.
    final badge = find.text(l10n.commentArticleAuthor);
    expect(badge, findsOneWidget);
    Finder tile(String id) => find.byWidgetPredicate(
      (widget) => widget is CommentTile && widget.comment.id == id,
    );
    expect(find.descendant(of: tile('c2'), matching: badge), findsOneWidget);
    expect(find.descendant(of: tile('c3'), matching: badge), findsNothing);
    // Past the levels that step in, a row names whom it answers.
    final answering = l10n.commentInReplyTo(l10n.anonymousReader);
    expect(
      find.descendant(of: tile('c5'), matching: find.text(answering)),
      findsOneWidget,
    );
    expect(find.text(answering), findsOneWidget);
    // It no longer steps in: its face lines up with its parent's.
    double faceLeft(String id) => tester
        .getTopLeft(
          find
              .descendant(of: tile(id), matching: find.byType(NoWaveAvatar))
              .first,
        )
        .dx;
    expect(faceLeft('c5'), faceLeft('c3'));
    expect(tester.takeException(), isNull);
  });

  for (final locale in [const Locale('en'), const Locale('zh')]) {
    testWidgets(
      'edited markers survive reply insertion and deletion at 320dp 2x in $locale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final semantics = tester.ensureSemantics();
        try {
          appUserCubit.updateUser(_user());
          final rootEdited = DateTime.utc(2026, 11, 10, 12);
          final childEdited = DateTime.utc(2026, 11, 11, 9, 5);
          when(() => getComments('my-slug')).thenAnswer(
            (_) async => right<Failure, CommentPage>(
              _page([
                _comment(
                  'root',
                  editedAt: rootEdited,
                  replies: [
                    _comment('child', parentId: 'root', editedAt: childEdited),
                  ],
                ),
                _comment('legacy', content: 'legacy body'),
              ]),
            ),
          );
          when(
            () => createComment(any(that: isA<CreateCommentParams>())),
          ).thenAnswer(
            (_) async => right<Failure, Comment>(
              _comment('new', parentId: 'root', content: 'new reply'),
            ),
          );
          when(
            () => deleteComment(
              'child',
              sessionFence: any(named: 'sessionFence'),
            ),
          ).thenAnswer((_) async => right<Failure, void>(null));
          final bloc = buildBloc();
          addTearDown(bloc.close);
          await _pumpSection(
            tester,
            appUserCubit: appUserCubit,
            commentBloc: bloc,
            locale: locale,
            textScale: 2,
            horizontalPadding: 16,
          );
          await tester.pumpAndSettle();
          final l10n = lookupAppLocalizations(locale);
          expect(find.text(l10n.commentEdited), findsNWidgets(2));
          final legacy = find.byWidgetPredicate(
            (widget) => widget is CommentTile && widget.comment.id == 'legacy',
          );
          expect(
            find.descendant(
              of: legacy,
              matching: find.text(l10n.commentEdited),
            ),
            findsNothing,
          );
          await tester.ensureVisible(find.text(l10n.commentEdited).first);
          await tester.pumpAndSettle();
          final label = tester
              .getSemantics(find.text(l10n.commentEdited).first)
              .getSemanticsData()
              .label;
          expect(label, contains(l10n.commentEdited));
          expect(tester.takeException(), isNull);
          bloc.add(
            const CommentSubmitted(
              content: 'new reply',
              parentCommentId: 'root',
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(l10n.commentEdited), findsNWidgets(2));
          expect(bloc.state.comments.first.editedAt, rootEdited);
          expect(bloc.state.comments.first.replies.first.editedAt, childEdited);
          expect(bloc.state.comments.first.createdAt, DateTime.utc(2025, 6, 1));
          bloc.add(const CommentDeleteRequested('child'));
          await tester.pumpAndSettle();
          expect(find.text(l10n.commentEdited), findsOneWidget);
          expect(bloc.state.comments.first.editedAt, rootEdited);
          expect(bloc.state.comments.first.replies.single.id, 'new');
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  testWidgets('loads subsequent pages and stops after a short page', (
    tester,
  ) async {
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1', content: '评论c1')], cursor: 'cursor-1'),
      ),
    );
    when(() => getComments('my-slug', cursor: 'cursor-1')).thenAnswer(
      (_) async =>
          right<Failure, CommentPage>(_page([_comment('c2', content: '评论c2')])),
    );

    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    expect(find.text('已加载 1 条'), findsOneWidget);
    expect(find.text('加载更多评论'), findsOneWidget);
    await tester.ensureVisible(find.text('加载更多评论'));
    await tester.tap(find.text('加载更多评论'));
    await tester.pumpAndSettle();

    expect(find.text('评论c2'), findsOneWidget);
    expect(find.text('已加载 2 条'), findsOneWidget);
    expect(find.text('加载更多评论'), findsNothing);
  });

  testWidgets('pagination remains available after deleting the loaded rows', (
    tester,
  ) async {
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1')], cursor: 'cursor-1'),
      ),
    );
    when(
      () => deleteComment('c1', sessionFence: any(named: 'sessionFence')),
    ).thenAnswer((_) async => right<Failure, void>(null));

    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    bloc.add(const CommentDeleteRequested('c1'));
    await tester.pumpAndSettle();

    expect(find.text('还没有评论，来说第一句吧'), findsOneWidget);
    expect(find.text('加载更多评论'), findsOneWidget);
  });

  testWidgets('a failed continuation page keeps rows and can be retried', (
    tester,
  ) async {
    var attempts = 0;
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1', content: '评论c1')], cursor: 'cursor-1'),
      ),
    );
    when(() => getComments('my-slug', cursor: 'cursor-1')).thenAnswer((
      _,
    ) async {
      attempts++;
      if (attempts == 1) {
        return left<Failure, CommentPage>(
          Failure('网络暂时不可用', code: 'network.unavailable'),
        );
      }
      return right<Failure, CommentPage>(
        _page([_comment('c2', content: '评论c2')]),
      );
    });

    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('加载更多评论'));
    await tester.tap(find.text('加载更多评论'));
    await tester.pumpAndSettle();
    expect(find.text('评论c1'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('评论c2'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(attempts, 2);
  });

  testWidgets('pagination loading uses the No Wave label', (tester) async {
    final continuationPage = Completer<Either<Failure, CommentPage>>();
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1', content: '评论c1')], cursor: 'cursor-1'),
      ),
    );
    when(
      () => getComments('my-slug', cursor: 'cursor-1'),
    ).thenAnswer((_) => continuationPage.future);

    final bloc = buildBloc();
    addTearDown(() async {
      if (!continuationPage.isCompleted) {
        continuationPage.complete(right<Failure, CommentPage>(_page([])));
      }
      await bloc.close();
    });
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('加载更多评论'));
    await tester.tap(find.text('加载更多评论'));
    await tester.pump();
    expect(find.byType(NoWaveLoadingLabel), findsOneWidget);

    continuationPage.complete(
      right<Failure, CommentPage>(_page([_comment('c2', content: '评论c2')])),
    );
    await tester.pumpAndSettle();
    expect(find.text('评论c2'), findsOneWidget);
  });

  testWidgets('a cursor-blind server shows a localized compatibility notice', (
    tester,
  ) async {
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1', content: '评论c1')], cursor: 'cursor-1'),
      ),
    );
    when(() => getComments('my-slug', cursor: 'cursor-1')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1', content: '评论c1')], cursor: 'cursor-1'),
      ),
    );

    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('加载更多评论'));
    await tester.tap(find.text('加载更多评论'));
    await tester.pumpAndSettle();

    expect(find.text('评论c1'), findsOneWidget);
    expect(find.text('此服务器暂不支持继续加载评论。'), findsOneWidget);
    expect(find.text('加载更多评论'), findsNothing);
  });

  testWidgets('comment and reply portraits delegate author selection', (
    tester,
  ) async {
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([
          _comment(
            'c1',
            authorId: 'first-author',
            replies: [_comment('c2', authorId: 'reply-author', parentId: 'c1')],
          ),
        ]),
      ),
    );
    final bloc = buildBloc();
    addTearDown(bloc.close);
    final opened = <String>[];
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AppUserCubit>.value(value: appUserCubit),
          BlocProvider<CommentBloc>.value(value: bloc),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: CommentsSection(slug: 'my-slug', onOpenAuthor: opened.add),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NoWaveAvatar).first);
    await tester.tap(find.byType(NoWaveAvatar).last);
    expect(opened, ['first-author', 'reply-author']);
  });

  testWidgets('signed-out readers see the login prompt, no composer', (
    tester,
  ) async {
    when(
      () => getComments('my-slug'),
    ).thenAnswer((_) async => right<Failure, CommentPage>(_page(const [])));

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    expect(find.text('登录后即可参与评论'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('还没有评论，来说第一句吧'), findsOneWidget);
  });

  for (final locale in [const Locale('en'), const Locale('zh')]) {
    testWidgets(
      'guest reply opens login and never preselects a target in $locale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final semantics = tester.ensureSemantics();
        try {
          when(() => getComments('my-slug')).thenAnswer(
            (_) async => right<Failure, CommentPage>(
              _page([
                _comment(
                  'root',
                  replies: [_comment('child', parentId: 'root')],
                ),
              ]),
            ),
          );
          var loginRequests = 0;
          final bloc = buildBloc();
          addTearDown(bloc.close);
          await _pumpSection(
            tester,
            appUserCubit: appUserCubit,
            commentBloc: bloc,
            locale: locale,
            textScale: 2,
            horizontalPadding: 16,
            onRequestLogin: () => loginRequests++,
          );
          await tester.pumpAndSettle();
          final l10n = lookupAppLocalizations(locale);
          final leaf = find.byWidgetPredicate(
            (widget) => widget is CommentTile && widget.comment.id == 'child',
          );
          final button = find.descendant(
            of: leaf,
            matching: find.widgetWithText(NoWaveLinkButton, l10n.signInToReply),
          );
          expect(find.text(l10n.signInToReply), findsNWidgets(2));
          expect(find.text(l10n.actionReply), findsNothing);
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
          final data = tester.getSemantics(button).getSemanticsData();
          expect(data.label, contains(l10n.signInToReply));
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(loginRequests, 1);
          expect(find.byType(CommentComposer), findsNothing);
          verifyNever(
            () => createComment(any(that: isA<CreateCommentParams>())),
          );

          // Traverse from the first focusable element using only Tab, then Enter.
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          final text = find.descendant(
            of: button,
            matching: find.text(l10n.signInToReply),
          );
          for (var step = 0; step < 12; step++) {
            if (Focus.of(tester.element(text)).hasPrimaryFocus) break;
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
          }
          expect(Focus.of(tester.element(text)).hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(loginRequests, 2);
          expect(tester.takeException(), isNull);

          appUserCubit.updateUser(_user());
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<CommentComposer>(find.byType(CommentComposer))
                .replyTo,
            isNull,
          );
          final loggedInReply = find.descendant(
            of: leaf,
            matching: find.widgetWithText(NoWaveLinkButton, l10n.actionReply),
          );
          await tester.ensureVisible(loggedInReply);
          await tester.pumpAndSettle();
          await tester.tap(loggedInReply);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<CommentComposer>(find.byType(CommentComposer))
                .replyTo
                ?.id,
            'child',
          );
          expect(loginRequests, 2);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
    testWidgets('guest reply is disabled without a login handler in $locale', (
      tester,
    ) async {
      when(() => getComments('my-slug')).thenAnswer(
        (_) async => right<Failure, CommentPage>(_page([_comment('root')])),
      );
      final bloc = buildBloc();
      addTearDown(bloc.close);
      await _pumpSection(
        tester,
        appUserCubit: appUserCubit,
        commentBloc: bloc,
        locale: locale,
      );
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(locale);
      final reply = find.widgetWithText(NoWaveLinkButton, l10n.signInToReply);
      expect(tester.widget<NoWaveLinkButton>(reply).onPressed, isNull);
      expect(find.byType(CommentComposer), findsNothing);
      verifyNever(() => createComment(any(that: isA<CreateCommentParams>())));
    });
  }

  testWidgets(
    'stale signed-in reply callback checks current identity before acting',
    (tester) async {
      appUserCubit.updateUser(_user());
      when(() => getComments('my-slug')).thenAnswer(
        (_) async => right<Failure, CommentPage>(_page([_comment('root')])),
      );
      var loginRequests = 0;
      final bloc = buildBloc();
      addTearDown(bloc.close);
      await _pumpSection(
        tester,
        appUserCubit: appUserCubit,
        commentBloc: bloc,
        onRequestLogin: () => loginRequests++,
      );
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(const Locale('zh'));
      final oldCallback = tester
          .widget<NoWaveLinkButton>(
            find.widgetWithText(NoWaveLinkButton, l10n.actionReply),
          )
          .onPressed!;
      appUserCubit.updateUser(null);
      oldCallback();
      await tester.pumpAndSettle();
      expect(loginRequests, 1);
      expect(find.byType(CommentComposer), findsNothing);
      appUserCubit.updateUser(_user());
      await tester.pumpAndSettle();
      expect(
        tester.widget<CommentComposer>(find.byType(CommentComposer)).replyTo,
        isNull,
      );
      verifyNever(() => createComment(any(that: isA<CreateCommentParams>())));
    },
  );

  testWidgets('the login prompt routes through onRequestLogin', (tester) async {
    when(
      () => getComments('my-slug'),
    ).thenAnswer((_) async => right<Failure, CommentPage>(_page(const [])));
    var requested = false;
    final bloc = buildBloc();
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AppUserCubit>.value(value: appUserCubit),
          BlocProvider<CommentBloc>.value(value: bloc),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,

          home: Scaffold(
            body: CommentsSection(
              slug: 'my-slug',
              onOpenAuthor: _ignoreAuthor,
              onRequestLogin: () => requested = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('去登录'));
    expect(requested, isTrue);
  });

  testWidgets('a signed-in reader can submit a comment', (tester) async {
    appUserCubit.updateUser(_user());
    when(
      () => getComments('my-slug'),
    ).thenAnswer((_) async => right<Failure, CommentPage>(_page(const [])));
    when(() => createComment(any(that: isA<CreateCommentParams>()))).thenAnswer(
      (_) async => right<Failure, Comment>(
        _comment('c9', authorId: 'viewer-1', content: '我来抢沙发'),
      ),
    );

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '我来抢沙发');
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();

    verify(
      () => createComment(any(that: isA<CreateCommentParams>())),
    ).called(1);
    // The composer cleared and the comment appeared in the tree.
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
    expect(find.text('我来抢沙发'), findsOneWidget);
  });

  testWidgets('reply mode shows the target and nests on submit', (
    tester,
  ) async {
    appUserCubit.updateUser(_user());
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(_page([_comment('c1')])),
    );
    when(() => createComment(any(that: isA<CreateCommentParams>()))).thenAnswer(
      (_) async => right<Failure, Comment>(
        _comment('c2', authorId: 'viewer-1', content: '回复内容', parentId: 'c1'),
      ),
    );

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    await tester.tap(find.text('回复'));
    await tester.pumpAndSettle();
    expect(find.textContaining('回复 @'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '回复内容');
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();

    final captured =
        verify(
              () => createComment(captureAny(that: isA<CreateCommentParams>())),
            ).captured.single
            as CreateCommentParams;
    expect(captured.parentCommentId, 'c1');
    expect(find.textContaining('回复 @'), findsNothing);
  });

  for (final locale in [const Locale('en'), const Locale('zh')]) {
    testWidgets(
      'depth rejection preserves draft and supports another parent in $locale',
      (tester) async {
        appUserCubit.updateUser(_user());
        when(() => getComments('my-slug')).thenAnswer(
          (_) async => right<Failure, CommentPage>(
            _page([
              _comment(
                'root',
                content: 'root comment',
                replies: [
                  _comment('deep', content: 'deep comment', parentId: 'root'),
                ],
              ),
            ]),
          ),
        );
        var sequence = 0;
        when(() => uuid.v4()).thenAnswer((_) => 'key-${sequence++}');
        final requests = <CreateCommentParams>[];
        when(
          () => createComment(any(that: isA<CreateCommentParams>())),
        ).thenAnswer((invocation) async {
          final params =
              invocation.positionalArguments.single as CreateCommentParams;
          requests.add(params);
          if (params.parentCommentId == 'deep') {
            return left<Failure, Comment>(
              Failure(
                'safe fallback',
                kind: FailureKind.validation,
                code: 'comments.depthExceeded',
                cause: StateError('private backend detail'),
              ),
            );
          }
          return right<Failure, Comment>(
            _comment(
              'new',
              authorId: 'viewer-1',
              content: params.content,
              parentId: params.parentCommentId,
            ),
          );
        });
        final bloc = buildBloc();
        addTearDown(bloc.close);
        await _pumpSection(
          tester,
          appUserCubit: appUserCubit,
          commentBloc: bloc,
          locale: locale,
        );
        await tester.pumpAndSettle();
        final l10n = lookupAppLocalizations(locale);
        final deep = find.byWidgetPredicate(
          (widget) => widget is CommentTile && widget.comment.id == 'deep',
        );
        final deepReply = find.descendant(
          of: deep,
          matching: find.widgetWithText(NoWaveLinkButton, l10n.actionReply),
        );
        await tester.ensureVisible(deepReply);
        await tester.pumpAndSettle();
        await tester.tap(deepReply);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(TextField));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'my preserved draft');
        final send = find.text(l10n.actionSend);
        await tester.ensureVisible(send);
        await tester.pumpAndSettle();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(find.text(l10n.errorCommentDepthExceeded), findsOneWidget);
        expect(find.textContaining('private backend detail'), findsNothing);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'my preserved draft',
        );
        expect(
          tester
              .widget<CommentComposer>(find.byType(CommentComposer))
              .replyTo
              ?.id,
          'deep',
        );
        expect(bloc.state.failure?.cause, isNull);
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(requests.map((request) => request.idempotencyKey), [
          'key-0',
          'key-0',
        ]);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'my preserved draft',
        );
        final rootReply = find
            .widgetWithText(NoWaveLinkButton, l10n.actionReply)
            .first;
        await tester.ensureVisible(rootReply);
        await tester.pumpAndSettle();
        await tester.tap(rootReply);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CommentComposer>(find.byType(CommentComposer))
              .replyTo
              ?.id,
          'root',
        );
        await tester.ensureVisible(send);
        await tester.pumpAndSettle();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(requests.map((request) => request.parentCommentId), [
          'deep',
          'deep',
          'root',
        ]);
        expect(requests.map((request) => request.idempotencyKey), [
          'key-0',
          'key-0',
          'key-1',
        ]);
        expect(
          requests.map((request) => request.content),
          everyElement('my preserved draft'),
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        expect(bloc.state.comments.single.replies.last.id, 'new');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a comment\'s actions keep a full target and one colour', (
    tester,
  ) async {
    appUserCubit.updateUser(_user());
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('own', authorId: 'viewer-1', content: 'own comment')]),
      ),
    );
    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    final reply = find.widgetWithText(NoWaveLinkButton, '回复');
    expect(reply, findsOneWidget);

    // A comment's action is a target first: the word is two glyphs in
    // Chinese, and the finger needs 48pt of it.
    final style = tester
        .widget<TextButton>(
          find.descendant(of: reply, matching: find.byType(TextButton)),
        )
        .style!;
    expect(
      style.minimumSize!.resolve(const <WidgetState>{})!.width,
      moreOrLessEquals(NoWaveSizes.tapTarget),
    );
    // The words of a row of actions share one edge.
    expect(style.alignment, AlignmentDirectional.centerStart);

    // The glyph sits next to its word and wears its colour: a muted
    // action must not carry a bright mark.
    final glyph = find.descendant(
      of: reply,
      matching: find.byIcon(Icons.reply),
    );
    final word = tester.getRect(find.text('回复'));
    expect(
      tester.getRect(glyph).right,
      moreOrLessEquals(word.left - NoWaveSpacing.xs, epsilon: 0.5),
    );
    final scheme = Theme.of(tester.element(find.text('回复'))).colorScheme;
    final iconTheme = IconTheme.of(tester.element(glyph));
    expect(iconTheme.color, scheme.onSurface);
  });

  testWidgets('a comment\'s actions fit 320dp at twice the text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    appUserCubit.updateUser(_user());
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([
          _comment(
            'own',
            authorId: 'viewer-1',
            content: 'own comment',
            // A body the server marked as plain text is the only kind the
            // editor will open, so the edit action is there to be laid out.
            isPlainText: true,
          ),
        ]),
      ),
    );
    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(
      tester,
      appUserCubit: appUserCubit,
      commentBloc: bloc,
      textScale: 2,
    );
    await tester.pumpAndSettle();

    // Three 48pt targets on the narrowest phone, with the words at twice
    // their size: the row wraps instead of running off the page.
    expect(find.text('回复'), findsOneWidget);
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting an own comment asks for confirmation first', (
    tester,
  ) async {
    appUserCubit.updateUser(_user());
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('c1', authorId: 'viewer-1', content: '我自己说的')]),
      ),
    );
    when(
      () => deleteComment('c1', sessionFence: any(named: 'sessionFence')),
    ).thenAnswer((_) async => right<Failure, void>(null));

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    // Only the author's own comment shows the delete action.
    expect(find.text('删除'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除评论'), findsOneWidget);
    verifyNever(
      () => deleteComment(any(), sessionFence: any(named: 'sessionFence')),
    );

    // The confirmation's own button, not the tile's link: the dialog asks
    // the question and its confirm wears the shared button.
    await tester.tap(find.widgetWithText(NoWaveButton, '删除').last);
    await tester.pumpAndSettle();

    verify(
      () => deleteComment('c1', sessionFence: any(named: 'sessionFence')),
    ).called(1);
    expect(find.text('我自己说的'), findsNothing);
  });

  testWidgets('cancelling delete keeps the comment', (tester) async {
    appUserCubit.updateUser(_user());
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([_comment('own', authorId: 'viewer-1', content: 'own comment')]),
      ),
    );
    final bloc = buildBloc();
    addTearDown(bloc.close);
    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('own comment'), findsOneWidget);
    verifyNever(
      () => deleteComment(any(), sessionFence: any(named: 'sessionFence')),
    );
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    'sign out',
    'different account',
    'same account refreshed',
    'switch away and back',
  ]) {
    testWidgets('delete confirmation is invalidated by $scenario', (
      tester,
    ) async {
      appUserCubit.updateUser(_user());
      when(() => getComments('my-slug')).thenAnswer(
        (_) async => right<Failure, CommentPage>(
          _page([
            _comment('own', authorId: 'viewer-1', content: 'own comment'),
          ]),
        ),
      );
      when(
        () => deleteComment('own', sessionFence: any(named: 'sessionFence')),
      ).thenAnswer((_) async => right<Failure, void>(null));
      final bloc = buildBloc();
      addTearDown(bloc.close);
      await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除评论'), findsOneWidget);
      final other = User(
        id: 'viewer-2',
        email: 'other@example.invalid',
        name: 'Other',
        updatedAt: DateTime.utc(2024),
      );
      switch (scenario) {
        case 'sign out':
          appUserCubit.updateUser(null);
        case 'different account':
          appUserCubit.updateUser(other);
        case 'same account refreshed':
          appUserCubit.updateUser(_user());
        case 'switch away and back':
          appUserCubit.updateUser(other);
          appUserCubit.updateUser(_user());
      }
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoWaveButton, '删除').last);
      await tester.pumpAndSettle();
      verifyNever(
        () => deleteComment(any(), sessionFence: any(named: 'sessionFence')),
      );
      expect(find.text('own comment'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // A fresh confirmation by the owner remains effective.
      appUserCubit.updateUser(_user());
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoWaveButton, '删除').last);
      await tester.pumpAndSettle();
      verify(
        () => deleteComment('own', sessionFence: any(named: 'sessionFence')),
      ).called(1);
      expect(find.text('own comment'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'a stale delete callback cannot open a confirmation after identity changes',
    (tester) async {
      appUserCubit.updateUser(_user());
      when(() => getComments('my-slug')).thenAnswer(
        (_) async => right<Failure, CommentPage>(
          _page([_comment('own', authorId: 'viewer-1')]),
        ),
      );
      final bloc = buildBloc();
      addTearDown(bloc.close);
      await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
      await tester.pumpAndSettle();
      final old = tester
          .widget<NoWaveLinkButton>(find.widgetWithText(NoWaveLinkButton, '删除'))
          .onPressed!;
      appUserCubit.updateUser(_user());
      old();
      await tester.pumpAndSettle();
      expect(find.text('删除评论'), findsNothing);
      verifyNever(
        () => deleteComment(any(), sessionFence: any(named: 'sessionFence')),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a confirmed delete cannot dispatch after its row is unmounted', (
    tester,
  ) async {
    appUserCubit.updateUser(_user());
    final bloc = buildBloc();
    addTearDown(bloc.close);
    final confirmation = Completer<bool>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AppUserCubit>.value(value: appUserCubit),
          BlocProvider<CommentBloc>.value(value: bloc),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: CommentTile(
              comment: _comment('own', authorId: 'viewer-1'),
              depth: 0,
              onReply: (_) {},
              replyRequiresLogin: false,
              onOpenAuthor: _ignoreAuthor,
              confirmDelete: () => confirmation.future,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    confirmation.complete(true);
    await tester.pumpAndSettle();
    verifyNever(
      () => deleteComment(any(), sessionFence: any(named: 'sessionFence')),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a confirmed delete cannot dispatch to a closed bloc', (
    tester,
  ) async {
    appUserCubit.updateUser(_user());
    var closed = false;
    final bloc = MockCommentBloc();
    when(() => bloc.state).thenReturn(const CommentState());
    when(
      () => bloc.stream,
    ).thenAnswer((_) => const Stream<CommentState>.empty());
    when(() => bloc.isClosed).thenAnswer((_) => closed);
    when(
      () => bloc.captureFence(),
    ).thenReturn(const NowaveSessionFence(userId: 'viewer-1', generation: 1));
    final confirmation = Completer<bool>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AppUserCubit>.value(value: appUserCubit),
          BlocProvider<CommentBloc>.value(value: bloc),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: CommentTile(
              comment: _comment('own', authorId: 'viewer-1'),
              depth: 0,
              onReply: (_) {},
              replyRequiresLogin: false,
              onOpenAuthor: _ignoreAuthor,
              confirmDelete: () => confirmation.future,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pump();
    closed = true;
    confirmation.complete(true);
    await tester.pumpAndSettle();
    expect(bloc.isClosed, isTrue);
    verifyNever(() => bloc.add(any()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed load offers a retry', (tester) async {
    when(
      () => getComments('my-slug'),
    ).thenAnswer((_) async => left<Failure, CommentPage>(Failure('评论加载失败')));

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(tester, appUserCubit: appUserCubit, commentBloc: bloc);
    await tester.pumpAndSettle();

    expect(find.text('评论加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('an English reader sees localized comment copy, not Chinese', (
    tester,
  ) async {
    when(
      () => getComments('my-slug'),
    ).thenAnswer((_) async => left<Failure, CommentPage>(Failure('评论加载失败')));

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(
      tester,
      appUserCubit: appUserCubit,
      commentBloc: bloc,
      locale: const Locale('en'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Comments'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('评论加载失败'), findsNothing, reason: '英文界面不能回落到中文兜底文案');
  });

  testWidgets('the empty state is localized in English too', (tester) async {
    when(
      () => getComments('my-slug'),
    ).thenAnswer((_) async => right<Failure, CommentPage>(_page(const [])));

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(
      tester,
      appUserCubit: appUserCubit,
      commentBloc: bloc,
      locale: const Locale('en'),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('No comments yet — be the first to speak'),
      findsOneWidget,
    );
    expect(find.text('评论'), findsNothing);
  });

  testWidgets('a thread survives 2x text on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    when(() => getComments('my-slug')).thenAnswer(
      (_) async => right<Failure, CommentPage>(
        _page([
          _comment(
            'c1',
            replies: [_comment('c2', content: '同感', parentId: 'c1')],
          ),
        ]),
      ),
    );

    final bloc = buildBloc();
    addTearDown(bloc.close);

    await _pumpSection(
      tester,
      appUserCubit: appUserCubit,
      commentBloc: bloc,
      textScale: 2,
    );
    await tester.pumpAndSettle();

    expect(find.text('写得真好'), findsOneWidget);
    expect(find.text('同感'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final locale in [const Locale('en'), const Locale('zh')]) {
    testWidgets(
      'deep and legacy replies remain usable at 320dp and 2x in $locale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        appUserCubit.updateUser(_user());

        // Depth 12 also exercises threads created before the current write cap.
        var thread = _comment(
          'c12',
          authorId: 'viewer-1',
          content: 'deepest body',
          parentId: 'c11',
        );
        for (var depth = 11; depth >= 0; depth--) {
          thread = _comment(
            'c$depth',
            content: 'body $depth',
            parentId: depth == 0 ? null : 'c${depth - 1}',
            replies: [thread],
          );
        }
        when(
          () => getComments('my-slug'),
        ).thenAnswer((_) async => right<Failure, CommentPage>(_page([thread])));
        when(
          () => deleteComment('c12', sessionFence: any(named: 'sessionFence')),
        ).thenAnswer((_) async => right<Failure, void>(null));
        final bloc = buildBloc();
        addTearDown(bloc.close);
        await _pumpSection(
          tester,
          appUserCubit: appUserCubit,
          commentBloc: bloc,
          locale: locale,
          textScale: 2,
          horizontalPadding: 16,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(CommentTile), findsNWidgets(13));
        expect(find.text('deepest body'), findsOneWidget);
        final leaf = find.byWidgetPredicate(
          (widget) => widget is CommentTile && widget.comment.id == 'c12',
        );
        expect(tester.getSize(leaf).width, greaterThan(150));
        final l10n = lookupAppLocalizations(locale);
        final reply = find.descendant(
          of: leaf,
          matching: find.widgetWithText(NoWaveLinkButton, l10n.actionReply),
        );
        await tester.ensureVisible(reply);
        await tester.pumpAndSettle();
        expect(reply.hitTestable(), findsOneWidget);
        await tester.tap(reply);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CommentComposer>(find.byType(CommentComposer))
              .replyTo
              ?.id,
          'c12',
        );
        expect(tester.takeException(), isNull);

        final delete = find.descendant(
          of: leaf,
          matching: find.widgetWithText(NoWaveLinkButton, l10n.actionDelete),
        );
        await tester.ensureVisible(delete);
        await tester.pumpAndSettle();
        expect(delete.hitTestable(), findsOneWidget);
        await tester.tap(delete);
        await tester.pumpAndSettle();
        verifyNever(
          () => deleteComment(any(), sessionFence: any(named: 'sessionFence')),
        );
        expect(find.text(l10n.commentDeleteTitle), findsOneWidget);
        await tester.tap(
          find.widgetWithText(NoWaveButton, l10n.actionDelete).last,
        );
        await tester.pumpAndSettle();
        verify(
          () => deleteComment('c12', sessionFence: any(named: 'sessionFence')),
        ).called(1);
        expect(find.text('deepest body'), findsNothing);
        expect(find.byType(CommentTile), findsNWidgets(12));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
