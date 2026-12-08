# -*- coding: utf-8 -*-
"""从 review/issues.py 生成独立 issue Markdown。

产物：
  review/issues/F-0xx.md          每条现存问题 / 优化建议一个文件
  review/issues/B-0xx.md
  review/issues/README.md         索引
  review/existing-issues.md       已有 issue 的核查依据与建议评论文本

只生成 Markdown。评审产物的读者是人或 Agent，而 Markdown 可以被 diff、
被搜索、被逐条引用；一个自包含的 HTML 页面做不到这三件事里的任何一件，
却是这些产物里最难维护的一份。
"""
import os
import sys
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from issues import ISSUES, BACKLOG, EXISTING  # noqa: E402

REPO = "BrainEno/flutter-blog"
NEW_ISSUE_BASE = f"https://github.com/{REPO}/issues/new"
MAX_URL = 6000

OUT_DIR = os.path.join(HERE, "issues")
EXISTING_MD_PATH = os.path.join(HERE, "existing-issues.md")


def prefilled_link(title, body, labels):
    params = [("title", title), ("body", body)]
    for lab in labels:
        params.append(("labels", lab))
    qs = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
    return f"{NEW_ISSUE_BASE}?{qs}"


def slim_link(title, labels):
    """只带标题与标签的精简链接：正文靠「复制正文」再粘贴。

    完整预填链接在正文较长时会超过 6000 字符（GitHub 会截断），
    所以对超长条目同时给一个总是可用的精简链接。
    """
    params = [("title", title)]
    for lab in labels:
        params.append(("labels", lab))
    qs = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
    return f"{NEW_ISSUE_BASE}?{qs}"


def write_clean(path, text):
    """写文件前把「只有空白字符的行」清成空行。

    模板是缩进的多行字符串，拼接后容易留下只含空格的空行。浏览器不在乎，
    但 `git diff --check` 会把它们报成 trailing whitespace，于是 CI 的空白
    检查在评审产物上失败。只清空白行、不动有内容的行。
    """
    cleaned = "\n".join("" if line.strip() == "" else line for line in text.split("\n"))
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(cleaned)
    return cleaned


def issue_md(it, link):
    existing = f"\n**关联已有 issue**：{it.get('existing')}\n" if it.get("existing") else ""
    slim = slim_link(it["title"], it["labels"])
    if len(link) > MAX_URL:
        submit = (
            f"## 提交方式\n\n"
            f"完整预填链接长度 **{len(link)} 字符**，超过 6000 字符的稳妥上限，"
            f"可能被 GitHub 截断。\n"
            f"请优先用下面的**精简链接**（只带标题与标签），再把「正文」段落复制粘贴进去：\n\n"
            f"- [精简链接：打开 GitHub 新建页（仅标题 + 标签）]({slim})\n"
            f"- [完整预填链接（较长，可能被截断）]({link})\n"
            f"- 或：复制下方「正文」段落，粘贴到 [新建 issue 页面]({NEW_ISSUE_BASE})。"
        )
    else:
        submit = (
            f"## 提交方式\n\n"
            f"- [一键预填充并打开 GitHub 新建页]({link})\n"
            f"- 或：复制下方「正文」段落，粘贴到 [新建 issue 页面]({NEW_ISSUE_BASE})。\n\n"
            f"预填链接长度：{len(link)} 字符。"
        )
    return f"""# {it['id']} · {it['title']}

| 字段 | 值 |
| --- | --- |
| 编号 | {it['id']} |
| 类别 | {it['cat']} |
| 类型 | {it['kind']} |
| 严重程度 | {it['sev']} |
| 置信度 | {it['conf']} |
| 建议标签 | {', '.join(f'`{x}`' for x in it['labels'])} |
{existing}
> 说明：`{it['sev']}` 与「置信度」已在 GitHub issue 正文里写明；标签可能尚未在仓库中创建，
> 提交时若 GitHub 不接受，可先不填标签，正文末行已重复列出建议标签。

---

{it['body']}

---

{submit}

### 正文（纯文本，便于复制）

```
{it['body']}
```
"""


