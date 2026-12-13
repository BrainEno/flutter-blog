import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:belog/core/content_source/content_source_target_store.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/notion/notion_credential_store.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

import 'backend_switch.dart';
import 'notion_scope.dart';

/// Makes [target] the live content source.
///
/// The order is the contract, and it is the same one the backend switch
/// follows (ADR 0012):
///
/// 1. the tree is taken away, so no widget is left holding a registration
///    that is about to change - the widgets below resolve their blocs from
///    the container, and a bloc that was made against the old source would
///    keep reading it;
/// 2. the target's scope is opened and the previous source's scope is
///    closed;
/// 3. the tree comes back, built around the source that is now active.
///
/// A switch that fails leaves the app where it was. The scope that was
/// dropped is built again for the source it belonged to, so "the switch did
/// not happen" and "the app is still reading what it was reading" are the
/// same fact.
///
/// The no-wave layer is **not** touched by any of it. A reader who is signed
/// in to the backend and points the app at a workspace is still signed in to
/// the backend afterwards: two servers, two credentials, and a source switch
/// is not a sign-out.
///
/// [awaitFrame] is the seam the tests use to skip the frame the tree needs;
/// the production path waits for a real one.
Future<void> applySourceTarget(
  GetIt locator,
  ContentSourceTarget target, {
  Future<void> Function()? awaitFrame,
}) async {
  final registry = locator<ContentSourceRegistry>();
  final previous = registry.activeTarget;
  final start = containerStatus.value;
  containerStatus.value = ContainerStatus(
    generation: start.generation,
    rebuilding: true,
  );
  var generation = start.generation;
  String? failure;
  try {
    // One frame, so the tree below is really gone before the registrations it
    // holds are dropped. Without it the widgets would be rebuilt in place,
    // still holding the blocs the old source made.
    await (awaitFrame ?? _endOfFrame)();
    switch (target.sourceId) {
      case ContentSourceId.local:
      case ContentSourceId.nowave:
        // The backend's own layer is already open and stays open: the reader
        // goes back to it with the session they had.
        await dropNotionScope(locator);
        break;
      case ContentSourceId.notion:
        await _openNotionFor(locator, registry, target);
        break;
    }
    // The registry is the app's answer to "which source is this", and the
    // tree that comes back reads it *while it is being built*: the router
    // captures the source's capabilities, and the reading marks follow the
    // source.
    //
    // So the target is activated here, before the rebuild flag below is
    // cleared - not after the switch returns, which would be after the
    // tree is already back. A tree that came back before the registry said
    // so would be built around the source that was just left: the reader
    // would get the old source's routes under the new source's articles.
    //
    // **This is where a switch names its target.** The switch coordinator
    // does not activate anything itself - it checks that this happened - so
    // one switch is announced once, and the readers that follow the active
    // source hear about it once.
    registry.activate(target);
    generation = start.generation + 1;
  } on Object catch (error, stackTrace) {
    AppLogger.error(
      'switching the content source failed',
      error: error,
      stackTrace: stackTrace,
    );
    // Put the source that was live back. A rollback that fails is logged
    // rather than raised: the failure the reader asked about is the switch,
    // and the scope that is missing is a smaller harm than a second
    // exception on top of it.
    if (!await _restore(locator, registry, previous)) {
      failure = 'the previous content source could not be restored';
    }
    rethrow;
  } finally {
    containerStatus.value = ContainerStatus(
      generation: generation,
      rebuilding: false,
      failure: failure,
    );
  }
}

