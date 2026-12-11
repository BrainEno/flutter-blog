import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/features/blog/data/models/blog_model.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/pages/blog_viewer_page.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'router_test.dart' show Harness, sampleUser;

/// Who a read belongs to when nobody is signed in.
///
/// The reading history is device-local, but every row still belongs to
/// someone: the account that was signed in, or the device itself. A guest
/// has no account, so a guest's read belongs to the device - and the source
/// decides whether the device keeps one at all.
class _History implements ReadingHistoryStore {
  final recorded = <ReadingAudience>[];

  @override
  Future<void> record({
    required ReadingAudience audience,
    required Blog blog,
  }) async {
    recorded.add(audience);
  }

  @override
  Future<List<ReadingHistoryEntry>> list({
    required ReadingAudience audience,
    int limit = 200,
  }) async => const [];

  @override
  Future<void> saveProgress({
    required ReadingAudience audience,
    required String blogId,
    required double progress,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {}

  @override
  Future<double?> progressOf({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async => null;

  @override
  Future<void> remove({
    required ReadingAudience audience,
    required String blogId,
    ContentSourceId source = ContentSourceId.nowave,
  }) async {}

  @override
  Future<void> clear({required ReadingAudience audience}) async {}
}

const _paragraph =
    '夜里的城市像一张没有写完的稿纸。路灯一盏一盏亮起来，把街道切成整齐的段落，'
    '而我们只是其中被反复修改的句子。';

BlogModel _article() => BlogModel(
  id: 'piece',
  title: '没有写完的稿纸',
  content: [for (var i = 0; i < 12; i++) _paragraph].join('\n\n'),
  posterId: 'user',
  imageUrl: '',
  tags: const ['散文'],
  updatedAt: DateTime.utc(2026, 11),
);

void main() {
  setUp(() => GetIt.instance.reset());

  /// Opens the reader against [source], signed in or not.
  Future<_History> openReader(
    WidgetTester tester, {
    required ContentSource source,
    required bool signedIn,
  }) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    final target = switch (source.id) {
      ContentSourceId.notion => ContentSourceTarget.notion('ds-1'),
      _ => ContentSourceTarget.nowave(Uri.parse('https://api.example.com')),
    };
    GetIt.instance.registerSingleton<ContentSourceRegistry>(
      ContentSourceRegistry(sources: [source], activeTarget: target),
    );
    final history = _History();
    GetIt.instance.registerSingleton<ReadingHistoryStore>(history);
    harness.buildRouter(initialLocation: '/view/piece');
    when(
      () => harness.remote.getBlogById(any()),
    ).thenAnswer((_) async => _article());
    when(
      () => harness.remote.isBlogLikedByUser(any(), any()),
    ).thenAnswer((_) async => false);
    if (signedIn) harness.appUserCubit.updateUser(sampleUser());
    await harness.pump(tester);
    await tester.pumpAndSettle();
    expect(find.byType(BlogViewerPage), findsOneWidget);
    return history;
  }

  testWidgets('a source with no account keeps the read under the device', (
    tester,
  ) async {
    final history = await openReader(
      tester,
      source: notionContentSource(dataSourceId: 'ds-1'),
      signedIn: false,
    );

    expect(history.recorded, [ReadingAudience.device]);
  });

  testWidgets('a guest of the backend keeps the read under the device', (
    tester,
  ) async {
    final history = await openReader(
      tester,
      source: nowaveContentSource(
        apiOrigin: Uri.parse('https://api.example.com'),
      ),
      signedIn: false,
    );

    // The backend has an account, but the reader is not signed in to it, so
    // the row has no account to belong to: it is the device's.
    expect(history.recorded, [ReadingAudience.device]);
  });

  testWidgets('a signed-in reader keeps the read under the account', (
    tester,
  ) async {
    final history = await openReader(
      tester,
      source: nowaveContentSource(
        apiOrigin: Uri.parse('https://api.example.com'),
      ),
      signedIn: true,
    );

    expect(history.recorded, [ReadingAudience.account(sampleUser().id)]);
  });
}
