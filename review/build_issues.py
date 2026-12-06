# -*- coding: utf-8 -*-
"""从 review/issues.py 生成独立 issue Markdown 与一键提交页面。

产物：
  review/issues/F-0xx.md          每条现存问题 / 优化建议一个文件
  review/issues/README.md         索引
  review/submit.html              逐条打开 GitHub 新建页 / 复制正文的提交台
"""
import html
import json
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
见 [../submit.html](../submit.html) 与评审全文的「已有 issues 核查结果」一节。

## 生成方式

这些文件由 [../issues.py](../issues.py)（唯一事实来源）生成，
HTML 报告 [../report.html](../report.html) 与本目录共享同一份字段，
避免三处编号漂移。重新生成：`python3 review/build_report.py`。
"""


def build_submit(all_issues):
    cards = []
    for it in all_issues:
        link = prefilled_link(it["title"], it["body"], it["labels"])
        too_long = len(link) > MAX_URL
        slim = slim_link(it["title"], it["labels"])
        warn = (
            f'<p class="warn">完整预填链接 {len(link)} 字符，超过 6000 字符的稳妥上限，'
            f'可能被 GitHub 截断。<b>请优先用「精简链接」打开页面，再把「复制正文」的内容'
            f'粘贴进正文框</b>；或直接用完整链接（多数情况下仍可用）。</p>'
            f'<div class="actions"><a class="btn primary" href="{html.escape(slim)}" '
            f'target="_blank" rel="noopener">用精简链接打开（仅带标题与标签）</a></div>'
            if too_long
            else ""
        )
        cards.append(f"""
<details class="card">
  <summary>
    <span class="sev sev-{html.escape(it['sev'])}">{html.escape(it['sev'])}</span>
    <span class="iid">{html.escape(it['id'])}</span>
    <span class="ttl">{html.escape(it['title'])}</span>
  </summary>
  <div class="body">
    <div class="actions">
      <a class="btn primary" href="{html.escape(link)}" target="_blank" rel="noopener">一键预填充并打开 GitHub</a>
      <button class="btn" data-copy="title" data-id="{html.escape(it['id'])}">复制标题</button>
      <button class="btn" data-copy="body" data-id="{html.escape(it['id'])}">复制正文</button>
      <a class="btn" href="issues/{html.escape(it['id'])}.md" target="_blank" rel="noopener">查看 Markdown</a>
    </div>
    {warn}
    <pre>{html.escape(it['body'])}</pre>
  </div>
</details>""")

    ex_cards = []
    for ex in EXISTING:
        ex_cards.append(f"""
<details class="card">
  <summary>
    <span class="iid">#{ex['num']}</span>
    <span class="ttl">{html.escape(ex['title'])}</span>
    <span class="badge">{html.escape(ex['state'])}</span>
  </summary>
  <div class="body">
    <p><a href="{html.escape(ex['url'])}" target="_blank" rel="noopener">{html.escape(ex['url'])}</a></p>
    <h4>对照代码的判断依据</h4>
    <pre>{html.escape(ex['evidence'])}</pre>
    <h4>建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）</h4>
    <pre>{html.escape(ex['comment'])}</pre>
    <div class="actions">
      <button class="btn" data-copy="existing" data-target="{ex['num']}">复制评论文本</button>
      <a class="btn primary" href="{html.escape(ex['url'])}" target="_blank" rel="noopener">打开该 issue</a>
    </div>
  </div>
