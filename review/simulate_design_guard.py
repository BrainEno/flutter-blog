# -*- coding: utf-8 -*-
"""用 Python 模拟 test/unit/design/no_magic_numbers_test.dart 的判定。

这台机器上没有 Dart，所以门禁本身没法跑。这里把同一套规则、同一批样例、
同一份树重新算一遍，用来证明两件事：

  1. 每条规则都能看见自己的样例（反向断言成立）；
  2. 迁移之后，整棵树在这套规则下是 0。

Dart 版与这个脚本必须逐条对应：规则名、正则、分组位置都要一样。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NUMBER = r"[0-9]+(?:\.[0-9]+)?"

# (规则名, 正则) —— 与 Dart 版 _rules 一一对应。
RULES = [
    ("SizedBox width", r"SizedBox\s*\(\s*(?:width|height):\s*(" + NUMBER + ")"),
    ("SizedBox square", r"SizedBox\.square\s*\(\s*size:\s*(" + NUMBER + ")"),
    ("EdgeInsets", r"EdgeInsets(?:Geometry)?\.(?:all|only|symmetric|fromLTRB)\(([^)]*)\)"),
    (
        "named spacing",
        r"\b(?:gap|spacing|runSpacing|crossAxisSpacing|mainAxisSpacing|space):"
        r"\s*(" + NUMBER + ")",
    ),
    ("BorderSide width", r"BorderSide\([^)]*\bwidth:\s*(" + NUMBER + ")"),
    ("Icon size", r"\bIcon\s*\([^)]*?\bsize:\s*(" + NUMBER + ")"),
    ("Container width", r"\bContainer\s*\([^)]*?\bwidth:\s*(" + NUMBER + ")"),
    ("Container height", r"\bContainer\s*\([^)]*?\bheight:\s*(" + NUMBER + ")"),
    (
        "Size",
        r"\bSize\s*\(\s*(" + NUMBER + r")\s*,\s*[0-9]+(?:\.[0-9]+)?\s*\)",
    ),
    ("withAlpha", r"\.withAlpha\s*\(\s*(" + NUMBER + r")\s*\)"),
    (
        "withAlpha ratio",
        r"\.withAlpha\s*\(\s*\(\s*([0-9.]+)\s*\*\s*255\s*\)\s*\.toInt\(\)\s*\)",
    ),
    ("Divider height", r"\bDivider\s*\([^)]*?\bheight:\s*(" + NUMBER + ")"),
    ("Divider thickness", r"\bDivider\s*\([^)]*?\bthickness:\s*(" + NUMBER + ")"),
]

SAMPLES = {
    "SizedBox width": "const SizedBox(width: 8)",
    "SizedBox square": "const SizedBox.square(size: 8)",
    "EdgeInsets": "const EdgeInsets.all(8)",
    "named spacing": "const Wrap(spacing: 12)",
    "BorderSide width": "const BorderSide(width: 1)",
    "Icon size": "const Icon(Icons.close, size: 18)",
    "Container width": "const Container(width: 36)",
    "Container height": "const Container(height: 4)",
    "Size": "const Size(48, 48)",
    "withAlpha": "final c = scheme.onSurface.withAlpha(100);",
    "withAlpha ratio": "final c = scheme.onSurface.withAlpha((0.35 * 255).toInt());",
    "Divider height": "const Divider(height: 1)",
    "Divider thickness": "const Divider(thickness: 1)",
}

STRICT = ["core/design/", "core/common/widgets/", "core/theme/"]
NUM = re.compile(NUMBER)


def strip_lines(source):
    keep = []
    for line in source.split("\n"):
        if line.lstrip().startswith("//"):
            continue
        if "design-token-ok" in line:
            continue
        keep.append(line)
    return "\n".join(keep)


def literals_in(source, rules):
    text = strip_lines(source)
    total = 0
    for _name, rx in rules:
        for m in re.finditer(rx, text):
            for num in NUM.finditer(m.group(1)):
                if float(num.group(0)) != 0:
                    total += 1
    return total


def main():
    failures = []

    # 1. 反向断言：每条规则都能看见自己的样例。
    for name, rx in RULES:
        sample = SAMPLES.get(name)
        if sample is None:
            failures.append(f"规则 {name} 没有样例")
            continue
        if literals_in(sample, [(name, rx)]) == 0:
            failures.append(f"规则 {name} 看不见自己的样例：{sample}")
    if len(SAMPLES) != len(RULES):
        failures.append(f"样例 {len(SAMPLES)} 条、规则 {len(RULES)} 条，数量对不上")

    # 2. 整棵树：设计系统目录必须是 0。
    lib = os.path.join(ROOT, "lib")
    strict_offenders = []
    total = 0
    for base, _dirs, names in os.walk(lib):
        for name in names:
            if not name.endswith(".dart"):
                continue
            full = os.path.join(base, name)
            rel = os.path.relpath(full, lib).replace(os.sep, "/")
            source = open(full, encoding="utf-8").read()
            count = literals_in(source, RULES)
            if count:
                total += count
                print(f"  {rel}: {count}")
            if any(rel.startswith(p) for p in STRICT):
                if count:
                    strict_offenders.append(f"{rel} ({count})")
    if strict_offenders:
        failures.append(f"设计系统目录有字面量：{strict_offenders}")
    if total:
        failures.append(f"整棵树还有 {total} 处字面量")

    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1
    print(f"模拟通过：{len(RULES)} 条规则的反向断言都成立，整棵树 0 处字面量。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
