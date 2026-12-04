import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/di/local_only_modules.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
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
      // container (see `core_module`); `app_router` resolves it without a
      // fallback, which is only safe because local-only launches build the
      // separate router in `local_only_router.dart` and never reach that route.
      expect(locator.isRegistered<NowaveSessionIdentity>(), isFalse);
      expect(locator.isRegistered<AuthBloc>(), isFalse);
    },
  );
}
