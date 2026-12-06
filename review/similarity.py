# -*- coding: utf-8 -*-
"""重复逻辑的量化：标识符归一化后的 14-gram 窗口重合度。

评审全文与 issue 正文里所有「重复度」数字都由这个脚本产出，可复算。

方法
----
1. 读源码原文（**不剥注释**——注释也是结构的一部分，剥掉会低估重复）。
2. 归一化：
   - 字符串字面量 → ``STR``
   - 数字字面量   → ``NUM``
   - 除 Dart 关键字（含 ``null`` / ``true`` / ``false``）外的标识符 → ``ID``
3. 以空白切分成 token 序列，按 **14 个 token 一窗**取哈希集合（窗口内去重）。
4. 两个文件的「相同窗口数」= 两个窗口集合的交集大小；
   「占较小文件窗口数」= 交集 / min(两方窗口数)。

用法::

    python3 review/similarity.py            # 打印全部对照
    python3 review/similarity.py A.dart B.dart
"""

import os
import re
import sys

KEYWORDS = set(
    """abstract as assert async await base break case catch class const continue
    covariant default deferred do dynamic else enum export extends extension
    external factory final finally for get hide if implements import in
    interface is late library mixin new on operator part required rethrow
    return sealed set show static super switch sync this throw try typedef var
    void while with yield null true false""".split()
)

_LITERAL = re.compile(r"'[^']*'|\"[^\"]*\"")
_NUMBER = re.compile(r"\b\d+(?:\.\d+)?\b")
_IDENTIFIER = re.compile(r"[A-Za-z_]\w*")

WINDOW = 14


def normalize(source: str) -> list:
    source = _LITERAL.sub("STR", source)
    source = _NUMBER.sub("NUM", source)
    source = _IDENTIFIER.sub(
        lambda m: m.group(0) if m.group(0) in KEYWORDS else "ID", source
    )
    return source.split()


def windows(path: str, window: int = WINDOW) -> set:
    tokens = normalize(open(path, encoding="utf-8").read())
    return {
        tuple(tokens[i : i + window]) for i in range(len(tokens) - window + 1)
    }


def similarity(left: str, right: str, window: int = WINDOW):
    """返回 (相同窗口数, 较小文件的窗口数, 占比百分比)。"""
    a, b = windows(left, window), windows(right, window)
    shared = len(a & b)
    smaller = min(len(a), len(b))
    ratio = (shared / smaller * 100) if smaller else 0.0
    return shared, smaller, ratio


# (标签, 文件 A, 文件 B)
PAIRS = [
    (
        "标签页 vs 分类页（页面）",
        "lib/features/blog/presentation/pages/tag_articles_page.dart",
        "lib/features/blog/presentation/pages/category_articles_page.dart",
    ),
    (
        "标签页 vs 分类页（bloc）",
        "lib/features/blog/presentation/blocs/tag_articles/bloc/tag_articles_bloc.dart",
        "lib/features/blog/presentation/blocs/category_articles/bloc/category_articles_bloc.dart",
    ),
    (
        "私信角标 vs 通知角标",
        "lib/features/messages/presentation/bloc/message_unread_badge_cubit.dart",
        "lib/features/notifications/presentation/bloc/notification_badge_cubit.dart",
    ),
    (
        "对照：精选书架页 vs 分类目录维护页",
        "lib/features/blog/presentation/pages/featured_shelf_page.dart",
        "lib/features/blog/presentation/pages/taxonomy_admin_page.dart",
    ),
    (
        "对照：私信仓库实现 vs 通知仓库实现",
        "lib/features/messages/data/repositories/message_repository_impl.dart",
        "lib/features/notifications/data/repositories/notification_repository_impl.dart",
    ),
]


def main(argv):
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if len(argv) == 3:
        shared, smaller, ratio = similarity(argv[1], argv[2])
        print(f"{shared}/{smaller} = {ratio:.0f}%")
        return 0
    print(f"{'文件对':44s} {'相同窗口':>10s} {'较小窗口':>10s} {'占比':>6s}")
    for label, a, b in PAIRS:
        pa, pb = os.path.join(root, a), os.path.join(root, b)
        if not (os.path.exists(pa) and os.path.exists(pb)):
            print(f"{label:44s} 缺失：{a if not os.path.exists(pa) else b}")
            continue
        shared, smaller, ratio = similarity(pa, pb)
        print(f"{label:44s} {shared:10d} {smaller:10d} {ratio:5.0f}%")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
