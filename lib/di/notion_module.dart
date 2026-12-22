import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/di/device_identity_bridge.dart';
import 'package:belog/di/safe_dispose.dart';
import 'package:belog/features/blog/data/repositories/notion_blog_repository.dart';
import 'package:belog/features/blog/data/notion/notion_article_writer_impl.dart';
import 'package:belog/features/blog/data/notion/notion_block_mapper_impl.dart';
import 'package:belog/features/blog/data/notion/notion_write_repository_impl.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/domain/repositories/notion_block_mapper.dart';
import 'package:belog/features/blog/domain/repositories/notion_write_repository.dart';
import 'package:belog/features/blog/domain/repositories/blog_repository.dart';
import 'package:belog/features/blog/domain/usecases/get_all_blogs.dart';
import 'package:belog/features/blog/domain/usecases/get_blog_by_id.dart';
import 'package:belog/features/blog/domain/usecases/search_blogs.dart';
import 'package:belog/features/blog/domain/views/article_view_recorder.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:belog/features/blog/presentation/bloc/blog_search/blog_search_bloc.dart';
import 'package:get_it/get_it.dart';

/// What the Notion source's own scope needs.
///
/// The Notion scope is not the no-wave scope with different values: it is a
/// separate container for a separate server, with its own client and its own
/// credential. The context carries the two things the registrations below
/// need and nothing else - the transport, and the table the transport reads.
class NotionScopeContext {
  const NotionScopeContext({
    required this.client,
    required this.dataSourceId,
    this.properties = const NotionPropertyMap(),
  });

  /// The client every Notion request goes through.
  ///
  /// It reads the token from the platform's secure storage at the moment a
  /// request is made, so a token that is revoked on this device takes effect
  /// on the next call rather than on the next launch.
  final NotionClient client;

  /// The data source the pages are read from.
  ///
  /// The identity of the source, and the reason two workspaces cannot read
  /// each other's rows.
  final String dataSourceId;

  /// Which column carries which article field, as this device was told.
  ///
  /// Passed in rather than read here: opening a scope is synchronous by
  /// contract (see `openNotionScope`), and this lives in the database. The
  /// caller that already awaits a credential read awaits this one too.
  final NotionPropertyMap properties;
}

/// Registers the Notion source's own registrations.
///
/// The registrations here **shadow** the no-wave ones while this scope is
/// open, and the no-wave ones come back when it is closed. That is the
/// whole mechanism: GetIt resolves a type from the innermost scope outwards,
/// so the source the reader pointed the app at is the one whose
/// registrations win - and the other source's registrations are still there,
/// untouched, underneath.
///
/// The reading half is what the app asks the container for today. The
/// Notion repository answers `source.unsupported` for everything the no-wave
/// backend can do and Notion cannot (publishing, liking, commenting), so the
/// usecases that wrap it need no Notion-specific versions: they ask the
/// repository and get the answer the capability declaration already promised.
///
/// The writer is registered too, and that is not the same as every article being
/// writable. `NotionArticleWriter` is what the reader's write-back button asks the
/// container for, and only while this scope is open: outside it the type is not
/// registered at all, so the entry point says the workspace is not connected rather
/// than reaching past the source that owns the credential. Whether one article can
/// be written is decided again after that, by the copy's provenance record and by
/// the table's own columns. It is registered because it belongs to the scope: it borrows
/// the scope's client and its credential, and a second owner of either would
/// be a second place for a token to outlive the workspace.
void registerNotionModule(GetIt locator, NotionScopeContext context) {
  // When no no-wave backend is configured, there is no remote scope underneath
  // providing AppUserCubit. Register an accountless cubit in this scope so the
  // shared feed/reader/profile shell works cleanly with Notion alone.
  if (!locator.isRegistered<AppUserCubit>()) {
    locator.registerLazySingleton(
      () => AppUserCubit(
        listener: locator.isRegistered<DeviceIdentityBridge>()
            ? locator<DeviceIdentityBridge>()
            : null,
      ),
      dispose: (cubit) =>
          disposeSafely('the workspace user cubit', cubit.close),
    );
  }
  locator
    // The repository the app reads from while this scope is open. A factory,
    // like the no-wave one: the repository is a thin wrapper and holds no
    // state of its own.
    //
    // The transport itself is not registered here: the *scope* owns it. The
    // client is made before the scope is opened and released when the scope
    // is dropped, so its connections never outlive the source the app is
    // reading - and a second registration of it would be a second owner.
    // Writing one row of this table back. Same client, same credential. Reached from
    // two places now: the reader's bar (a page read out of the workspace) and the local
    // editor (a copy made from one), each behind its own entry point in
    // `notion_write_back_flow.dart` rather than a route straight to this factory.
    ..registerFactory<NotionWriteRepository>(
      () => NotionWriteRepositoryImpl(client: context.client),
    )
    // The body mapping, behind a domain port: the write-back's confirmation screen has
    // to count body chunks from the same mapping the sender uses, and that mapping is
    // Notion's block vocabulary, so it belongs below the line. A singleton because it
    // holds nothing - the mapping reads its arguments and no workspace state.
    ..registerLazySingleton<NotionBlockMapper>(
      () => const NotionBlockMapperImpl(),
    )
    // The write-back a person watches: the ledger above, wrapped in the agreement the
    // confirmation screen was built from. Registered in the scope because it borrows the
    // scope's sender, and the sender borrows the scope's client and credential - which
    // is the only reason a write cannot outlive the workspace it was meant for.
    ..registerFactory<NotionArticleWriter>(
      () => NotionArticleWriterImpl(ledger: locator<NotionWriteRepository>()),
    )
    ..registerFactory<BlogRepository>(
      () => NotionBlogRepository(
        client: context.client,
        dataSourceId: context.dataSourceId,
        // The map the device was given. Without it every workspace is read with
        // the default column names, and a workspace that calls its date column
        // something else gets an article with no date and no explanation.
        mapper: NotionArticleMapper(properties: context.properties),
      ),
    )
    // The three reads the app can do here: the list, one article, and the
    // search. They are the same usecases the no-wave module registers, built
    // on the repository this scope holds.
    ..registerFactory(() => GetAllBlogs(locator<BlogRepository>()))
    ..registerFactory(() => GetBlogById(locator<BlogRepository>()))
    ..registerFactory(() => SearchBlogs(locator<BlogRepository>()))
    // The feed and the search tab ask the container for their bloc, so the
    // bloc has to come from the scope that is active - otherwise the feed
    // would keep showing the other source's articles.
    ..registerFactory(() => BlogBloc(getAllBlogs: locator<GetAllBlogs>()))
    ..registerFactory(() => BlogSearchBloc(searchBlogs: locator<SearchBlogs>()))
    // The reader's view count, shadowed like the rest: a Notion page has
    // no counter and no endpoint to report one to, so this scope answers
    // with "nothing to record" instead of letting the backend underneath
    // hear about a page it does not have.
    ..registerLazySingleton<RecordArticleView>(
      () => const RecordArticleView(SilentArticleViewRecorder()),
    );
}
