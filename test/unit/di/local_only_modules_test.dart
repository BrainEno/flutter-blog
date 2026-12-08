import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/pending_buffer_writer.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/local_only_modules.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/blog/domain/repositories/reading_history_store.dart';
import 'package:belog/features/blog/presentation/viewer/reader_text_size_controller.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

void main() {
  late AppDatabase database;
  late GetIt locator;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    locator = GetIt.asNewInstance();
  });

  tearDown(() async {
    await locator.reset();
    await database.close();
  });

  test(
    'the local-only container has the Local library and no no-wave wiring',
    () {
      // The registry, like the composition root registers it: it owns the
      // namespace the device's own rows are filed under.
      locator.registerSingleton<ContentSourceRegistry>(
        ContentSourceRegistry.localOnlyLaunch,
      );
      registerLocalOnlyModules(
        locator,
        database,
        ContentSourceRegistry.localOnlyLaunch,
      );

      expect(locator.isRegistered<LocalArticleRepository>(), isTrue);
      expect(locator<LocalArticleRepository>(), isNotNull);

      // Exporting and importing are Local-only capabilities: one writes a file
      // and opens the system sheet, the other reads a file back. If the offline
      // container lacked either, the one thing a signed-out author can do with
      // their library would be missing - and the round trip is the point.
      expect(locator.isRegistered<LocalArticleExporter>(), isTrue);
      expect(locator<LocalArticleExporter>(), isNotNull);
      expect(locator.isRegistered<LocalArticleImporter>(), isTrue);
      expect(locator<LocalArticleImporter>(), isNotNull);

      // The Local source cannot reach no-wave: the client, the session and the
      // auth bloc are simply not in this container.
      expect(locator.isRegistered<NowaveApiClient>(), isFalse);
      expect(locator.isRegistered<NowaveSessionManager>(), isFalse);
      // The identity interface a page-scoped bloc is handed in the no-wave
      // container (see `remote_core_module`); `app_router` resolves it without
      // a fallback, which is only safe because local-only launches build the
      // separate router in `local_only_router.dart` and never reach that route.
      expect(locator.isRegistered<NowaveSessionIdentity>(), isFalse);
      expect(locator.isRegistered<AuthBloc>(), isFalse);
    },
  );

  test('the local-only container has the device half of the app', () {
    // The device half belongs to the device and not to an origin, so an
    // offline launch has it too (ADR 0012): the reader's own choices and the
    // registry of unsaved buffers are the same before and after a backend
    // switch, and an offline launch has no switch.
    locator.registerSingleton<ContentSourceRegistry>(
      ContentSourceRegistry.localOnlyLaunch,
    );
    registerLocalOnlyModules(
      locator,
      database,
      ContentSourceRegistry.localOnlyLaunch,
    );

    expect(locator.isRegistered<ReaderTextSizeController>(), isTrue);
    expect(locator.isRegistered<PendingBufferWriters>(), isTrue);
    // The reading history is the device's too: it is filed per account, and
    // an offline launch has no account - so it is present and empty rather
    // than absent.
    expect(locator.isRegistered<ReadingHistoryStore>(), isTrue);
  });
}
