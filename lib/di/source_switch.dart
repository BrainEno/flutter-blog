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
/// A workspace scope that is still open means the switch failed before it
/// touched anything: the app never stopped reading the workspace, and there
/// is nothing to put back.
Future<bool> _restore(
  GetIt locator,
  ContentSourceRegistry registry,
  ContentSourceTarget? previous,
) async {
  if (previous == null) return true;
  if (previous.sourceId != ContentSourceId.notion) return true;
  if (locator.hasScope(kNotionScopeName)) {
    registry.activate(previous);
    return true;
  }
  try {
    await _openNotionFor(locator, registry, previous);
    registry.activate(previous);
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
    // Read with the names this device was given, so that switching to a
    // workspace is not also a silent return to the defaults.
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
