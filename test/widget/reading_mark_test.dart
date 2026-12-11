import 'package:belog/core/common/identity/device_identity.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/viewer/reading_marks.dart';
import 'package:belog/features/blog/presentation/widgets/blog_card.dart';
import 'package:belog/features/blog/presentation/widgets/blog_grid_item.dart';
import 'package:belog/features/blog/presentation/widgets/reading_mark.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'no_wave_design_test.dart' show article, testApp;

/// The account audiences these tests file their rows under.
final _ann = ReadingAudience.account('ann');

/// One article's identity, as the store files it: the source and the id, so
/// a device article and a remote article with the same id are two rows.
ArticleRef _ref(String id, [ContentSourceId source = ContentSourceId.nowave]) =>
    ArticleRef(source: source, id: id);

/// One reader's history in memory.
///
/// Keyed by the audience key, then by the article's identity: the account's
/// rows and the device's rows never share a map, so signing out does not
/// resurface the account's rows under the device audience.
class _History implements ReadingHistoryStore {
  _History(this.progress);

  final Map<String, Map<ArticleRef, double?>> progress;

  @override
  Future<void> record({
    required ReadingAudience audience,
    required Blog blog,
  }) async {
    progress
        .putIfAbsent(audience.key, () => {})
        .putIfAbsent(blog.ref, () => null);
  }

  @override
  Future<List<ReadingHistoryEntry>> list({
    required ReadingAudience audience,
    int limit = 200,
  }) async =>
      [
        for (final MapEntry(:key, :value)
            in (progress[audience.key] ?? {}).entries)
          ReadingHistoryEntry(
            source: key.source,
            blogId: key.id,
            title: key.id,
            posterName: '',
            imageUrl: '',
            readAt: DateTime.utc(2025),
            progress: value,
          ),
      ];

  @override
  Future<void> saveProgress({
    required ReadingAudience audience,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    final entries = this.progress[audience.key];
    if (entries != null) entries[_ref(blogId, source)] = progress;
  }

  @override
  Future<double?> progressOf({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async =>
      this.progress[audience.key]?[_ref(blogId, source)];

  @override
  Future<void> remove({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {
    progress[audience.key]?.remove(_ref(blogId, source));
  }

  @override
  Future<void> clear({required ReadingAudience audience}) async =>
      progress.remove(audience.key);
}

void main() {
  late DeviceIdentity identity;
  late ReadingMarks marks;

  /// A signed-in reader who got 42% into "an-article"; the marks registered
  /// the way the app registers them.
  Future<void> signIn(WidgetTester tester) async {
    identity = DeviceIdentity()..publish('ann');
    marks = ReadingMarks(
      _History({'ann': {_ref('an-article'): 0.42}}),
      identity: identity,
      // The backend, which keeps a history for the account that is signed in.
      sources: ContentSourceRegistry.forLaunch(
        apiOrigin: Uri.parse('https://api.example.com'),
      ),
    );
    GetIt.instance.registerSingleton<ReadingMarks>(marks);
    addTearDown(() async {
      await GetIt.instance.reset();
      marks.dispose();
      identity.dispose();
    });
    await tester.pump();
  }

  testWidgets('a row says how far the reader got, and follows them', (
    tester,
  ) async {
    await signIn(tester);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: ListView(
            children: [
              BlogCard(blog: article(), onTap: () {}),
              BlogCard(
                blog: article(id: 'unread'),
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('reading-mark-an-article')),
      findsOneWidget,
    );
    expect(find.text('42% read'), findsOneWidget);
    // An article never opened says nothing.
    expect(find.byKey(const ValueKey('reading-mark-unread')), findsNothing);

    // Reading on (the reader saves through the same history) updates the
    // list underneath without a reload.
    await marks.saveProgress(
      audience: _ann,
      blogId: 'an-article',
      progress: 0.97,
    );
    await tester.pump();
    expect(find.text('42% read'), findsNothing);
    expect(find.text('Finished'), findsOneWidget);

    // Signing out takes the marks with the account.
    // (The account change arrives through the cubit's stream, a microtask
    // or two after it is emitted.)
    identity.publish(null);
    await tester.pumpAndSettle();
    expect(find.text('Finished'), findsNothing);
  });

  testWidgets('a grid tile keeps the mark on its date line', (tester) async {
    await signIn(tester);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Builder(
            builder: (context) => GridView(
              gridDelegate: blogGridDelegate(context),
              children: [BlogGridItem(blog: article(), onTap: () {})],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining(' · 42% read'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without registered marks a row has no mark', (tester) async {
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: BlogCard(blog: article(), onTap: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('reading-mark-an-article')), findsNothing);
  });

  test('the words for each stage, in both languages', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    const english = Locale('en');
    expect(readingMarkLabel(en, english, null), isNull);
    expect(readingMarkLabel(en, english, 0.01), isNull);
    expect(readingMarkLabel(en, english, 0.42), '42% read');
    expect(readingMarkLabel(en, english, 0.99), 'Finished');
    expect(readingMarkLabel(zh, const Locale('zh'), 0.99), zh.historyFinished);
  });
}