</details>""")

    data = {
        i["id"]: {"title": i["title"], "body": i["body"]} for i in all_issues
    }
    exdata = {str(x["num"]): x["comment"] for x in EXISTING}

    slots = {
        "cards": "\n".join(cards),
        "existing": "\n".join(ex_cards),
        "data": json.dumps(data, ensure_ascii=False),
        "exdata": json.dumps(exdata, ensure_ascii=False),
        "n": str(len(all_issues)),
    }
    out = TEMPLATE
    for k, v in slots.items():
        out = out.replace("{" + k + "}", v)
    return out


TEMPLATE = r"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>No Wave 评审 · issue 提交台</title>
<style>
:root{--bg:#f6f4ef;--panel:#fffdf8;--ink:#1a1714;--muted:#6b635a;--line:#e2ddd2;--accent:#c2410c;--accent-soft:#fdece3;--code:#f2efe8;--p1:#b3261e;--p2:#a16207;--p3:#3f6212}
html[data-theme="dark"]{--bg:#141210;--panel:#1d1a17;--ink:#ece7de;--muted:#a49b8f;--line:#302b26;--accent:#fb923c;--accent-soft:#2b1c12;--code:#211e1b;--p1:#f87171;--p2:#fbbf24;--p3:#a3e635}
@media (prefers-color-scheme: dark){html:not([data-theme="light"]){--bg:#141210;--panel:#1d1a17;--ink:#ece7de;--muted:#a49b8f;--line:#302b26;--accent:#fb923c;--accent-soft:#2b1c12;--code:#211e1b;--p1:#f87171;--p2:#fbbf24;--p3:#a3e635}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.7 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif}
.wrap{max-width:960px;margin:0 auto;padding:16px 16px 70px}
h1{font-size:22px;margin:8px 0 4px}
h2{font-size:18px;margin:34px 0 8px;padding-bottom:6px;border-bottom:2px solid var(--line)}
h4{font-size:13px;color:var(--muted);margin:14px 0 4px}
p{color:var(--muted);font-size:13.5px}
.topbar{display:flex;gap:10px;align-items:center;flex-wrap:wrap;margin-bottom:8px}
.topbar a{color:var(--accent);text-decoration:none;font-size:13px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:12px;margin:10px 0;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.06)}
.card>summary{cursor:pointer;padding:12px 14px;display:flex;gap:10px;align-items:flex-start;flex-wrap:wrap;list-style:none}
.card>summary::-webkit-details-marker{display:none}
.card>summary:hover{background:var(--code)}
.ttl{font-weight:600;flex:1 1 320px}
.card .body{padding:0 14px 14px;border-top:1px solid var(--line)}
.sev{font-size:11px;font-weight:800;padding:2px 7px;border-radius:6px;color:#fff}
.sev-P0{background:#7f1d1d}.sev-P1{background:var(--p1)}.sev-P2{background:var(--p2)}.sev-P3{background:var(--p3)}
.sev-P2,.sev-P3{color:#221c14}
html[data-theme="dark"] .sev-P2,html[data-theme="dark"] .sev-P3{color:#141210}
.iid{font:700 12px/1.7 ui-monospace,Menlo,monospace;color:var(--accent)}
.badge{font-size:11px;padding:2px 9px;border-radius:99px;border:1px solid var(--line);color:var(--muted)}
.btn{font:inherit;font-size:13px;padding:6px 12px;border-radius:8px;border:1px solid var(--line);background:var(--panel);color:var(--ink);cursor:pointer;text-decoration:none;display:inline-block}
.btn:hover{border-color:var(--accent);color:var(--accent)}
.btn.primary{background:var(--accent);border-color:var(--accent);color:#fff}
.actions{display:flex;gap:8px;flex-wrap:wrap;margin:10px 0}
pre{background:var(--code);border:1px solid var(--line);border-radius:10px;padding:12px 14px;overflow:auto;max-height:520px;font:12.5px/1.65 ui-monospace,Menlo,monospace;white-space:pre-wrap;word-break:break-word}
.warn{background:#fef3c7;color:#78350f;padding:8px 10px;border-radius:8px;font-size:13px}
html[data-theme="dark"] .warn{background:#78350f;color:#fde68a}
.note{background:var(--accent-soft);border:1px solid color-mix(in srgb,var(--accent) 30%,transparent);border-radius:10px;padding:10px 14px;font-size:13.5px}
.toast{position:fixed;left:50%;transform:translateX(-50%);bottom:26px;background:var(--ink);color:var(--bg);padding:9px 18px;border-radius:99px;font-size:13.5px;opacity:0;pointer-events:none;transition:opacity .2s;z-index:99}
.toast.on{opacity:.96}
</style>
</head>
<body>
<div class="wrap">
  <div class="topbar">
    <a href="../report.html">← 返回完整评审报告</a>
    <a href="issues/README.md">issue 清单索引</a>
    <button class="btn" id="themeBtn">◐ 切换主题</button>
  </div>
  <h1>issue 提交台</h1>
  <p>共 {n} 条：F-001 ~ F-022 是**现存问题**，B-001 ~ B-006 是**未来优化建议**。</p>
  <div class="note">
    <b>标签可能尚未在仓库中创建。</b>一键预填链接会带上建议标签；若 GitHub 拒绝该标签，
    请先不填标签提交——正文里已写明建议标签。<br>
    <b>对已有 issue：</b>GitHub 无法用链接预填评论，也无法自动关闭 issue，
    因此本页面只提供「打开链接 + 复制评论文本」，不声称能自动完成这两件事。<br>
    <b>链接过长时：</b>预填链接超过 6000 字符会被截断，这类条目会自动显示提示，
    请改用「复制正文」。
  </div>

  <h2>现存问题与优化建议</h2>
  {cards}

  <h2>已有 issue 核查（打开链接 + 复制评论）</h2>
  {existing}
</div>
<div class="toast" id="toast"></div>
<script>
const DATA = {data};
const EX = {exdata};
const btn = document.getElementById('themeBtn');
let saved = null;
try { saved = localStorage.getItem('nw-theme'); } catch (e) {}
if (saved) document.documentElement.setAttribute('data-theme', saved);
function prefersDark() {
  try {
    return !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
  } catch (e) {
    return false;
  }
}
btn.addEventListener('click', () => {
  const cur = document.documentElement.getAttribute('data-theme');
  const isDark = cur ? cur === 'dark' : prefersDark();
  const next = isDark ? 'light' : 'dark';
  document.documentElement.setAttribute('data-theme', next);
  try { localStorage.setItem('nw-theme', next); } catch (e) {}
});
const toast = document.getElementById('toast');
let tt;
function say(m){toast.textContent=m;toast.classList.add('on');clearTimeout(tt);tt=setTimeout(()=>toast.classList.remove('on'),1900);}
async function copy(t){
  try{ if(navigator.clipboard&&window.isSecureContext){await navigator.clipboard.writeText(t);return true;} }catch(e){}
  try{ const ta=document.createElement('textarea');ta.value=t;ta.style.position='fixed';ta.style.opacity='0';document.body.appendChild(ta);ta.select();const ok=document.execCommand('copy');document.body.removeChild(ta);return ok; }catch(e){return false;}
}
document.addEventListener('click', async (ev) => {
  const b = ev.target.closest('button[data-copy]');
  if(!b) return;
  let text='';
  if(b.dataset.copy==='title') text=(DATA[b.dataset.id]||{}).title||'';
  else if(b.dataset.copy==='body') text=(DATA[b.dataset.id]||{}).body||'';
  else if(b.dataset.copy==='existing') text=EX[b.dataset.target]||'';
  const ok=await copy(text);
  say(ok?'已复制到剪贴板':'复制失败，请手动选择文本复制');
});
</script>
</body>
</html>
"""


if __name__ == "__main__":
    os.makedirs(OUT_DIR, exist_ok=True)
    all_issues = ISSUES + BACKLOG
    for it in all_issues:
        link = prefilled_link(it["title"], it["body"], it["labels"])
        write_clean(os.path.join(OUT_DIR, f"{it['id']}.md"), issue_md(it, link))
    write_clean(os.path.join(OUT_DIR, "README.md"), build_index(all_issues))
    write_clean(os.path.join(HERE, "submit.html"), build_submit(all_issues))
    print(f"wrote {len(all_issues)} issue files -> {OUT_DIR}")
    print("wrote submit.html")
