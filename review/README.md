# No Wave（flutter-blog）代码评审 · 产出索引

> 评审日期：2026-12-06 ｜ 分支 `arena/cecaa323-flutter-blog`（基于 `main@274cdf74`）
> ｜ 22 条现存问题 + 6 条未来优化建议

这一份评审的全部产出都在 `review/` 目录下，全部是 Markdown。评审的读者是人
或 Agent，而 Markdown 可以被 diff、被搜索、被逐条引用——一份自包含的 HTML
页面做不到这三件事里的任何一件，却是这些产物里最难维护的一份。

## 主要交付物

| 交付物 | 内容 |
| --- | --- |
| [REVIEW.md](REVIEW.md) | 评审全文：项目全貌、五类重点扫描、8 个常规维度与评分总览、28 条问题、路线图、术语表、附录与局限 |
| [issues/README.md](issues/README.md) | 28 个独立 issue Markdown（F-001~F-022、B-001~B-006）的索引，含一键预填链接 |
| [issues/](issues/) | 每条一个文件，含证据、影响、方案、工作量、待确认项与验收标准 |
| [existing-issues.md](existing-issues.md) | 已有 6 条 open issue 的核查依据与建议评论文本 |
| [comments/](comments/) | 评审过程中对已提交 issue 的修正记录 |
| [issue_map.json](issue_map.json) | 评审 issue 编号到 GitHub issue 号（418–445）的映射 |
| [issues.py](issues.py) | issue 数据的唯一事实来源 |

## 最严重的 3 个问题

| 编号 | 严重度 | 问题 |
| --- | --- | --- |
| [F-010](issues/F-010.md) | P1 | 设计令牌守卫的扫描面比规则窄：`Icon(size:)`、`Container(w/h)`、`Size()`、`withAlpha()`、`Divider(thickness:)` 全部漏网 |
| [F-017](issues/F-017.md) | P2 | `docs/troubleshooting.md` 引用了从未存在过的 `.github/workflows/flutter-test.yml` 与三个不存在的 job 名 |
| [F-019](issues/F-019.md) | P2 | 「本机文章库」整条功能（16 个文件、独立路由、无后端时的默认入口）没进 README 功能表与 `docs/features.md` |

## 需要开发者确认

这 5 个问题各有一条 issue，「待确认项」一节写明了要问什么、为什么需要问。
这里只列索引，方便一眼看完：

- **F-012** — 私信角标是近似值、服务端无全局未读计数，界面上如何表达？需产品决定。
- **F-017** — 当前 CI 确实不设 `PUB_HOSTED_URL`：这是有意还是遗漏？
- **F-006 / F-009** — 13 处比例式透明度的语义分组、`Divider(height: 1)` 是否等同 `hairline`，需设计确认。
- **F-008** — 哪些常量算「配置」、哪些算「组件自身参数」，需一份封闭清单。
- **F-016** — 设置页将来是否需要第二处 `AppThemeMode → ThemeMode` 转换？

## 复算

评审结论里可复算的数字都有脚本：

- 重复度（14-gram 相同窗口数）：`python3 review/similarity.py`
- 令牌与硬编码字面量扫描：`python3 review/scan_token_literals.py`
- 守卫测试的模拟推演：`python3 review/simulate_design_guard.py`

把评审结论开成 GitHub issue 用 `python3 review/open_issues.py`——28 条已经
全部开完（编号 418–445，见 [issue_map.json](issue_map.json)），脚本按映射
跳过已存在的条目，重跑是 no-op；`--dry-run` 只打印将要创建的内容。

## 局限

沙箱无 Flutter / Dart SDK，`flutter test` / `analyze` / `format` 均未执行；
仓库自带的 CI 门禁脚本与 Python 测试已实跑通过。逐条局限与全部假设见
[REVIEW.md](REVIEW.md) 的「局限与假设」一节。
