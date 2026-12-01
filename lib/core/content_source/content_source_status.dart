import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';

/// What a screen should say about where its content lives.
///
/// Three facts, and only three: which source this list reads, whether a remote
/// backend was compiled into this build, and - if it was - which one. The
/// backend is identified by its **namespace**, the same string that scopes the
/// cached rows, because that is what "which backend" means for a locally
/// stored row: not a display name someone chose, but the value the data is
/// actually keyed by. It is `scheme://host[:port]/base` with no credentials,
/// so it is safe to render on a screen someone might screenshot.
///
/// Deliberately absent: the account's display name, and anything about whether
/// the remote is *reachable*. "Connected?" is a network question that changes
/// under the user's fingers, and a line like this is read as a claim about
/// where content is saved, not as a live probe. A stale "已连接" would be worse
/// than no line at all - the same reasoning that kept `AppDatabase`'s busy
/// state out of the startup screen (ADR 0007).
class ContentSourceStatus {
  const ContentSourceStatus({this.remoteNamespace});

  /// The launch the Local-only router can only ever be built for: no remote
  /// source exists, so there is nothing to name.
  static const ContentSourceStatus deviceOnly = ContentSourceStatus();

  /// The namespace of the remote source, or `null` when there is none.
  final String? remoteNamespace;

  ContentSourceStatus.of(ContentSourceRegistry registry)
    : remoteNamespace = registry.source(ContentSourceId.nowave)?.namespace;

  bool get hasRemote => remoteNamespace != null;
}
