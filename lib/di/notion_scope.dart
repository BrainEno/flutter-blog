import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/di/scope_names.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_property_mapping.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;

import 'notion_module.dart';

export 'scope_names.dart' show kNotionScopeName;

/// Opens the Notion scope for the workspace at [dataSourceId].
///
/// The scope holds the transport and the registrations that read the
/// workspace's pages. The token is *not* held here: the client reads it from
/// the platform's secure storage at the moment a request is made, so a
/// token that is revoked on this device takes effect on the next call.
///
/// The scope has to sit **on top of** the remote scope. GetIt keeps its
/// scopes in a stack and resolves a type from the innermost one outwards, so
/// the scope pushed last is the one whose registrations win - and the
/// workspace's registrations have to win while the workspace is the source
/// the app reads. A workspace scope underneath the remote scope would be
/// shadowed by the backend's own registrations, and the app would read the
/// backend while saying it reads a workspace.
///
/// A scope that is already open is refused. Two Notion scopes at once would
/// mean two workspaces live at the same time - two clients, two data
/// sources - and the reader could not tell which one the app was reading.
/// GetIt only guards the duplicate name with an assertion, which a release
/// build does not run, so the rule is enforced here where it can be.
///
/// [properties] is which column of the workspace carries which article field.
/// It is an argument rather than something read here for the same reason the
/// whole function is synchronous: reading the map means awaiting the database,
/// and a caller that had to await opening a scope would have to reason about
/// whether the registrations are in place yet. Whoever opens the scope reads
/// the map first - [notionPropertyMapForDevice] does that in one call - so the
/// scope is a fact about the moment it was opened, and a map edited afterwards
/// takes effect on the next switch rather than under a list that is already on
/// screen.
void openNotionScope({
  required GetIt locator,
  required ContentSourceRegistry registry,
  required String dataSourceId,
  required NotionCredentialStore credentialStore,
  NotionPropertyMap properties = const NotionPropertyMap(),
  http.Client? httpClient,
}) {
  if (locator.hasScope(kNotionScopeName)) {
    throw StateError(
      'the Notion scope is already open: only one workspace may be live at '
      'a time',
    );
  }
  if (locator.hasScope(kRemoteScopeName) &&
      locator.currentScopeName != kRemoteScopeName) {
    throw StateError(
      'the Notion scope has to sit on top of the remote scope, and the '
      'remote scope is not the current one',
    );
  }
  final id = dataSourceId.trim();
  if (id.isEmpty) {
    throw ArgumentError('A Notion scope needs a data source id.');
  }
  // The source joins the registry before the scope is opened, so the source
  // line and the scope agree about which workspace this is.
  //
  // Opening a scope makes a source *available*; pointing the app at it is
  // the switch's business. The one thing that happens here is a consequence
  // of the registry holding one workspace at a time: if the workspace the
  // app was reading is the one being replaced, the active target follows
  // the replacement - a target that names a workspace the registry no
  // longer holds is not a target the app can read from.
  registry.addSource(notionContentSource(dataSourceId: id));
  final client = NotionClient(
    baseUrl: Uri.parse(kNotionApiOrigin),
    readToken: credentialStore.readToken,
    httpClient: httpClient,
  );
  try {
    locator.pushNewScope(
      scopeName: kNotionScopeName,
      // The transport's own release. A scope that is thrown away takes its
      // connections with it, so the workspace's shared quota is not held by a
      // source the app no longer reads.
      dispose: client.close,
      init: (scoped) {
        registerNotionModule(
          scoped,
          NotionScopeContext(
            client: client,
            dataSourceId: id,
            properties: properties,
          ),
        );
      },
    );
  } on Object {
    // The scope was never opened, so nothing else will release this client:
    // its connections would stay open for a workspace the app is not reading.
    client.close();
    rethrow;
  }
}

/// Throws the Notion scope away.
///
/// Only the Notion scope: the no-wave layer, the launch's storage and the
/// device features stay, because they do not belong to this source. The
/// no-wave session in particular is untouched - switching to a workspace is
/// not a sign-out, and the reader is still signed in to the backend when
/// they come back to it.
///
/// A scope that is not there is not an error: a launch that never pointed
/// the app at a workspace has no Notion scope, and a switch that has
/// already closed it must not fail on the second close.
Future<void> dropNotionScope(GetIt locator) async {
  if (!locator.hasScope(kNotionScopeName)) return;
  await locator.dropScope(kNotionScopeName);
}

/// Puts the workspace the app was reading back on top of a rebuilt remote
/// scope.
///
/// A backend switch (ADR 0012) throws the remote scope away and builds it
/// again for the new origin. The workspace scope went with it - it has to,
/// because it sits on top of the remote scope - so it is opened again here,
/// on top of the new one. The registry still says the workspace is the
/// active source, and after this the container agrees with it again.
///
/// A workspace this device cannot read any more - the token was removed
/// while the app was running - is not opened. The app falls back to the
/// backend and the log says why, rather than reading a workspace it has no
/// credential for.
Future<void> restoreWorkspaceScope(GetIt locator) async {
  final registry = locator<ContentSourceRegistry>();
  final target = registry.activeTarget;
  if (target == null || target.sourceId != ContentSourceId.notion) return;
  final credentialStore = locator<NotionCredentialStore>();
  final token = await credentialStore.readToken();
  if (token == null || token.isEmpty) {
    AppLogger.debug(
      'the workspace has no token on this device; the app stays on the '
      'backend',
    );
    final backend = registry.source(ContentSourceId.nowave);
    if (backend != null) registry.activate(backend.target);
    return;
  }
  openNotionScope(
    locator: locator,
    registry: registry,
    dataSourceId: target.identity,
    credentialStore: credentialStore,
    properties: await notionPropertyMapForDevice(locator),
  );
}

/// The column map this device was given for the workspace it reads.
///
/// Answers the default map when there is nothing to ask: no settings store
/// registered (a container built for one slice of the app), or a read that
/// failed. Falling back is right and failing is not - an unreadable metadata
/// row is a reason to read the workspace with the names Notion's own template
/// uses, and the source page's mapping check says out loud which names were
/// actually used.
Future<NotionPropertyMap> notionPropertyMapForDevice(GetIt locator) async {
  if (!locator.isRegistered<NotionSourceSettings>()) {
    return const NotionPropertyMap();
  }
  try {
    final fields = await locator<NotionSourceSettings>().readPropertyMap();
    return notionPropertyMapFromFields(fields);
  } on Object catch (error) {
    AppLogger.debug('reading the Notion column map failed: $error');
    return const NotionPropertyMap();
  }
}
