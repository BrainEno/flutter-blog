import 'dart:io';

import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/network/offline_connection_checker.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/app_modules.dart';
import 'package:belog/di/dependency_context.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/blog/data/datasources/blog_remote_data_source.dart';
import 'package:belog/features/blog/data/sources/article_source_manager.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/repositories/publish_queue_store.dart';
import 'package:belog/features/blog/presentation/blocs/local_editor/local_editor_cubit.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:belog/features/blog/presentation/blocs/source_hub/source_hub_cubit.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

/// A boot with no `API_BASE_URL` is a complete app for writing.
///
/// This is the test that makes the P0 startup claim checkable: register every
/// module the way `initDependencies` does for a local-only boot, then resolve
/// exactly what the local screens need. If a module ever starts asking for a
/// no-wave member during registration, or the local screens ever start needing
/// one, this fails here instead of at a user who has no backend.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late Directory documents;
  late GetIt locator;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    documents = Directory.systemTemp.createTempSync('di_local_only_test');
    locator = GetIt.asNewInstance();
    const connectivity = OfflineConnectionChecker();
    locator.registerSingleton<ConnectionChecker>(connectivity);
    registerAppModules(
      locator,
      DependencyContext.localOnly(
        database: database,
        documentsDirectory: documents,
        connectionChecker: connectivity,
      ),
    );
  });

  tearDown(() async {
    await locator.reset();
    await database.close();
    documents.deleteSync(recursive: true);
  });

  test('registering every module without a backend does not throw', () {
    // `setUp` already registered them; reaching here means none of them
    // touched a no-wave member while registering.
    expect(locator.isRegistered<ArticleSourceManager>(), isTrue);
    expect(locator.isRegistered<LocalLibraryCubit>(), isTrue);
    expect(locator.isRegistered<LocalEditorCubit>(), isTrue);
  });

  test('the local library and editor resolve and work', () async {
    final library = locator<LocalLibraryCubit>();
    addTearDown(library.close);
    await library.load();
    expect(library.state.isEmpty, isTrue);

    final editor = locator<LocalEditorCubit>();
    addTearDown(editor.close);
    await editor.open(null);
    editor.titleChanged('离线写的');
    editor.bodyChanged('没有后端也能保存');
    final saved = await editor.save();
    expect(saved, isNotNull);

    await library.load();
    expect(library.state.articles.map((a) => a.title), ['离线写的']);
  });

  test('the hub offers the device and Notion, not no-wave', () async {
    final manager = locator<ArticleSourceManager>();
    // `available` is the fixed display order: the device first, then the two
    // remotes this build can construct. no-wave is the one that cannot exist
    // without an origin, so it is the one absent.
    expect(manager.available, [ArticleSourceId.local, ArticleSourceId.notion]);
    expect(manager.has(ArticleSourceId.nowave), isFalse);
    expect(manager.activeId, ArticleSourceId.local);

    final hub = locator<SourceHubCubit>();
    addTearDown(hub.close);
    await hub.load();
    expect(hub.state.activeSourceId, ArticleSourceId.local);
    expect(hub.state.failure, isNull);
    expect(
      hub.state.statuses.map((status) => status.source),
      [ArticleSourceId.local, ArticleSourceId.notion],
    );
  });

  test('no no-wave type is registered in a local-only boot', () {
    // The list is the point: a screen that asks for one of these in local-only
    // mode is asking for something that cannot exist, and it should be a
    // registration bug rather than a runtime null. Each probe is the real
    // generic lookup, so the compiler checks the type name.
    final absent = <String, bool>{
      'NowaveApiClient': locator.isRegistered<NowaveApiClient>(),
      'NowaveSessionManager': locator.isRegistered<NowaveSessionManager>(),
      'AuthBloc': locator.isRegistered<AuthBloc>(),
      'BlogRepository': locator.isRegistered<BlogRepository>(),
      'BlogRemoteDataSource': locator.isRegistered<BlogRemoteDataSource>(),
      'PublishQueueStore': locator.isRegistered<PublishQueueStore>(),
    };
    final present = [
      for (final entry in absent.entries)
        if (entry.value) entry.key,
    ];
    expect(
      present,
      isEmpty,
      reason: 'these no-wave types were registered without a backend',
    );
  });

  test('the Notion source is registered, with no backend', () {
    // Notion's credential is the author's own integration token, not a no-wave
    // account, so the hub offers it in every boot shape; the client is built
    // per token when the author connects a workspace.
    final manager = locator<ArticleSourceManager>();
    expect(manager.has(ArticleSourceId.notion), isTrue);
    expect(
      manager.capabilitiesOf(ArticleSourceId.notion).requiresSignIn,
      isFalse,
    );
    expect(
      manager.capabilitiesOf(ArticleSourceId.local).requiresSignIn,
      isFalse,
    );
  });

  test('a no-wave member throws a named error instead of a null', () {
    final context = DependencyContext.localOnly(
      database: database,
      documentsDirectory: documents,
      connectionChecker: const OfflineConnectionChecker(),
    );
    expect(
      () => context.apiClient,
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('local-only boot'),
        ),
      ),
    );
    expect(() => context.sessionManager, throwsA(isA<StateError>()));
    expect(() => context.apiBaseUrl, throwsA(isA<StateError>()));
    expect(context.isNowaveEnabled, isFalse);
  });
}
