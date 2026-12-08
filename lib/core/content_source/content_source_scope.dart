import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_registry.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

/// The source the subtree below it belongs to.
///
/// ADR 0003 asks the UI to render by *capability* rather than by source, and
/// a capability has to reach the widget somehow. This is how: the root wraps
/// the app in the active source's scope, and a screen that shows one
/// article's source wraps its own subtree in that article's scope. A widget
/// then asks for what it may offer and never names a source.
///
/// The fallback is the registry: a widget built outside any scope - a test,
/// or a page the shell did not wrap - still resolves the launch's active
/// source instead of throwing. When even that is missing (a container that
/// was never built), the answer is "no capability", which hides the entry
/// points rather than showing one that cannot work.
class ContentSourceScope extends InheritedWidget {
  const ContentSourceScope({
    super.key,
    required this.source,
    required super.child,
  });

  /// The source this subtree reads from.
  final ContentSource source;

  /// What the source can do.
  ContentSourceCapabilities get capabilities => source.capabilities;

  /// The scope above [context], or null when there is none.
  ///
  /// Deliberately *not* `dependOnInheritedWidgetOfExactType`: the lookup
  /// happens in callbacks and in `initState` as often as in `build`, and
  /// registering a dependency there is an error. A source does not change
  /// under a mounted screen - a backend switch rebuilds the tree - so the
  /// dependency would buy nothing.
  static ContentSourceScope? maybeOf(BuildContext context) {
    final element = context
        .getElementForInheritedWidgetOfExactType<ContentSourceScope>();
    final scope = element?.widget;
    return scope is ContentSourceScope ? scope : null;
  }

  @override
  bool updateShouldNotify(ContentSourceScope oldWidget) =>
      oldWidget.source != source;
}

/// The source the launch is currently using, from the container.
///
/// Null when the container holds no registry - a launch that never got one
/// has no source to name, and a caller must not invent one.
ContentSource? activeContentSource() {
  final locator = GetIt.instance;
  if (!locator.isRegistered<ContentSourceRegistry>()) return null;
  return locator<ContentSourceRegistry>().activeSource;
}

/// What the launch's source can do, or everything when nothing is known.
///
/// The permissive answer matters: a container that has not wired a registry
/// has not *decided* anything yet, and a screen that hid its buttons because
/// of that would be wrong rather than cautious. A wired launch always
/// answers from the registry.
ContentSourceCapabilities activeSourceCapabilities() =>
    activeContentSource()?.capabilities ??
    ContentSourceCapabilities.unrestricted;

/// The capabilities of the source the widget is in.
///
/// Reads the nearest [ContentSourceScope] and falls back to the launch's
/// active source, so a widget never has to know how it was mounted.
extension ContentSourceContext on BuildContext {
  ContentSourceCapabilities get sourceCapabilities =>
      ContentSourceScope.maybeOf(this)?.capabilities ??
      activeSourceCapabilities();

  /// The source the widget is in; null when nothing declared one.
  ContentSource? get contentSource =>
      ContentSourceScope.maybeOf(this)?.source ?? activeContentSource();

  /// The source with [id], or null when this launch cannot use it.
  ///
  /// A screen that shows one source's content asks for that source rather
  /// than for whatever happens to be active, so the answer does not change
  /// when another source is switched on.
  ContentSource? sourceOf(ContentSourceId id) {
    final locator = GetIt.instance;
    if (!locator.isRegistered<ContentSourceRegistry>()) return null;
    return locator<ContentSourceRegistry>().source(id);
  }
}
