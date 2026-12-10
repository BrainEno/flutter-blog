import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';

/// What a screen should say about where its content lives.
///
/// Four facts, and only four: which source this list reads, whether a remote
/// backend was compiled into this build, and - if it was - which one. The
/// backend is identified by its **namespace**, the same string that scopes the
/// cached rows, because that is what "which backend" means for a locally
/// stored row: not a display name someone chose, but the value the data is
/// actually keyed by. It is `scheme://host[:port]/base` with no credentials,
/// so it is safe to render on a screen someone might screenshot.
///
/// The other two facts are about the **active** source: which one the app is
/// reading right now, and the namespace its rows are filed under. They are
/// separate from the backend's because the backend is not necessarily what is
/// being read - a launch can point at a Notion workspace while the backend
/// stays wired, signed in and ready (ADR 0012's rule, applied to a second
/// source). A screen that said "the backend is X" while the app was reading
/// a workspace would be answering a question nobody asked.
///
/// Deliberately absent: the account's display name, and anything about whether
/// the remote is *reachable*. "Connected?" is a network question that changes
/// under the user's fingers, and a line like this is read as a claim about
/// where content is saved, not as a live probe. A stale "已连接" would be worse
/// than no line at all - the same reasoning that kept `AppDatabase`'s busy
/// state out of the startup screen (ADR 0007).
class ContentSourceStatus {
  const ContentSourceStatus({
    this.remoteNamespace,
    this.activeSourceId,
    this.activeNamespace,
  });

  /// The launch the Local-only router can only ever be built for: no remote
  /// source exists, so there is nothing to name.
  static const ContentSourceStatus deviceOnly = ContentSourceStatus();

  /// The namespace of the remote source, or `null` when there is none.
  final String? remoteNamespace;

  /// Which source the app is reading, or `null` when nothing has been decided.
  ///
  /// Null in [deviceOnly]: that constant means "there is no source to name",
  /// and the local library's own rows are the reader's own rather than a
  /// source the app reads from.
  final ContentSourceId? activeSourceId;

  /// The namespace the active source's rows are filed under.
  ///
  /// Null when there is no active source. For a Notion source this is
  /// `notion:<data source id>` - the identity, never the origin.
  final String? activeNamespace;

  ContentSourceStatus.of(ContentSourceRegistry registry)
    : remoteNamespace = registry.source(ContentSourceId.nowave)?.namespace,
      activeSourceId = registry.activeSource.id,
      activeNamespace = registry.activeSource.namespace;

  bool get hasRemote => remoteNamespace != null;

  /// Whether the app is reading the backend right now.
  ///
  /// False when a workspace is the active source, and false in a launch
  /// without a backend at all.
  bool get readsBackend =>
      activeSourceId == ContentSourceId.nowave;

  /// Whether the app is reading a Notion workspace right now.
  bool get readsNotion => activeSourceId == ContentSourceId.notion;
}
