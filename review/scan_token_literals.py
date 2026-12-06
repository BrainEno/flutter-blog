# -*- coding: utf-8 -*-
"""复刻 test/unit/design/no_magic_numbers_test.dart 的扫描逻辑（Python 版）。

用途：
  1. 在没有 Flutter SDK 的环境里精确统计「设计令牌守卫若扩展扫描面会命中什么」；
  2. 修复前后的对照验收。

它不是仓库的门禁，门禁在 Dart 测试里；这里只是把同一条规则用另一种语言
写一遍，方便在没有 Dart 的机器上核对。规则必须与 Dart 版逐条对应。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB = os.path.join(ROOT, "lib")

NUMBER = r"[0-9]+(?:\.[0-9]+)?"

# 与 Dart 版 _patterns 一一对应（顺序即匹配顺序）。
BASE_PATTERNS = [
    (r"SizedBox\((?:width|height):", rf"SizedBox\s*\(\s*(?:width|height):\s*({NUMBER})"),
    (r"SizedBox.square(size:)", rf"SizedBox\.square\s*\(\s*size:\s*({NUMBER})"),
    (r"EdgeInsets.*(all|only|symmetric|fromLTRB)", rf"EdgeInsets(?:Geometry)?\.(?:all|only|symmetric|fromLTRB)\(([^)]*)\)"),
    (r"gap/spacing:", rf"\b(?:gap|spacing|runSpacing|crossAxisSpacing|mainAxisSpacing|space):\s*({NUMBER})"),
    (r"BorderSide(width:)", rf"BorderSide\([^)]*\bwidth:\s*({NUMBER})"),
]

# F-010 要求补上的扫描面。规则必须与 Dart 版逐条对应：正则写法、分组位置、
# 「只看第一个属性」的取舍都照抄，否则两边会各说各话。
NEW_PATTERNS = [
    (r"Icon(size:)", rf"\bIcon\s*\([^)]*?\bsize:\s*({NUMBER})"),
    (r"Container(width:)", rf"\bContainer\s*\([^)]*?\bwidth:\s*({NUMBER})"),
    (r"Container(height:)", rf"\bContainer\s*\([^)]*?\bheight:\s*({NUMBER})"),
    (r"Size(w,h)", rf"\bSize\s*\(\s*({NUMBER})\s*,\s*[0-9]+(?:\.[0-9]+)?\s*\)"),
    (r"withAlpha(N)", rf"\.withAlpha\s*\(\s*({NUMBER})\s*\)"),
    (r"withAlpha(ratio)", r"\.withAlpha\s*\(\s*\(\s*([0-9.]+)\s*\*\s*255\s*\)\s*\.toInt\(\)\s*\)"),
    (r"Divider(thickness:)", rf"\bDivider\s*\([^)]*?\bthickness:\s*({NUMBER})"),
    (r"Divider(height:)", rf"\bDivider\s*\([^)]*?\bheight:\s*({NUMBER})"),
]

NUM_RE = re.compile(NUMBER)


def dart_files():
    out = []
    for base, _dirs, names in os.walk(LIB):
        for n in names:
            if n.endswith(".dart"):
                p = os.path.join(base, n)
                out.append(os.path.relpath(p, ROOT).replace(os.sep, "/"))
    return sorted(out)


def strip_lines(src):
    """复刻 Dart 版：去掉整行注释与含 design-token-ok 的行。"""
    keep = []
    for line in src.split("\n"):
        if line.lstrip().startswith("//"):
            continue
        if "design-token-ok" in line:
            continue
        keep.append(line)
    return "\n".join(keep)


def scan(src, patterns):
    """返回 [(标签, 数字, 行号, 行文本)]。"""
    text = strip_lines(src)
    lines = text.split("\n")
    hits = []
    for label, rx in patterns:
        for m in re.finditer(rx, text):
            # Dart 版只读 group(1)：`_spacingLiterals` 遍历 `_number.allMatches(match.group(1)!)`。
            grp = m.group(1)
            if grp is None:
                continue
            for num in NUM_RE.finditer(grp):
                if float(num.group(0)) == 0:
                    continue
                ln = text.count("\n", 0, m.start()) + 1
                hits.append((label, num.group(0), ln, lines[ln - 1].strip()))
    return hits


def main():
    which = sys.argv[1] if len(sys.argv) > 1 else "all"
    pats = BASE_PATTERNS if which == "base" else (NEW_PATTERNS if which == "new" else BASE_PATTERNS + NEW_PATTERNS)
    total = 0
    by_label = {}
    for rel in dart_files():
        src = open(os.path.join(ROOT, rel), encoding="utf-8").read()
        hits = scan(src, pats)
        if not hits:
            continue
        print(f"\n{rel}")
        for label, num, ln, line in hits:
            print(f"   L{ln:<5} {label:<28} {num:<8} {line[:88]}")
            total += 1
            by_label[label] = by_label.get(label, 0) + 1
    print(f"\n=== 合计 {total} 处 ===")
    for k in sorted(by_label):
        print(f"  {k:<30} {by_label[k]}")


if __name__ == "__main__":
    main()