/// Builds the scope of [previous] again, after a switch that failed.
///
/// True when the app is reading what it was reading before the switch.
///
/// A workspace scope that is still open is the one the app was reading: it
/// is left alone and only named again in the registry. A scope that is
/// gone - the switch dropped it on its way out - is built again for the
/// workspace the app was reading.
Future<bool> _restore(
  GetIt locator,
  ContentSourceRegistry registry,
  ContentSourceTarget? previous,
) async {
  if (previous == null) return true;
  try {
    if (previous.sourceId != ContentSourceId.notion) {
      // The backend's own layer was not touched by the switch, so the only
      // thing to put back is the target the app was reading.
      _name(registry, previous);
      return true;
    }
    if (!locator.hasScope(kNotionScopeName)) {
      // The workspace scope went with the failed switch, so it is built
      // again for the workspace the app was reading.
      await _openNotionFor(locator, registry, previous);
    }
    _name(registry, previous);
    return true;
  } on Object catch (error, stackTrace) {
    AppLogger.error(
      'restoring the previous content source failed',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  }
}

/// Names [previous] in the registry again, and points the launch at it.
///
/// A workspace is the same source with a different data source, and the
/// registry holds one workspace at a time: the switch may have replaced the
/// entry with the workspace the reader pointed the app at, so the previous
/// one has to be named again before it can be activated. A target that names
/// a source the registry does not hold is not a target the app can read
/// from, so this is what "the switch did not happen" means in the registry.
void _name(ContentSourceRegistry registry, ContentSourceTarget previous) {
  if (previous.sourceId == ContentSourceId.notion) {
    registry.addSource(notionContentSource(dataSourceId: previous.identity));
  }
  registry.activate(previous);
}

/// The frame the switch waits for.
///
/// It is a function rather than an inline `await` so a test can replace it:
/// the failure paths are the ones that matter, and a test that has to drive a
/// real frame to reach them is a test that never reaches them.
Future<void> _endOfFrame() => WidgetsBinding.instance.endOfFrame;

/// Opens the workspace [target] names, if this device can read it.
Future<void> _openNotionFor(
  GetIt locator,
  ContentSourceRegistry registry,
  ContentSourceTarget target,
) async {
  // The app's own shell - the account, the tabs, the profile - is the
  // backend's shell, and it is what the remote tree is built from. A launch
  // without a backend has no such tree, so a workspace cannot be the source
  // it reads from: the reader is told the build has no backend rather than
  // being shown a source that cannot be reached.
  if (registry.source(ContentSourceId.nowave) == null) {
    throw const SourceSwitchRefusal(SourceSwitchRefusal.codeSourceUnavailable);
  }
  final credentialStore = locator<NotionCredentialStore>();
  final token = await credentialStore.readToken();
  if (token == null || token.isEmpty) {
    throw const SourceSwitchRefusal(SourceSwitchRefusal.codeTokenMissing);
  }
  final dataSourceId = target.identity.trim();
  if (dataSourceId.isEmpty) {
    throw const SourceSwitchRefusal(SourceSwitchRefusal.codeDataSourceMissing);
  }
  // The workspace that was open is closed first: a scope that is already
  // open refuses to open again, and the reader is pointing the app at one
  // workspace at a time.
  await dropNotionScope(locator);
  openNotionScope(
    locator: locator,
    registry: registry,
    dataSourceId: dataSourceId,
    credentialStore: credentialStore,
    // Read with the names this device was given, so that switching to a workspace
    // is not also a silent return to the defaults.
    properties: await notionPropertyMapForDevice(locator),
  );
}

/// Brings back the source the reader left the app on.
///
/// Only a **workspace** is remembered. The backend's own origin is compiled
/// into the build, so the launch starts there whatever the last launch did -
/// remembering an origin that this build does not have would be a launch
/// that cannot serve anything.
///
/// A workspace is different: nothing else in the build knows about it, so
/// without this the reader would come back to the backend every morning and
/// have to point the app at their workspace again.
///
/// A workspace this device cannot read - no token, or the token was revoked
/// - is not restored, and the launch falls back to the backend. That is not
/// an error the reader has to be shown at startup: the settings screen says
/// what is missing, and the app still works.
///
/// The tree is not rebuilt here: this runs during the boot, before the first
/// route exists, so there is nothing to tear down.
Future<void> restoreConfiguredSource(GetIt locator) async {
  final registry = locator<ContentSourceRegistry>();
  if (registry.source(ContentSourceId.nowave) == null) return;
  final target = await locator<ContentSourceTargetStore>().read();
  if (target == null || target.sourceId != ContentSourceId.notion) return;
  try {
    await _openNotionFor(locator, registry, target);
    registry.activate(target);
  } on Object catch (error, stackTrace) {
    AppLogger.error(
      'restoring the Notion source failed',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
