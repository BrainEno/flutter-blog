# -*- coding: utf-8 -*-
"""把 lib/ 里的设计令牌字面量换成令牌（F-005 / F-006 / F-007 / F-009）。

替换是精确字符串匹配：每个 old 片段必须在目标文件里出现且只出现一次，
否则脚本中止。这样「上下文变了」不会被悄悄跳过。

换行后的排版按 `dart format` 的规则手工排好：能放进 80 列就一行放不放就拆成
「每个参数一行 + 末尾逗号」。
"""
import io
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (相对路径, old, new)
EDITS = [
    # ---------------- F-005 固定点击区 ----------------
    (
        "lib/features/blog/presentation/widgets/article_category_label.dart",
        "minimumSize: const Size(48, 48),",
        "minimumSize: const Size.square(NoWaveSizes.tapTarget),",
    ),
    (
        "lib/features/blog/presentation/widgets/article_tag_label.dart",
        "minimumSize: const Size(48, 48),",
        "minimumSize: const Size.square(NoWaveSizes.tapTarget),",
    ),
    (
        "lib/core/common/widgets/theme_toggle_button.dart",
        "        minimumSize: Size(math.max(48.0, width), math.max(48.0, height)),",
        "        minimumSize: Size(\n"
        "          math.max(NoWaveSizes.tapTarget, width),\n"
        "          math.max(NoWaveSizes.tapTarget, height),\n"
        "        ),",
    ),
    # ---------------- F-006 透明度 ----------------
    (
        "lib/features/blog/presentation/widgets/article_category_label.dart",
        "color: AppPalette.orange.withAlpha(38),",
        "color: AppPalette.orange.withAlpha(NoWaveOpacity.chipAlpha),",
    ),
    (
        "lib/features/blog/presentation/widgets/article_reader_header.dart",
        "focusColor: AppPalette.orange.withAlpha(55),",
        "focusColor: AppPalette.orange.withAlpha(NoWaveOpacity.focusAlpha),",
    ),
    (
        "lib/features/blog/presentation/offline_library/offline_library_article_tile.dart",
        "final border = theme.colorScheme.onSurface.withAlpha(100);",
        "final border = theme.colorScheme.onSurface.withAlpha(\n"
        "      NoWaveOpacity.dividerAlpha,\n"
        "    );",
    ),
    (
        "lib/features/blog/presentation/offline_library/offline_library_article_tile.dart",
        "focusColor: AppPalette.orange.withAlpha(55),",
        "focusColor: AppPalette.orange.withAlpha(NoWaveOpacity.focusAlpha),",
    ),
    (
        "lib/features/blog/presentation/offline_library/offline_library_article_tile.dart",
        "hoverColor: AppPalette.orange.withAlpha(25),",
        "hoverColor: AppPalette.orange.withAlpha(NoWaveOpacity.hoverAlpha),",
    ),
    (
        "lib/features/blog/presentation/offline_library/offline_library_article_tile.dart",
        "border: Border.all(color: foreground.withAlpha(130)),",
        "border: Border.all(\n"
        "          color: foreground.withAlpha(NoWaveOpacity.borderAlpha),\n"
        "        ),",
    ),
    (
        "lib/features/blog/presentation/widgets/blog_card.dart",
        "border: Border(top: BorderSide(color: foreground.withAlpha(130))),",
        "border: Border(\n"
        "                top: BorderSide(\n"
        "                  color: foreground.withAlpha(NoWaveOpacity.borderAlpha),\n"
        "                ),\n"
        "              ),",
    ),
    (
        "lib/features/blog/presentation/editor/cover_crop_page.dart",
        "..color = AppPalette.ink.withAlpha((0.35 * 255).toInt());",
        "..color = AppPalette.ink.withAlpha(NoWaveOpacity.scrimAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/cover_crop_page.dart",
        "..color = AppPalette.paper.withAlpha((0.85 * 255).toInt());",
        "..color = AppPalette.paper.withAlpha(NoWaveOpacity.guideAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/editor_category_selector.dart",
        "final borderColor = muted.withAlpha((0.7 * 255).toInt());",
        "final borderColor = muted.withAlpha(NoWaveOpacity.outlineAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/editor_category_selector.dart",
        "? AppPalette.surfaceOnInk.withAlpha((0.6 * 255).toInt())",
        "? AppPalette.surfaceOnInk.withAlpha(NoWaveOpacity.surfaceSelectedAlpha)",
    ),
    (
        "lib/features/blog/presentation/editor/editor_category_selector.dart",
        ": AppPalette.surfaceOnPaper.withAlpha((0.4 * 255).toInt());",
        ": AppPalette.surfaceOnPaper.withAlpha(NoWaveOpacity.surfaceIdleAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/editor_cover_field.dart",
        "? AppPalette.mutedOnInk.withAlpha((0.6 * 255).toInt())",
        "? AppPalette.mutedOnInk.withAlpha(NoWaveOpacity.outlineFaintAlpha)",
    ),
    (
        "lib/features/blog/presentation/editor/editor_cover_field.dart",
        ": AppPalette.mutedOnPaper.withAlpha((0.8 * 255).toInt());",
        ": AppPalette.mutedOnPaper.withAlpha(NoWaveOpacity.outlineStrongAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/editor_cover_field.dart",
        "? AppPalette.surfaceOnInk.withAlpha((0.3 * 255).toInt())",
        "? AppPalette.surfaceOnInk.withAlpha(NoWaveOpacity.surfaceFaintAlpha)",
    ),
    (
        "lib/features/blog/presentation/editor/editor_cover_field.dart",
        ": AppPalette.surfaceOnPaper.withAlpha((0.15 * 255).toInt());",
        ": AppPalette.surfaceOnPaper.withAlpha(NoWaveOpacity.surfaceEmptyAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/editor_tag_selector.dart",
        "? AppPalette.mutedOnInk.withAlpha((0.7 * 255).toInt())",
        "? AppPalette.mutedOnInk.withAlpha(NoWaveOpacity.outlineAlpha)",
    ),
    (
        "lib/features/blog/presentation/editor/editor_tag_selector.dart",
        ": AppPalette.mutedOnPaper.withAlpha((0.7 * 255).toInt());",
        ": AppPalette.mutedOnPaper.withAlpha(NoWaveOpacity.outlineAlpha);",
    ),
    (
        "lib/features/blog/presentation/editor/editor_tag_selector.dart",
        "? AppPalette.surfaceOnInk.withAlpha((0.6 * 255).toInt())",
        "? AppPalette.surfaceOnInk.withAlpha(NoWaveOpacity.surfaceSelectedAlpha)",
    ),
    (
        "lib/features/blog/presentation/editor/editor_tag_selector.dart",
        ": AppPalette.surfaceOnPaper.withAlpha((0.4 * 255).toInt());",
        ": AppPalette.surfaceOnPaper.withAlpha(NoWaveOpacity.surfaceIdleAlpha);",
    ),
    # ---------------- F-007 图标与头像尺寸 ----------------
    (
        "lib/features/blog/presentation/comments/comment_composer.dart",
        "prefixIcon: const Icon(Icons.reply, size: 18),",
        "prefixIcon: const Icon(\n"
        "                    Icons.reply,\n"
        "                    size: NoWaveIconSize.inline,\n"
        "                  ),",
    ),
    (
        "lib/features/blog/presentation/comments/comment_composer.dart",
        "icon: const Icon(Icons.close, size: 18),",
        "icon: const Icon(\n"
        "                      Icons.close,\n"
        "                      size: NoWaveIconSize.inline,\n"
        "                    ),",
    ),
    (
        "lib/features/blog/presentation/editor/article_conflict_review_sheet.dart",
        "Icon(icon, size: 20),",
        "Icon(icon, size: NoWaveIconSize.row),",
    ),
    (
        "lib/features/blog/presentation/editor/editor_cover_field.dart",
        "Icon(Icons.image_outlined, size: 55, color: muted),",
        "Icon(\n"
        "                Icons.image_outlined,\n"
        "                size: NoWaveIconSize.illustration,\n"
        "                color: muted,\n"
        "              ),",
    ),
    (
        "lib/features/blog/presentation/offline_library/offline_library_article_tile.dart",
        "child: Icon(Icons.arrow_forward, size: 20),",
        "child: Icon(Icons.arrow_forward, size: NoWaveIconSize.row),",
    ),
    (
        "lib/features/user/presentation/pages/author_page.dart",
        "icon: const Icon(Icons.mail_outline, size: 16),",
        "icon: const Icon(Icons.mail_outline, size: NoWaveIconSize.tiny),",
    ),
    (
        "lib/features/user/presentation/pages/edit_user_info_page.dart",
        "radius: 60,",
        "radius: NoWaveSizes.avatarLargeRadius,",
    ),
    (
        "lib/features/user/presentation/pages/edit_user_info_page.dart",
        "                                    size: 60,",
        "                                    size: NoWaveIconSize.avatar,",
    ),
    (
        "lib/features/user/presentation/pages/edit_user_info_page.dart",
        "                            size: 20,",
        "                            size: NoWaveIconSize.row,",
    ),
    (
        "lib/core/common/widgets/no_wave_avatar.dart",
        "this.size = 80,",
        "this.size = NoWaveSizes.avatar,",
    ),
    # ---------------- F-009 分隔线 ----------------
    (
        "lib/core/common/widgets/no_wave_menu_group.dart",
        "            height: 1,\n            thickness: 1,",
        "            height: NoWaveStroke.hairline,\n"
        "            thickness: NoWaveStroke.hairline,",
    ),
    (
        "lib/features/blog/presentation/pages/categories_page.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/blog/presentation/editor/notion_export_sheet.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/blog/presentation/editor/notion_import_sheet.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/user/presentation/pages/author_page.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/user/presentation/pages/author_relationships_page.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/user/presentation/pages/author_search_page.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/user/presentation/widgets/user_media_picker_sheet.dart",
        "const Divider(height: 1),",
        "const Divider(height: NoWaveStroke.hairline),",
    ),
    (
        "lib/features/messages/presentation/pages/message_inbox_page.dart",
        "                    separatorBuilder: (_, _) => const Divider(\n"
        "                      height: 1,\n",
        "                    separatorBuilder: (_, _) => const Divider(\n"
        "                      height: NoWaveStroke.hairline,\n",
    ),
    (
        "lib/features/notifications/presentation/pages/notification_inbox_page.dart",
        "                    separatorBuilder: (_, _) => const Divider(\n"
        "                      height: 1,\n",
        "                    separatorBuilder: (_, _) => const Divider(\n"
        "                      height: NoWaveStroke.hairline,\n",
    ),
    # ---------------- F-010 拖拽条尺寸（三个 sheet 的同一条把手） ----------------
    (
        "lib/features/blog/presentation/editor/article_conflict_review_sheet.dart",
        "              Container(\n                height: 4,\n                width: 38,\n",
        "              Container(\n"
        "                height: NoWaveSizes.sheetHandleHeight,\n"
        "                width: NoWaveSizes.sheetHandleWidth,\n",
    ),
    (
        "lib/features/blog/presentation/read_aloud/read_aloud_voice_picker.dart",
        "                  child: Container(\n                    width: 36,\n                    height: 4,\n",
        "                  child: Container(\n"
        "                    width: NoWaveSizes.sheetHandleWidth,\n"
        "                    height: NoWaveSizes.sheetHandleHeight,\n",
    ),
    (
        "lib/features/user/presentation/widgets/user_media_picker_sheet.dart",
        "            Container(\n              width: 36,\n              height: 4,\n",
        "            Container(\n"
        "              width: NoWaveSizes.sheetHandleWidth,\n"
        "              height: NoWaveSizes.sheetHandleHeight,\n",
    ),
]


def main():
    by_file = {}
    for path, old, new in EDITS:
        by_file.setdefault(path, []).append((old, new))

    problems = []
    changed = {}
    for path, edits in by_file.items():
        full = os.path.join(ROOT, path)
        text = io.open(full, encoding="utf-8").read()
        for old, new in edits:
            count = text.count(old)
            if count != 1:
                problems.append(f"{path}: {old!r} 出现 {count} 次（应为 1）")
                continue
            text = text.replace(old, new, 1)
        changed[path] = text

    if problems:
        print("\n".join(problems), file=sys.stderr)
        raise SystemExit(1)

    for path, text in changed.items():
        io.open(os.path.join(ROOT, path), "w", encoding="utf-8").write(text)
    print(f"已改 {len(changed)} 个文件、{len(EDITS)} 处")


if __name__ == "__main__":
    main()