def build_index(all_issues):
    rows = []
    for it in all_issues:
        link = prefilled_link(it["title"], it["body"], it["labels"])
        fname = f"{it['id']}.md"
        rows.append(
            f"| {it['id']} | {it['sev']} | {it['cat']} | {it['kind']} | "
            f"[{fname}]({fname}) | [{it['title']}]({link}) |"
        )
    return f"""# 评审产出的 issue 清单

共 {len(all_issues)} 条：F-001 ~ F-022 是**现存问题**，B-001 ~ B-006 是
**未来优化方向与最佳实践建议**（两者严格区分，不混在一起）。

- 每条一个独立 Markdown 文件，可单独阅读、直接粘贴进 GitHub。
- 「一键预填」列的链接已带上标题、正文与建议标签。
- 建议标签可能尚未在仓库中创建；若 GitHub 不接受，先留空标签，正文里已写明。

| 编号 | 严重度 | 类别 | 类型 | 文件 | 一键提交 |
| --- | --- | --- | --- | --- | --- |
{chr(10).join(rows)}

## 已有 issue 的处理方式

GitHub 无法用链接预填评论，也无法自动关闭 issue。对仓库里已存在的 6 条 open
issue，本次评审**只提供「打开链接 + 复制好评论文本」**，不声称能自动关闭或评论。
核查依据与建议评论文本见 [../existing-issues.md](../existing-issues.md)，
判断摘要见评审全文的「已有 issue 核查结果」一节。

## 生成方式

这些文件由 [../issues.py](../issues.py)（唯一事实来源）生成，
评审全文 [../REVIEW.md](../REVIEW.md) 的 issue 段落与本目录共享同一份字段，
避免三处编号漂移。重新生成：`python3 review/build_issues.py`。
"""


def build_existing():
    """已有 issue 的核查依据与建议评论文本。

    这一节以前只存在于 HTML 提交台里。HTML 不是能被 diff、被搜索、被逐条
    引用的产物，所以同样的内容落成 Markdown：核查依据与评论文本各自成为
    可复制的代码块，评论文本可以直接粘进 GitHub 的评论框。
    """
    blocks = []
    for ex in EXISTING:
        blocks.append(
            f"""## #{ex['num']} · {ex['title']}

| 字段 | 值 |
| --- | --- |
| 状态 | {ex['state']} |
| 链接 | {ex['url']} |
| 建议标签 | {', '.join(f'`{x}`' for x in ex['labels']) if ex['labels'] else '（无）'} |

### 对照代码的判断依据

```
{ex['evidence']}
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
{ex['comment']}
```
"""
        )
    return f"""# 已有 issue 的核查结果

仓库里已存在的 {len(EXISTING)} 条 open issue，本次评审逐条对照当前代码给出
状态判断与建议。GitHub 无法用链接预填评论，也无法自动关闭 issue，因此这里
只提供**文本**：判断依据与建议评论各一个代码块，复制即可。

判断摘要见 [REVIEW.md](REVIEW.md) 的「已有 issue 核查结果」一节。

{chr(10).join(blocks)}"""


if __name__ == "__main__":
    os.makedirs(OUT_DIR, exist_ok=True)
    all_issues = ISSUES + BACKLOG
    for it in all_issues:
        link = prefilled_link(it["title"], it["body"], it["labels"])
        write_clean(os.path.join(OUT_DIR, f"{it['id']}.md"), issue_md(it, link))
    write_clean(os.path.join(OUT_DIR, "README.md"), build_index(all_issues))
    write_clean(EXISTING_MD_PATH, build_existing())
    print(f"wrote {len(all_issues)} issue files -> {OUT_DIR}")
    print(f"wrote {EXISTING_MD_PATH}")
