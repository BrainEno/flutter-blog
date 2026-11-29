import 'dart:io';

import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/l10n/content_locale.dart';
import 'package:belog/core/l10n/locale_bloc.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/nowave/nowave_session.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/core/theme/theme_bloc.dart';
import 'package:belog/di/core_module.dart';
import 'package:belog/di/local_library_module.dart';
import 'package:belog/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:belog/features/blog/data/datasources/blog_local_data_source.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/repositories/local_article_repository.dart';
import 'package:belog/features/blog/presentation/blocs/local_library/local_library_cubit.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import '../../support/either_peek.dart';

/// What a build with no configured backend actually contains.
///
/// The claim under test is the security-shaped one: local writing is not a
/// degraded no-wave mode with the network hidden, it is a container in which
/// there is no session to refresh, no client to call and no account whose
/// absence could lock anybody out. Registering less is what makes that true,
/// so this asserts on the registrations themselves.
void main() {
  late GetIt locator;
  late Directory dir;
  late AppDatabase database;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('belog-local-only-');
    database = AppDatabase(
      NativeDatabase(File('${dir.path}/container.sqlite')),
    );
    locator = GetIt.asNewInstance();
    registerDeviceLocalState(locator, database);
    registerLocalLibraryStorage(locator, database);
  });

  tearDown(() async {
    await locator.reset();
    await database.close();
    await dir.delete(recursive: true);
  });

  test('the root can be built: theme, language and identity are there', () {
    expect(locator.isRegistered<ThemeBloc>(), isTrue);
    expect(locator.isRegistered<LocaleBloc>(), isTrue);
    expect(locator.isRegistered<ContentLocale>(), isTrue);
    expect(locator.isRegistered<AppUserCubit>(), isTrue);
  });

  test('nothing that could reach the network or an account is registered', () {
    // Not "registered but idle": absent. A local-only container cannot send a
    // request, refresh a token, or be logged out, because none of those
    // collaborators exist.
    expect(locator.isRegistered<NowaveApiClient>(), isFalse);
    expect(locator.isRegistered<NowaveSessionManager>(), isFalse);
    expect(locator.isRegistered<ConnectionChecker>(), isFalse);
    expect(locator.isRegistered<AuthBloc>(), isFalse);
    expect(locator.isRegistered<BlogRepository>(), isFalse);
    expect(locator.isRegistered<BlogLocalDataSource>(), isFalse);
  });

  test('the local library works end to end in this container', () async {
    final repository = locator<LocalArticleRepository>();
    final created = await repository
        .save(
          const LocalArticleEdit(
            title: '离线写的',
            content: '没有 token 也一样保存。',
            tags: ['随笔'],
          ),
        )
        .value;
    expect(created, isNotNull);

    final cubit = LocalLibraryCubit(repository);
    addTearDown(cubit.close);
    await cubit.load();

    expect(cubit.state.articles.map((a) => a.title), ['离线写的']);
    expect(cubit.state.status, LocalLibraryStatus.ready);

    // An unauthenticated app-wide identity is the normal state here, not an
    // error the library has to work around.
    expect(locator<AppUserCubit>().state, isA<AppUserInitial>());
  });

  test(
    'deleting through the repository the list is showing empties it',
    () async {
      final repository = locator<LocalArticleRepository>();
      final created = (await repository.save(
        const LocalArticleEdit(title: '待删', content: '正文'),
      )).value!;

      final cubit = LocalLibraryCubit(repository);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.articles, hasLength(1));

      expect(await cubit.remove(created.id), isTrue);
      expect(cubit.state.articles, isEmpty);
    },
  );
}
