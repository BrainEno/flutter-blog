# -*- coding: utf-8 -*-
"""把 review/issues.py 的 28 条评审结论开成 GitHub issue。

用法：
    python3 review/open_issues.py            # 创建全部缺失的 issue
    python3 review/open_issues.py --dry-run  # 只打印将要创建的内容

已创建的条目会记录在 review/issue_map.json，重复运行不会重复开。
"""
import argparse
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from issues import ISSUES, BACKLOG  # noqa: E402

REPO = "BrainEno/flutter-blog"
MAP_PATH = os.path.join(HERE, "issue_map.json")

HEADER = """> **来源**：No Wave 代码评审（{branch}，基于 `main@{base}`）。
> 评审结论已逐条核对源码，全部结论标注了文件路径与行号；无法确认的部分写在
> 正文「待确认项」里。
> 评审编号 `{iid}`，仓库内对应清单见 `review/issues/README.md`。

"""

FOOTER = """
---

<details>
<summary>评审元信息</summary>

| 字段 | 值 |
| --- | --- |
| 评审编号 | `{iid}` |
| 类别 | {cat} |
| 类型 | {kind} |
| 严重程度 | **{sev}** |
| 置信度 | {conf} |
| 建议标签 | {labels} |

</details>
"""


def load_map():
    if not os.path.exists(MAP_PATH):
        return {}
    with open(MAP_PATH, encoding="utf-8") as fh:
        return json.load(fh)


def save_map(m):
    with open(MAP_PATH, "w", encoding="utf-8") as fh:
        json.dump(m, fh, ensure_ascii=False, indent=2, sort_keys=True)


def body_for(it, branch, base):
    labels = ", ".join(f"`{x}`" for x in it["labels"])
    text = HEADER.format(branch=branch, base=base, iid=it["id"]) + it["body"]
    text += FOOTER.format(
        iid=it["id"],
        cat=it["cat"],
        kind=it["kind"],
        sev=it["sev"],
        conf=it["conf"],
        labels=labels,
    )
    return text


def gh(args):
    proc = subprocess.run(
        ["gh"] + args, capture_output=True, text=True, cwd=os.path.dirname(HERE)
    )
    return proc


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--branch", default="arena/cecaa323-flutter-blog")
    ap.add_argument("--base", default="274cdf74cc8ce7af9d00735695e093b47df1b5a0")
    ap.add_argument("--only", default="", help="逗号分隔的编号，只处理这些")
    args = ap.parse_args()

    only = {x.strip() for x in args.only.split(",") if x.strip()}
    mapping = load_map()
    todo = [it for it in ISSUES + BACKLOG if not only or it["id"] in only]

    print(f"待处理 {len(todo)} 条；已记录 {len(mapping)} 条")
    for it in todo:
        body = body_for(it, args.branch, args.base)
        if it["id"] in mapping:
            print(f"  跳过 {it['id']}（已存在 #{mapping[it['id']]}）")
            continue
        if args.dry_run:
            print(f"  [dry] {it['id']}  {it['title'][:70]}")
            print(f"         正文 {len(body)} 字符，标签 {it['labels']}")
            continue
        proc = gh(
            [
                "issue",
                "create",
                "--repo",
                REPO,
                "--title",
                it["title"],
                "--body",
                body,
                "--label",
                ",".join(it["labels"]),
            ]
        )
        if proc.returncode != 0:
            print(f"  失败 {it['id']}: {proc.stderr.strip()[:300]}")
            continue
        url = proc.stdout.strip().splitlines()[-1]
        num = url.rstrip("/").split("/")[-1]
        mapping[it["id"]] = int(num)
        save_map(mapping)
        print(f"  创建 {it['id']} -> #{num}")

    if not args.dry_run:
        save_map(mapping)
        print(f"\n完成，已记录 {len(mapping)} 条：{MAP_PATH}")


if __name__ == "__main__":
    main()
