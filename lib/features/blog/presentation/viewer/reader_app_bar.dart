import 'package:belog/core/design/components/no_wave_running_head.dart';
import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/common/cubits/app_user/app_user_cubit.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/design/components/no_wave_stamp_switcher.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/utils/article_share.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/presentation/notion/notion_write_back_flow.dart';
import 'package:belog/features/blog/presentation/viewer/article_copy_draft.dart';
import 'package:belog/features/blog/presentation/viewer/reader_copy_sheet.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/presentation/bloc/blog_liked/blog_liked_bloc.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';

/// The article reader's app bar: contents (when the article has enough
/// headings), text size (when the page can change it), share (only when a
/// canonical URL exists) and the save/like toggle. A draft is a preview for
/// its author: nothing to share and nothing to save, so neither shows.
///
/// Both actions need only the route-scoped `BlogLikedBloc` and `AppUserCubit`,
/// so this widget reads them from the context instead of taking callbacks.
class ReaderAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ReaderAppBar({
    super.key,
    required this.blog,
    required this.onRequestLogin,
    this.runningHead,
    this.onRunningHeadTap,
    this.onTextSize,
    this.onOutline,
  });

  final Blog blog;

  /// Opens the login flow, keeping the current location as the redirect.
  final VoidCallback onRequestLogin;

  /// Whether the title has scrolled under the bar; the running head and the
  /// hairline under the bar show while it is true.
  final ValueListenable<bool>? runningHead;

  /// Usually: back to the top of the article.
  final VoidCallback? onRunningHeadTap;

  /// Opens the text-size sheet; no button without it.
  final VoidCallback? onTextSize;

  /// Opens the contents list; no button without it.
  final VoidCallback? onOutline;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final runningHead = this.runningHead;
    if (runningHead == null) return _bar(context, headVisible: false);
    return ValueListenableBuilder<bool>(
      valueListenable: runningHead,
      builder: (context, visible, _) => _bar(context, headVisible: visible),
    );
  }

  Widget _bar(BuildContext context, {required bool headVisible}) {
    final theme = Theme.of(context);
    final rule = theme.dividerTheme.color ?? theme.colorScheme.outlineVariant;
    // What the source of this article can do, asked as data. The bar does not
    // know which source it is showing: it asks whether the source may share
    // an article and whether it may keep one (ADR 0003).
    final source = context.contentSource;
    final capabilities =
        source?.capabilities ?? ContentSourceCapabilities.unrestricted;
    // The link comes from the source's own public shape, so a source with a
    // public page of its own shares that page and not another one's.
    final shareUrl = source == null
        ? articleWebUrl(blog.id)
        : articleWebUrlFor(source.publicLink, blog.id);
    return AppBar(
      title: runningHead == null
          ? null
          : NoWaveRunningHead(
              title: blog.title,
              visible: headVisible,
              semanticLabel: context.l10n.readerRunningHead(blog.title),
              onTap: onRunningHeadTap,
            ),
      // A hairline under the bar while text runs beneath it, the way a
      // printed running head sits on a rule; transparent at the top, where
      // nothing is under the bar. Material fades between the two.
      shape: Border(
        bottom: BorderSide(
          color: headVisible ? rule : rule.withAlpha(0),
          width: NoWaveStroke.hairline,
        ),
      ),
      actions: [
        if (onOutline case final onOutline?)
          IconButton(
            key: const ValueKey('reader-outline'),
            tooltip: context.l10n.readerOutlineTooltip,
            icon: const Icon(Icons.toc),
            onPressed: onOutline,
          ),
        if (onTextSize case final onTextSize?)
          IconButton(
            key: const ValueKey('reader-text-size'),
            tooltip: context.l10n.readerTextSizeTooltip,
            icon: const Icon(Icons.text_fields),
            onPressed: onTextSize,
          ),
        // Only share a canonical URL when the source has a public page and
        // one exists for this article, and never for the viewer's own draft:
        // the public web page would not exist for the recipient (issue #21,
        // "don't share drafts").
        if (capabilities.share && !blog.isDraft && shareUrl != null)
          IconButton(
            tooltip: context.l10n.shareArticleTooltip,
            icon: const Icon(Icons.share_outlined),
            onPressed: () => shareArticle(
              title: blog.title,
              slug: blog.id,
              link: source?.publicLink,
              // Title, excerpt, canonical URL - what the issue asks the
              // sheet to carry, and nothing that only exists on this device.
              summary: shareSummary(blog.content, maxChars: 120),
            ),
          ),
        // Taking the article into the device library is the source's answer, not
        // a check on which source is showing: a workspace writes nothing to this
        // device, so a reader who wants to keep a page has one way to do it
        // (ADR 0014). A draft is not offered either - it is the author's own
        // unsaved text, already on this device.
        if (capabilities.copyToLocalLibrary && !blog.isDraft)
          IconButton(
            key: const ValueKey('reader-copy-local'),
            tooltip: context.l10n.localCopyTooltip,
            icon: const Icon(Icons.library_add_outlined),
            onPressed: () => _copyToLocal(context),
          ),
        // Sending the article back to the row it came from, for a source that has
        // rows the app can address. Off for the no-wave backend: its `blog.id` is a
        // public slug and its `serverId` a work id, and neither is a Notion page id -
        // so the capability is not the only gate, it is the first one. The flow
        // refuses again on the article's source, on the copy's record, and on the
        // table's columns, each with its own sentence (`notion_write_back_flow.dart`).
        if (capabilities.writeBackToSource && !blog.isDraft)
          IconButton(
            key: const ValueKey('reader-write-back'),
            tooltip: context.l10n.notionWriteBackTooltip,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => unawaited(openNotionWriteBack(context, blog)),
          ),
        if (capabilities.likes && !blog.isDraft)
          BlocConsumer<BlogLikedBloc, BlogLikedState>(
            listener: (context, state) {
              if (state is ToggleBlogLikeFailure) {
                showSnackBar(
                  context,
                  localizedFailure(context.l10n, state.failure),
                );
              }
            },
            builder: (context, state) {
              final isSaved = state.likedBlogs[blog.id] ?? false;
              return IconButton(
                tooltip: isSaved
                    ? context.l10n.unsaveTooltip
                    : context.l10n.saveTooltip,
                icon: NoWaveStampSwitcher(
                  child: Icon(
                    isSaved ? Icons.bookmark : Icons.bookmark_border,
                    key: ValueKey(isSaved),
                  ),
                ),
                onPressed: () {
                  final userState = context.read<AppUserCubit>().state;
                  if (userState is AppUserLoggedIn) {
                    context.read<BlogLikedBloc>().add(
                      ToggleBlogLike(
                        userId: userState.user.id,
                        blogId: blog.id,
                      ),
                    );
                  } else {
                    showSnackBar(context, context.l10n.signInRequired);
                    onRequestLogin();
                  }
                },
              );
            },
          ),
      ],
    );
  }

  /// Takes the article on screen into the device library.
  ///
  /// Read the plan, ask the reader, write, then say what happened - in that order
  /// and with no step skipped. The plan is fetched before the sheet because the
  /// sheet's job is to show what would change (including a copy that would change
  /// nothing), and a sheet that promised to ask and then discovered the answer
  /// afterwards would be asking about the wrong thing.
  ///
  /// The context is re-checked after each pause: this writes the reader's own
  /// data, so a widget that was navigated away from while the sheet was up must
  /// not act for them.
  Future<void> _copyToLocal(BuildContext context) async {
    final locator = GetIt.instance;
    final source = context.contentSource;
    if (!locator.isRegistered<LocalArticleCopier>() || source == null) {
      // No copier, or no source to name the article's origin: the copy would be a
      // row that cannot later say where it came from, so it is not offered.
      showSnackBar(context, context.l10n.localCopyUnknowable);
      return;
    }
    final copier = locator<LocalArticleCopier>();
    // The namespace has to come from the source that *holds this article*, not
    // from whatever scope the bar happens to sit in. The viewer mounts the two
    // together, so they agree; when they do not, the article is the one the
    // reader can see, and a copy must be able to say later where it came from.
    final articleSource = context.sourceOf(blog.source) ?? source;
    final draft = articleCopyDraft(blog: blog, source: articleSource);
    final plan = await copier.plan(draft);
    if (!context.mounted) return;
    final confirmed = await showReaderCopySheet(context, plan: plan);
    if (!context.mounted || !confirmed) return;
    final report = await copier.apply(draft: draft, plan: plan);
    if (!context.mounted) return;
    showSnackBar(context, localCopyOutcome(context.l10n, report));
  }
}
