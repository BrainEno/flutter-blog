# -*- coding: utf-8 -*-
"""评审产出的 issue 数据（单一事实来源）。

`review/issues/*.md` 与 `REVIEW.md` 的 issue 段落都由这里生成，编号与
GitHub 预填链接共用同一份字段，避免三处编号漂移。

字段：
  id        编号（F-001 …）
  title     issue 标题
  sev       严重程度 P0/P1/P2/P3
  cat       类别（重点五类 / 功能 / 健壮性 / 可维护性 / 可观测性 / 安全 / 性能 / 流程 / 文档）
  kind      类型（Bug / 隐患 / 遗留清理 / 重构 / 优化建议 / 最佳实践建议）
  conf      置信度（已确认 / 较可能 / 待确认）
  labels    建议标签
  body      issue 正文（Markdown）
  existing  关联的已有 issue（编号或链接），None 表示无
"""

ISSUES = [
    {
        "id": "F-001",
        "title": "[P2][ui-consistency] lib/features 仍有 75 处原生 Material 行动组件（28 个文件），与设计系统规范冲突",
        "sev": "P2",
        "cat": "一致性",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["ui-consistency", "tech-debt", "P2"],
        "existing": "#373",
        "body": """## 背景

`docs/design-system.md` 规定「一个业务动作是一个 `NoWaveButton`」，确认框走
`showNoWaveConfirmDialog`。#373 已经把这条规范变成守卫
（`test/unit/design/component_usage_guard_test.dart`），但守卫采取的是**冻结**
策略：它把当时的存量（75 处 / 28 个文件）逐文件记账，只保证「不许再涨」。
#373 的关闭评论里明确写着：「若要把迁移单独立项，直接从预算表取即可」。

本条就是这个「从预算表取」的立项。

## 证据（守卫自己的口径，逐文件）

| 文件 | 计数 | 明细 |
| --- | --- | --- |
| `features/messages/presentation/pages/message_participants_sheet.dart` | 9 | AlertDialog×2, TextButton×3, FilledButton×4 |
| `features/blog/presentation/comments/comment_edit_dialog.dart` | 8 | AlertDialog×2, TextButton×6 |
| `features/blog/presentation/editor/notion_import_sheet.dart` | 7 | TextButton×3, OutlinedButton×3, FilledButton×1 |
| `features/blog/presentation/editor/editor_cover_field.dart` | 4 | TextButton×4 |
| `features/blog/presentation/pages/publish_queue_page.dart` | 4 | TextButton×4 |
| 其余 23 个文件 | 各 1–3 | 见守卫的 `budget` 表 |

合计 **75 处 / 28 个文件**：`TextButton` 55、`FilledButton` 8、`OutlinedButton` 5、
`AlertDialog` 7。`ElevatedButton` 为 0（守卫已把它钉在 0）。

## 影响

- 规范说「业务动作是 `NoWaveButton`」，但代码里 55 个 `TextButton` 并不是。
  `NoWaveButton` 额外携带三件 `TextButton` 给不了的东西：`isLoading`（保留标签
  宽度并把点击报成不可用）、`onPressed: null`（保持 48pt 目标而不重排一行）、
  `semanticLabel`（在一排同名动作里消歧）。
- 读屏用户在「消息参与者面板」「评论编辑对话框」「Notion 导入面板」这几处
  听到的按钮没有语义标签，靠位置猜。
- 守卫的预算表按文件记账，**迁移必须逐文件降行**；没有迁移排期时，这张表会
  一直是一张「已知不一致」的清单。

## 建议方案

按文件从大到小分批迁移，每批一个 PR：

1. `message_participants_sheet.dart`（9）与 `comment_edit_dialog.dart`（8）
   —— 这两处的 `AlertDialog` 改 `showNoWaveConfirmDialog`，是收益最高的一批。
2. `notion_import_sheet.dart`（7）、`publish_queue_page.dart`（4）、
   `editor_cover_field.dart`（4）。
3. 其余 23 个文件。

每批同时做三件事：换组件、在守卫的 `budget` 里删掉或降低该文件的那一行、
把改动写进 `docs/design-system.md` 的「已知缺口」小节（现在那里写的是
「75/28 与分项数字」）。

**不要**为了让它变绿而抬高预算行；守卫的失败信息本身会告诉你正确的做法。

## 工作量

**L**。75 处 / 28 个文件，按「一个 PR 一个文件或一个相邻文件组」估算约 8–12 个 PR。
每处迁移的机械成本不高（换组件 + 调参数），但每批都要跑 `flutter test` 并把守卫
预算表降一行，且 `AlertDialog` → `showNoWaveConfirmDialog` 会带来文案与布局变化，
需要逐页核对。
## 待确认项

1. 迁移顺序是否按「文件处数从多到少」推进，还是按「用户可见度」推进？
   （建议按后者：消息参与者面板与评论编辑对话框是读屏用户最常遇到的两个。）
2. 迁移后 `TextButton` 是否仍需保留？若保留，需在 `docs/design-system.md` 写明
   「什么情况下允许用原生 `TextButton`」，否则会变成第二条绕过路径。
3. 迁移过程中是否允许出现视觉差异（如按钮高度变化）？若不允许，需要在迁移前
   先补视觉基线（见 B-004）。
## 验收标准

- [ ] 守卫的 `budget` 表里不再有 `lib/features/**` 的条目，或剩余条目均带
      一条「为什么这里不能用 NoWaveButton」的书面理由。
- [ ] 每迁移一处，对应文件的 `budget` 行在同一个 commit 里被删除或降低。
- [ ] `docs/design-system.md` 的「已知缺口」小节与守卫统计的数字一致。
- [ ] `flutter analyze --fatal-infos`、`flutter test --coverage`、
      `dart format` 三关全绿，覆盖率不降。

## 相关文件

- `test/unit/design/component_usage_guard_test.dart`（守卫与预算表）
- `docs/design-system.md`（组件清单与「已知缺口」）
- 关闭的 #373（守卫本身，本条是它的存量迁移立项）

**建议标签**：`ui-consistency`, `tech-debt`, `P2`
""",
    },
    {
        "id": "F-002",
        "title": "[P2][ui-consistency] 共享组件目录一分为二，lib/core/common/widgets 下 3 个控件未进设计系统清单",
        "sev": "P2",
        "cat": "一致性",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["ui-consistency", "documentation", "P2"],
        "existing": "#366",
        "body": """## 背景

仓库里有两处「共享控件」目录：

- `lib/core/design/components/` —— 22 个 `NoWave*` 组件（另有 `design/cover/` 1 个、
  `design/motion/` 1 个）；
- `lib/core/common/widgets/` —— 9 个控件（`NoWaveActionRow`、`NoWaveAvatar`、
  `NoWaveMasthead`、`NoWaveMenuGroup`、`NoWaveSectionHeading`、`NoWaveStatus`、
  `NoWaveWordmark`、`LanguageMenuButton`、`ThemeToggleButton`）。

`docs/design-system.md` 的组件表把两处都列了（第 244 行起），但
`test/unit/core/docs_contract_test.dart` 的「每个设计组件都在清单里」这条断言
**只扫 `lib/core/design/components`**：

```dart
final components = Directory(
  'lib/core/design/components',
).listSync().whereType<File>();
```

结果是 `lib/core/common/widgets/` 里有 3 个控件在清单里找不到：

- `language_menu_button.dart`
- `no_wave_wordmark.dart`
- `theme_toggle_button.dart`

## 影响

- 「新增共享控件时该放哪、清单怎么更新」没有机器答案：放进
  `core/design/components` 会被清单门禁追着跑，放进 `core/common/widgets`
  门禁看不见。Agent（人或模型）会两个都试，于是清单规则事实上不存在。
- `docs/design-system.md` 是「客户端长什么样的唯一入口」（该文档第 1 段原话）。
  3 个控件不在里面，读者就不知道它们存在，更不知道 `ThemeToggleButton` 的
  48pt 方形点击区和 `NoWaveWordmark` 的双字体字标是设计决定。

## 证据

- `docs/design-system.md:244` 写明「`lib/core/common/widgets/`（既有编辑式组件）」，
  随后的组件表覆盖 6 个 `NoWave*`，但没有 `LanguageMenuButton`、
  `NoWaveWordmark`、`ThemeToggleButton`。
- `test/unit/core/docs_contract_test.dart:113-125`（`every design component is
  catalogued`）只遍历 `lib/core/design/components`。

## 建议方案

两件事，二选一或都做：

1. **给清单门禁补上第二个目录**：把 `docs_contract_test.dart` 的扫描改成
   `lib/core/design/components` + `lib/core/common/widgets`，并给这 3 个控件
   补上清单行（名称、文件路径、一句话用途、与 `NoWave*` 的关系）。
2. **或者合并目录**：把 `lib/core/common/widgets/` 的 9 个控件并入
   `lib/core/design/components/`，只保留一处「共享控件」的家。
   代价是 `no_magic_numbers_test.dart` 的 `strict` 列表要同步调整。

倾向 1：改动小，不动 import 路径，且能立刻把 3 个漏网控件纳管。

## 工作量

**S**。改 `docs_contract_test.dart` 的扫描目录（加 `lib/core/common/widgets`）、
给 3 个控件补清单行、给断言补一条「扫描能看到第二个目录」的反向断言——
约 1 个 PR，半天到一天。
## 待确认项

1. 是否同时执行方案 2（合并两个共享控件目录）？合并会动 9 个控件的 import 路径，
   成本从 S 升到 M，并影响 `no_magic_numbers_test.dart` 的 `strict` 列表。
2. `LanguageMenuButton` 与 `ThemeToggleButton` 不带 `NoWave` 前缀，是否要一并改名？
   改名会让本条从 S 升到 M。
## 验收标准

- [ ] `docs/design-system.md` 的组件表覆盖 `lib/core/common/widgets/` 下的
      全部 9 个控件。
- [ ] `docs_contract_test.dart` 的目录扫描同时覆盖两个目录，且有一条断言
      证明扫描能看到 `lib/core/common/widgets`（防止门禁再次静默失效）。
- [ ] 断言消息里写明「新增共享控件请放在 X 目录并更新本表」。

## 相关文件

- `test/unit/core/docs_contract_test.dart`
- `docs/design-system.md`
- `lib/core/common/widgets/`（9 个控件）

**建议标签**：`ui-consistency`, `documentation`, `P2`
""",
    },
    {
        "id": "F-003",
        "title": "[P3][tech-debt] 目录命名与层级不统一：usecase/usecases、bloc/blocs、repository/repositories、user 下双 bloc 根",
        "sev": "P3",
        "cat": "一致性",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["tech-debt", "P3"],
        "existing": None,
        "body": """## 证据

同一层级的概念在仓库里有两种拼法，Agent 找文件时只能靠猜：

| 概念 | 两种拼法 | 出现位置 |
| --- | --- | --- |
| use case | `usecase`（2 处） | `lib/core/usecase`、`lib/features/blog/domain/usecase` |
| | `usecases`（2 处） | `lib/features/auth/domain/usecases`、`lib/features/user/domain/usecases` |
| bloc | `bloc`（10 处） | `features/auth/presentation/bloc`、`features/messages/presentation/bloc`、`features/notifications/presentation/bloc`、`features/user/bloc`、`features/user/presentation/bloc`、`features/blog/presentation/blocs/{blog_by,blog_search,blog_upload,category_articles,tag_articles}/bloc` |
| | `blocs`（1 处） | `features/blog/presentation/blocs` |
| repository | `repository`（1 处） | `lib/features/auth/domain/repository`（4 个文件） |
| | `repositories`（9 处） | 其余全部 feature |

另外两处层级不齐：

- `lib/features/user/` 下有**两个** bloc 根：`user/bloc/`（`user_edit_bloc.dart`
  等 3 个文件）和 `user/presentation/bloc/`（author / author_relationships /
  author_search）。前者是状态管理，却不在 presentation 层下。
- `features/blog/presentation/blocs/` 下面，5 个 bloc 各自多一层 `bloc/` 子目录
  （`blog_by/bloc/`、`blog_search/bloc/`、`blog_upload/bloc/`、
  `category_articles/bloc/`、`tag_articles/bloc/`），另外 9 个
  （`blog/`、`blog_liked/`、`blog_viewer/`、`categories/`、`comment/`、
  `offline_library/`、`publish_queue/`、`recycle_bin/`、`related_articles/`）
  是平铺的。两种深度指向同一种东西。

## 影响

- 对人是「找文件多花几秒」；对 Agent 是**可测量的额外误判**：模型被问
  「新增一个 usecase 放哪」时，仓库给不出唯一答案，它会新建第三个目录。
- `user/bloc/` 在 feature 根而不是 `presentation/` 下，读代码的人会以为
  `user_edit_bloc` 不属于 UI 层。

## 建议方案

只做**改名与移动，不改代码逻辑**，并一次性做完（分批会制造更长的混乱期）：

1. `lib/features/blog/domain/usecase/` → `usecases/`；`lib/core/usecase/` →
   `lib/core/usecases/`。
2. `lib/features/auth/domain/repository/` → `repositories/`。
3. `lib/features/blog/presentation/blocs/` → `bloc/`，并把 5 个多一层
   `bloc/` 的子目录拍平，与另外 9 个一致。
4. `lib/features/user/bloc/` → `lib/features/user/presentation/bloc/user_edit/`。

改完在 `AGENTS.md` 或 `docs/architecture.md` 里写一句目录约定（例如
「每个 feature 固定 `data/{datasources,models,repositories}`、
`domain/{entities,repositories,usecases}`、`presentation/{bloc,pages,widgets}`」），
并加一条 CI 断言检查目录名的白名单。

## 工作量

**M–L**。纯改名与移动，不改代码逻辑，但会触及全仓的 import 路径
（估算 100+ 文件、200+ 条 import），并需要一次 `flutter analyze` 全量验证。
建议一个 PR 做完一类概念（usecase / repository / bloc），共 3–4 个 PR，
中途不留「两种拼法并存」的半成品状态。
## 待确认项

1. 是否接受一次性重命名的 diff 规模？拆分 PR 会让中间态的目录树同时存在两种拼法，
   与本条的目的相反。
2. `lib/features/user/bloc/` 移到 `presentation/bloc/` 之后，是否需要保留
   `user_edit` 这一层子目录（与 `author` / `author_relationships` / `author_search` 平级）？
3. 是否同时把目录约定写成一条 CI 断言（白名单式）？本条若不写，下次还会漂。
## 验收标准

- [ ] 全仓不再同时存在 `usecase`/`usecases`、`bloc`/`blocs`、
      `repository`/`repositories`。
- [ ] `features/blog/presentation/blocs/` 下每个 bloc 的文件深度一致。
- [ ] `lib/features/user/` 下只有一个 bloc 根，且在 `presentation/` 之下。
- [ ] 有一条 CI 检查（或一条文档约定 + 一条扫描测试）阻止新的别名目录出现。
- [ ] `flutter analyze --fatal-infos` 与 `flutter test` 全绿。

## 相关文件

- `lib/features/blog/domain/usecase/`、`lib/features/auth/domain/usecases/`
- `lib/features/auth/domain/repository/`
- `lib/features/blog/presentation/blocs/`
- `lib/features/user/bloc/`、`lib/features/user/presentation/bloc/`

**建议标签**：`tech-debt`, `P3`
""",
    },
    {
        "id": "F-004",
        "title": "[P3][ui-consistency] 标签与分类标签各自手写 TextButton + 48×48 点击区与焦点洗色，绕开 NoWavePressable",
        "sev": "P3",
        "cat": "一致性",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["ui-consistency", "tech-debt", "P3"],
        "existing": "#373",
        "body": """## 证据

`lib/core/design/components/no_wave_pressable.dart` 是仓库里唯一的「可按压面」
组件：它统一了按下时的下沉（`NoWaveMotion.pressScale`）、焦点洗色
（`NoWaveOpacity.focusAlpha`）、悬停洗色（`NoWaveOpacity.hoverAlpha`）与
行尾箭头前移（`NoWaveSizes.arrowNudge`），并且在开启「减少动效」时自动退化
（`NoWaveMotionPolicy`）。

但两个标签控件各自手写了同一段「Material TextButton + 手写样式」：

- `lib/features/blog/presentation/widgets/article_tag_label.dart:74-90`
- `lib/features/blog/presentation/widgets/article_category_label.dart:79-96`

两者都是：

```dart
child: TextButton(
  onPressed: handler,
  style: TextButton.styleFrom(
    foregroundColor: foreground,
    minimumSize: const Size(48, 48),          // ← 见 F-005
    alignment: AlignmentDirectional.centerStart,
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const RoundedRectangleBorder(),
  ),
  child: chip,
),
```

## 影响

- 这两个控件是**点击区域最容易被质疑**的地方（标签短、点击区大），而它们
  没有接 `NoWavePressable`，所以按下时没有下沉、没有箭头前移，和仓库其它可点
  行（`NoWaveActionRow`、文章卡片）手感不一致。
- 焦点/悬停洗色也由这两个控件自己承担；仓库里 13 处 `withAlpha(...)` 字面量
  有 2 处就在这里（见 F-006）。

## 建议方案

- 把两个标签控件的「可点外壳」抽成一个共享组件（例如
  `lib/core/design/components/no_wave_inline_action.dart`），统一
  48pt 目标、`shrinkWrap` 的 `tapTargetSize` 与 `Semantics(button: true)`；
  样式差异（分类是实心角标、标签是描边 chip）留在各自的 `plate` 里。
- 若决定接 `NoWavePressable`，需要先确认 `shrinkWrap` 的点击区语义不会与
  `NoWavePressable` 的默认行为冲突（它在 `AnimatedScale` 里包住整个 child）。

## 工作量

**S–M**。抽一个共享组件（约 60 行）+ 迁移两个调用点 + 两个 widget 测试。
若决定直接改用 `NoWavePressable` 而不是新建组件，则工作量相同但要额外确认
点击区语义，收益更高。
## 待确认项

1. 是新建 `no_wave_inline_action.dart`，还是直接改用现成的 `NoWavePressable`？
   后者复用度更高，但 `NoWavePressable` 默认会包 `AnimatedScale`，
   与这两个控件的 `shrinkWrap` 点击区语义可能冲突。
2. 分类标签的实心角标与标签的描边 chip 是否应共用同一个外壳？
   （建议共用外壳、样式留在各自的 `plate` 里。）
## 验收标准

- [ ] 标签与分类标签的可点外壳来自同一个共享组件。
- [ ] 该组件里的 48pt 目标读 `NoWaveSizes.tapTarget`，不写字面量。
- [ ] 两个控件在 320dp 宽 + 2× 字号下不换行错位，且读屏能念出按钮语义。
- [ ] 迁移后守卫 `component_usage_guard_test.dart` 的对应预算行被删除。

## 相关文件

- `lib/features/blog/presentation/widgets/article_tag_label.dart`
- `lib/features/blog/presentation/widgets/article_category_label.dart`
- `lib/core/design/components/no_wave_pressable.dart`

**建议标签**：`ui-consistency`, `tech-debt`, `P3`
""",
    },
    {
        "id": "F-005",
        "title": "[P2][tech-debt] 3 处固定点击区尺寸表达式绕过 NoWaveSizes.tapTarget（2 处 Size(48, 48) + 1 处 math.max(48.0, …)）；令牌守卫的正则看不到它",
        "sev": "P2",
        "cat": "硬编码",
        "kind": "隐患",
        "conf": "已确认",
        "labels": ["tech-debt", "P2"],
        "existing": "#294",
        "body": """## 证据

`NoWaveSizes.tapTarget = 48.0`（`lib/core/design/design_tokens.dart`）是仓库里
唯一的最小点击区令牌。全仓共 18 处 `minimumSize:`，其中 **15 处**读这个令牌，
**3 处**把 48 写死（含 2 处完全写死、1 处写死下限）：

- `lib/features/blog/presentation/widgets/article_tag_label.dart:82`
  → `minimumSize: const Size(48, 48),`
- `lib/features/blog/presentation/widgets/article_category_label.dart:87`
  → `minimumSize: const Size(48, 48),`
- `lib/core/common/widgets/theme_toggle_button.dart:36`
  → `minimumSize: Size(math.max(48.0, width), math.max(48.0, height)),`

第三处的语义与前两处不同：它不是把尺寸钉死，而是取「内容尺寸」与「48」的
较大值——写死的是**下限**，实际尺寸会随内容变。但下限 48.0 同样绕过了令牌，
改动最小点击区时它不会跟着变，所以计入本条。

## 为什么会漏过去

`test/unit/design/no_magic_numbers_test.dart` 的 `_patterns` 只覆盖 5 种写法：

```dart
RegExp(r'SizedBox\s*\(\s*(?:width|height):\s*([0-9]+(?:\.[0-9]+)?)'),
RegExp(r'SizedBox\.square\s*\(\s*size:\s*([0-9]+(?:\.[0-9]+)?)'),
RegExp(r'EdgeInsets(?:Geometry)?\.(?:all|only|symmetric|fromLTRB)\(([^)]*)\)'),
RegExp(r'\b(?:gap|spacing|runSpacing|crossAxisSpacing|mainAxisSpacing|space):\s*([0-9]+(?:\.[0-9]+)?)'),
RegExp(r'BorderSide\([^)]*\bwidth:\s*([0-9]+(?:\.[0-9]+)?)'),
```

`Size(48, 48)` 一个都不匹配。守卫的 `ceiling = 0` 仍然是绿的，所以这不是
「守卫坏了」，而是**守卫的扫描面比规则窄**。

## 影响

点击区是可达性底线（Material 的 48dp）。令牌的存在意义是「一处改、全局改」；
三处写死意味着将来要改最小点击区时，这三处会被漏掉。影响面不大（当前数值
恰好一致），但这类漂移正是长期项目里最难发现的那一类。

## 建议方案

1. 前两处改成 `const Size(NoWaveSizes.tapTarget, NoWaveSizes.tapTarget)`；
   第三处改成 `Size(math.max(NoWaveSizes.tapTarget, width), math.max(NoWaveSizes.tapTarget, height))`。
2. **同时给守卫补规则**（这是关键，否则下一个 `Size(...)` 还会漏）：
   在 `_patterns` 里加
   `RegExp(r'Size\(\s*([0-9]+(?:\.[0-9]+)?)\s*,\s*([0-9]+(?:\.[0-9]+)?)\s*\)')`
   和 `RegExp(r'\bminimumSize:\s*(?:const\s+)?Size\.\w+\([^)]*\)')` 之类，
   或者单独加一条断言「`minimumSize` 的第一个参数必须是 `NoWaveSizes.tapTarget`」。
   注意 `math.max(48.0, …)` 这种形状正则同样匹配不到，需要一并覆盖。

## 工作量

**S**。改 3 处 + 给守卫补 1–2 条正则 + 补反向断言，约 1 个 PR、半天。
不含视觉回归（数值不变，理论上不需要，但 `theme_toggle_button` 的下限表达
改动后值得跑一次真机确认）。
## 待确认项

1. `theme_toggle_button.dart:36` 的 `math.max(48.0, width)` 是「下限」而非
   「固定尺寸」——把它和另外两处一起改，是**统一写法**而不是统一数值；
   是否接受这个读法上的差异？（本条按「3 处固定 48」计数。）
2. `NoWaveSizes.tapTarget = 48.0` 是否就是全仓库唯一的点击区标准？
   若将来可能出现 44dp / 56dp 两档，这条应该改为「新增档位」而不是替换。
## 验收标准

- [ ] 全仓不再出现 `Size(48, 48)` 形式的点击区字面量，`math.max(48.0, …)` 也不再出现。
- [ ] 守卫里有一条新断言覆盖 `minimumSize` / `Size(w, h)` 形状，且有
      「扫描能看到自己」的反向断言（照仓库既有写法：
      `expect(offendersIn('...'), hasLength(1))`）。
- [ ] `flutter test test/unit/design/no_magic_numbers_test.dart` 通过。

## 相关文件

- `lib/features/blog/presentation/widgets/article_tag_label.dart:82`
- `lib/features/blog/presentation/widgets/article_category_label.dart:87`
- `lib/core/common/widgets/theme_toggle_button.dart:36`
- `lib/core/design/design_tokens.dart`（`NoWaveSizes.tapTarget`）
- `test/unit/design/no_magic_numbers_test.dart`（`_patterns`）

**建议标签**：`tech-debt`, `P2`
""",
    },
    {
        "id": "F-006",
        "title": "[P2][tech-debt] 20 处透明度字面量绕过 NoWaveOpacity 令牌（7 处裸整数 + 13 处比例式），其中 4 处数值与已有令牌完全相同；另有 1 处 withAlpha(0) 是复位、不计入",
        "sev": "P2",
        "cat": "硬编码",
        "kind": "隐患",
        "conf": "已确认",
        "labels": ["tech-debt", "P2"],
        "existing": "#294",
        "body": """## 证据

`NoWaveOpacity`（`lib/core/design/design_tokens.dart`）定义了 5 个透明度：
`dividerAlpha=100`、`focusAlpha=55`、`hoverAlpha=25`、`disabledAlpha=97`、
`skeletonAlpha=28`。全仓 `NoWaveOpacity.*` 被引用 20 次。

全仓共 41 处 `withAlpha(`，其中 **20 处**读 `NoWaveOpacity.*` 令牌，
**21 处**写了字面量：7 处是裸整数、13 处是 `(0.x * 255).toInt()` 形式、
1 处是复位用的 `0`。其中前两类合计 **20 处**是真正的「绕过令牌」，
复位那一处另算（见下）。

### 裸整数（7 处，全部是「有含义的透明度」）

| 位置 | 字面量 | 对应令牌 |
| --- | --- | --- |
| `lib/features/blog/presentation/offline_library/offline_library_article_tile.dart:49` | 100 | = `NoWaveOpacity.dividerAlpha` |
| `lib/features/blog/presentation/offline_library/offline_library_article_tile.dart:68` | 55 | = `NoWaveOpacity.focusAlpha` |
| `lib/features/blog/presentation/offline_library/offline_library_article_tile.dart:69` | 25 | = `NoWaveOpacity.hoverAlpha` |
| `lib/features/blog/presentation/widgets/article_reader_header.dart:147` | 55 | = `NoWaveOpacity.focusAlpha` |
| `lib/features/blog/presentation/offline_library/offline_library_article_tile.dart:198` | 130 | **无令牌** |
| `lib/features/blog/presentation/widgets/blog_card.dart:201` | 130 | **无令牌** |
| `lib/features/blog/presentation/widgets/article_category_label.dart:60` | 38 | **无令牌** |

### 复位（1 处，**不算绕过令牌**）

| 位置 | 字面量 | 说明 |
| --- | --- | --- |
| `lib/features/blog/presentation/viewer/reader_app_bar.dart:81` | 0 | 语义是「完全透明」，是颜色复位而非某个视觉档位 |

这一处与上面 7 处性质不同：`withAlpha(0)` 不表达任何视觉档位，仓库里也没有
对应的 `NoWaveOpacity` 令牌（现有 5 个令牌都是非 0 值）。把它算进「绕过
令牌」会虚增问题数量，因此本条只统计前 7 处 + 13 处比例式 = **20 处**真正
的绕过；第 21 处只作为「守卫规则的例外说明」列出。

### 比例形式（13 处）

- `lib/features/blog/presentation/editor/editor_category_selector.dart:63,65,66`
  → 0.7 / 0.6 / 0.4
- `lib/features/blog/presentation/editor/editor_tag_selector.dart:34,35,37,38`
  → 0.7 / 0.6 / 0.4
- `lib/features/blog/presentation/editor/editor_cover_field.dart:129,130,132,133`
  → 0.6 / 0.8 / 0.3 / 0.15
- `lib/features/blog/presentation/editor/cover_crop_page.dart:377,389`
  → 0.35 / 0.85

（注：编辑器之外的 13 处里，`editor_cover_field.dart:129,130` 的 0.6 / 0.8 与
`editor_tag_selector.dart:34,35` 的 0.7 / 0.7 属于「chip 描边 / 底色」，
`editor_category_selector.dart:63,65,66` 的 0.7 / 0.6 / 0.4 属于同一族，
两组数值完全重叠——这是 F-006 建议新增语义化令牌时最直接的依据。）

## 影响

- 55 / 25 / 100 三个数值**与已有令牌完全相同**，却写在字面量里（合计 4 处
  调用点：`100`×1、`55`×2、`25`×1）。令牌改了，这几处不变——正是「改一处就要
  改很多处」的典型形态。
- `130`（卡片顶边分隔线）出现 2 次、`38`（分类角标底色）出现 1 次且都没有令牌，
  属于「重复出现的魔法值」。
- 比例写法（`(0.7 * 255).toInt()`）比令牌更难读，且仓库里同一条视觉规则在
  `editor_category_selector` 与 `editor_tag_selector` 两处各写一遍。

## 建议方案

1. 把 55 / 25 / 100 的 4 处调用点换成 `NoWaveOpacity.focusAlpha` /
   `hoverAlpha` / `dividerAlpha`。
2. 为 130 与 38 在 `NoWaveOpacity` 里补两个语义化名字（例如
   `ruleOnSurfaceAlpha`、`badgeFillAlpha`），并把两处 `130` 换成它。
3. 把 13 处比例形式收敛成令牌（例如 `scrimAlpha` / `chipBorderAlpha` /
   `chipFillAlpha` / `scrimStrongAlpha` / `dimAlpha`）。
4. `withAlpha(0)` 保持不变，并在守卫规则里把 `0` 作为显式例外（与
   `no_magic_numbers_test.dart` 把 `0` 视为「复位而非度量」的处理保持一致）。
5. **给守卫补规则**：`no_magic_numbers_test.dart` 的 `_patterns` 加
   `RegExp(r'withAlpha\(\s*\(?[0-9.]+')`，并对
   `withAlpha((0.x * 255).toInt())` 这种多行/带表达式的写法也覆盖；
   规则需要显式放过 `withAlpha(0)`。

## 工作量

**M**。7 处裸整数替换 + 13 处比例式收敛成令牌 + 新增 2–3 个 `NoWaveOpacity`
成员 + 补守卫规则 + 亮/暗两套主题下的视觉回归。令牌新增还要同步
`docs/design-system.md` 的 token 表（`docs_contract_test.dart` 会检查）。
## 待确认项

1. 13 处比例式的语义分组由谁定？现有 0.7 / 0.6 / 0.4 / 0.35 / 0.3 / 0.15 / 0.8 / 0.85
   分属「chip 描边」「chip 底色」「遮罩」「弱化」等不同意图，但同一数值在
   `editor_category_selector` 与 `editor_tag_selector` 各写一遍——
   合并成几个令牌需要设计者确认命名与语义边界。
2. `130` 与 `38` 这两个没有对应令牌的数值，语义名应该叫什么？
   本条暂用 `ruleOnSurfaceAlpha` / `badgeFillAlpha` 作为示例，需要设计确认。
3. `withAlpha(0)` 是否确认保留为唯一的复位例外？
## 验收标准

- [ ] `lib/` 下 `withAlpha(` 的参数全部是 `NoWaveOpacity.*`，或唯一的复位值 `0`。
- [ ] `NoWaveOpacity` 新增的令牌在 `docs/design-system.md` 的 token 表里有
      一行（`docs_contract_test.dart` 的「每个令牌都被描述」断言会检查）。
- [ ] 守卫有一条新断言覆盖 `withAlpha`，且有反向断言证明它能看见。
- [ ] 视觉不变：亮/暗两种主题下，文章卡片分隔线、分类角标、编辑器 chip
      的描边与底色与改动前一致（截图或 widget 测试断言）。

## 相关文件

- `lib/core/design/design_tokens.dart`（`NoWaveOpacity`）
- `lib/features/blog/presentation/offline_library/offline_library_article_tile.dart`
- `lib/features/blog/presentation/widgets/article_reader_header.dart`
- `lib/features/blog/presentation/widgets/blog_card.dart`
- `lib/features/blog/presentation/widgets/article_category_label.dart`
- `lib/features/blog/presentation/editor/editor_{category,tag}_selector.dart`
- `lib/features/blog/presentation/editor/editor_cover_field.dart`
- `lib/features/blog/presentation/editor/cover_crop_page.dart`
- `lib/features/blog/presentation/viewer/reader_app_bar.dart`（复位 0，不计入绕过数）
- `test/unit/design/no_magic_numbers_test.dart`

**建议标签**：`tech-debt`, `P2`
""",
    },
    {
        "id": "F-007",
        "title": "[P3][tech-debt] 8 处图标尺寸字面量 + 3 处头像尺寸字面量，其中 5 处数值等于已有的 NoWaveIconSize 令牌",
        "sev": "P3",
        "cat": "硬编码",
        "kind": "隐患",
        "conf": "已确认",
        "labels": ["tech-debt", "P3"],
        "existing": "#294",
        "body": """## 证据

`NoWaveIconSize` 定义了 4 档：`inline=18`、`row=20`、`action=22`、
`display=48`。全仓 `NoWaveIconSize.*` 被引用 29 次。

同时有 **8 处** `Icon(..., size: <字面量>)`：

| 位置 | 字面量 | 对应令牌 |
| --- | --- | --- |
| `features/blog/presentation/comments/comment_composer.dart:67` | 18 | = `inline` |
| `features/blog/presentation/comments/comment_composer.dart:73` | 18 | = `inline` |
| `features/blog/presentation/editor/article_conflict_review_sheet.dart:353` | 20 | = `row` |
| `features/blog/presentation/offline_library/offline_library_article_tile.dart:153` | 20 | = `row` |
| `features/user/presentation/pages/edit_user_info_page.dart:349` | 20 | = `row` |
| `features/user/presentation/pages/author_page.dart:276` | 16 | 无令牌 |
| `features/user/presentation/pages/edit_user_info_page.dart:334` | 60 | 无令牌 |
| `features/blog/presentation/editor/editor_cover_field.dart:158` | 55 | 无令牌 |

另有 **3 处 `NoWaveAvatar(size: <字面量>)`**（头像直径，不是图标尺寸，
但属于同一类「尺寸写死」）：

| 位置 | 字面量 |
| --- | --- |
| `features/messages/presentation/pages/message_participants_sheet.dart:390` | 40 |
| `features/user/presentation/pages/author_relationships_page.dart:123` | 48 |
| `features/user/presentation/pages/author_search_page.dart:280` | 48 |

特别值得指出：`offline_library_article_tile.dart:153` 画的是
`Icons.arrow_forward, size: 20`，而 `lib/core/design/components/no_wave_pressable.dart:138`
画的**同一个箭头**用的是 `Icon(Icons.arrow_forward, size: NoWaveIconSize.row)`。
同一个图标、同一个尺寸，一个读令牌一个写死。

## 影响

改动图标尺寸档位时，这 5 处（`18`×2、`20`×3）不会跟着变，出现「同一种图标在
不同页面大小不同」的视觉不一致——这是用户能直接看见的差异。

## 建议方案

1. 把 5 处等于已有令牌的改成读 `NoWaveIconSize.inline` / `row`。
2. 对 16 / 55 / 60 三个没有令牌的图标尺寸，先判断它们是不是「新的档位」：
   - `60`（`edit_user_info_page.dart:334`）与头像尺寸同族，更像属于
     `NoWaveSizes` 而不是 `NoWaveIconSize`；
   - `55` 是空态图片占位（`editor_cover_field.dart:158`）；
   - `16` 是 `Icons.mail_outline` 的行内小图标。
   建议为「头像直径」「行内小图标」补 1–2 个新档位，而不是就地写死。
3. 三处 `NoWaveAvatar(size:)` 同样处理：48 出现了两次（作者关系页与作者搜索页），
   40 出现在消息参与者面板，属于「同一个组件在不同页面尺寸不同」。
4. 守卫补规则：`no_magic_numbers_test.dart` 的 `_patterns` 加
   `RegExp(r'\bIcon\([^)]*\bsize:\s*[0-9]')`（或更宽的
   `\bsize:\s*[0-9]` 匹配，但要注意 `NoWaveTypeScale` 与 `NoWaveIconSize`
   的同名参数，需按调用点区分）。

## 工作量

**S**。8 处 `Icon(size:)` + 3 处 `NoWaveAvatar(size:)` = 11 处替换，
加令牌表同步与一个视觉回归。半天到一天。
## 待确认项

1. `16`（`Icons.mail_outline` 行内小图标）、`55`（封面空态占位）、
   `60`（编辑页大图标）这三个数值是否值得新增档位？
   本条倾向于「新增 1–2 个语义档位」而不是继续写死，但需要设计者确认。
2. 头像直径 `40`（消息参与者面板）与 `48`（作者关系页、作者搜索页）不一致，
   是刻意区分场景还是历史遗留？
## 验收标准

- [ ] `lib/` 下不再有 `Icon(..., size: <数字>)`。
- [ ] 新增的图标/尺寸档位在 `docs/design-system.md` 的 token 表里有对应行。
- [ ] 守卫覆盖 `Icon(size:)` 形状，并有反向断言。
- [ ] 视觉回归：文章卡片、离线书库条目、评论输入框、作者页的图标大小与
      改动前一致。

## 相关文件

- `lib/core/design/design_tokens.dart`（`NoWaveIconSize`）
- `lib/core/design/components/no_wave_pressable.dart:138`（正确写法参照）
- `lib/features/blog/presentation/comments/comment_composer.dart`
- `lib/features/blog/presentation/offline_library/offline_library_article_tile.dart`
- `lib/features/user/presentation/pages/author_{page,relationships_page,search_page}.dart`
- `lib/features/user/presentation/pages/edit_user_info_page.dart`
- `test/unit/design/no_magic_numbers_test.dart`

**建议标签**：`tech-debt`, `P3`
""",
    },
    {
        "id": "F-008",
        "title": "[P2][tech-debt] 26 个「页大小 / 行上限」常量仍散落在 lib/features（另有 1 个非限制类宽度常量与 1 个 core 常量），违反 AGENTS.md 的「唯一归宿」约定",
        "sev": "P2",
        "cat": "硬编码",
        "kind": "遗留清理",
        "conf": "已确认",
        "labels": ["tech-debt", "P2"],
        "existing": "#295",
        "body": """## 背景

`AGENTS.md` 写得很明确：

> Configured values have one home (#295): … a page size or row cap lives in
> `lib/core/config/app_limits.dart`; a route pattern or navigation location
> lives in `lib/router/route_paths.dart`. Call sites read the constant.

#295 建立了这个约定，并把**超时**与**路由**搬完了。但**页大小 / 行上限**这一类
存量并没有搬：`lib/core/config/app_limits.dart` 里只有 6 个分页/上限常量
（`blogCacheMaxRows`、`readingHistoryPageSize`、`notificationPageSize`、
`notificationMaxPageSize`、`conversationPageSize`、`messagePageSize`），
而仓库里另有 **26 个**同类「页大小 / 行上限」常量散在 `lib/features/**`
（另有 1 个在 `lib/core/utils/diagnostics_report.dart`）。

`lib/features/**` 里顶层 `const int/double` 一共 **27 个**，其中 **26 个**
确实是「页大小 / 行上限 / 数量上限」类常量（属于 `AppLimits` 的语义范围），
剩下 1 个是 `_focusSwitchInBarMinWidth = 280`
（`lib/features/blog/presentation/editor/editor_app_bar.dart:20`）——
它是编辑器里切换按钮的**最小宽度**，属于组件自身布局参数，不是配置项。
把它算进「应搬进 `AppLimits`」会误导，所以下文清单里单列。

## 证据（清单）

| 文件 | 常量 |
| --- | --- |
| `features/blog/data/datasources/blog_remote_data_source.dart:176,181,184,188` | `_kListLimit=100`、`_kEditionsPerLocaleLimit=50`、`_kTagLookupPages=5`、`_kRelatedLimit=6` |
| `features/blog/data/datasources/nowave_article_codec.dart:32` | `_kMaxBlockTextLength=20000` |
| `features/blog/domain/author_articles_paging.dart:9,16` | `kAuthorPageSize=20`、`kAuthorPopularMaxOffset` |
| `features/blog/domain/authoring/article_markdown.dart:37,38` | `_maxListItems=100`、`_maxCodeLanguageLength=50` |
| `features/blog/domain/category_paging.dart:6,12` | `kCategoryPageSize=20`、`kCategoryListLimit=100` |
| `features/blog/domain/entities/category_ref.dart:8` | `kMaxArticleCategories=20` |
| `features/blog/domain/repositories/featured_shelf_repository.dart:8` | `kFeaturedShelfCapacity=20` |
| `features/blog/domain/repositories/taxonomy_admin_repository.dart:10,14` | `kTaxonomyDescriptionLimit=2000`、`kTaxonomySlugLimit=300` |
| `features/blog/domain/tag_paging.dart:6` | `kTagPageSize=20` |
| `features/blog/domain/usecase/get_all_blogs.dart:36,45` | `kBlogPageSize=10`、`kPopularFeedMaxOffset=10000` |
| `features/blog/domain/usecase/search_blogs.dart:8` | `kMaxSearchResults=50` |
| `features/blog/presentation/blocs/blog_search/bloc/blog_search_bloc.dart:11` | `kMaxSearchQueryLength=50` |
| `features/blog/presentation/editor/editor_summary_field.dart:6,10` | `articleSummaryMaxLength=2000`、`_counterVisibleFrom=1800` |
| `features/user/domain/entities/author_relationship.dart:5` | `maxAuthorRelationshipResults=100` |
| `features/user/domain/entities/author_search_result.dart:29,35,41` | `maxAuthorSearchResults=100`、`maxAuthorSearchOffset=100000`、`maxAuthorSearchQueryLength=100` |
| `core/utils/diagnostics_report.dart:13` | `kDiagnosticsExportMaxEntries=100` |

**非限制类（不属于 `AppLimits` 语义，但同样顶在 `lib/features`）**

| 文件 | 常量 | 说明 |
| --- | --- | --- |
| `features/blog/presentation/editor/editor_app_bar.dart:20` | `_focusSwitchInBarMinWidth=280` | 编辑器切换按钮的最小宽度，属于组件布局参数 |

## 影响

- **漂移风险是真实的**：`kCategoryPageSize=20`、`kTagPageSize=20`、
  `kAuthorPageSize=20` 三处各自定义「一页多少」。服务端改口径时，改一处漏两处
  就会出现「分类页 20 条、标签页 20 条、作者页 10 条」这种不对称。
- `AppLimits` 自己的注释写着「Ports (repository and store interfaces) and their
  implementations read the same constant, so a default can never drift between
  the two sides of an override」——这个保证只对已经搬进去的 6 个常量成立。
- Agent 读 `AGENTS.md` 会以为「新增上限写 `app_limits.dart`」，但看到 26 个
  先例，会跟着先例写——**先例比规则更有说服力**。

## 建议方案

分两步，不要一次性大搬家：

1. **先立门禁**（低成本、高收益）：加一条扫描测试，禁止在
   `lib/features/**` 里出现顶层 `const int <名字> = <数字>` 形式的
   分页/上限常量——用一个明确的前缀白名单（例如 `k*PageSize`、`*Limit`、
   `*Max*`）来判定「这是一个上限」。已有存量先记账成冻结预算，只降不升。
   （可直接照抄 `component_usage_guard_test.dart` 的「冻结预算」写法。）
2. **再逐个搬家**：把服务端口径类的（`_kListLimit`、`kFeaturedShelfCapacity`、
   `kTaxonomyDescriptionLimit`…）搬进 `AppLimits`；纯本地的（摘要字数
   `articleSummaryMaxLength`、计数阈值 `_counterVisibleFrom`）可以留在原地；
   `_focusSwitchInBarMinWidth` 这类**布局宽度**应明确归入「组件自身参数」，
   并在 `AGENTS.md` 里写明「哪些属于 AppLimits、哪些属于组件自身」。

## 工作量

**L**。26 个限制类常量分批搬进 `AppLimits`，加 1 条扫描测试（冻结预算），
加 `AGENTS.md` 的封闭清单。建议按「先立门禁，再分 3–4 批搬运」推进，
总工作量估算 5–8 个 PR。
## 待确认项

1. 哪些常量属于「配置」（`AppLimits`）、哪些属于「组件自身参数」？
   本条列出了 26 个限制类常量与 1 个非限制类宽度常量
   （`_focusSwitchInBarMinWidth`），但「摘要字数上限」这类是否算配置，
   需要 owner 给一份封闭清单。
2. 门禁的白名单前缀（`k*PageSize` / `*Limit` / `*Max*`）会不会误伤将来
   合法的组件常量？是否需要一份「例外写法」的说明？
3. `lib/core/utils/diagnostics_report.dart` 的那 1 个是否一并搬？
## 验收标准

- [ ] `AGENTS.md` 的「Configured values have one home」小节给出一份**封闭
      清单**：哪些常量属于 `AppLimits`，哪些属于组件自身参数。
- [ ] 一条扫描测试阻止新的分页/上限常量出现在 `lib/features/**`；
      存量以冻结预算记账。
- [ ] 搬运过的常量在 `AppLimits` 里有对应条目，且 `docs/architecture.md` 的
      相关段落仍然成立。
- [ ] 行为不变：现有断言里出现的数字（例如 `kCategoryPageSize`）全部保持
      原值，`flutter test` 全绿。

## 相关文件

- `AGENTS.md`（「Configured values have one home」小节）
- `lib/core/config/app_limits.dart`
- `test/unit/core/config/app_config_test.dart`
- 关闭的 #295（建立了约定，本条是它的存量尾巴）

**建议标签**：`tech-debt`, `P2`
""",
    },
    {
        "id": "F-009",
        "title": "[P3][tech-debt] 10 处 Divider(height: 1) 与 1 处 thickness: 1 绕过 NoWaveStroke.hairline",
        "sev": "P3",
        "cat": "硬编码",
        "kind": "隐患",
        "conf": "已确认",
        "labels": ["tech-debt", "P3"],
        "existing": "#294",
        "body": """## 证据

`NoWaveStroke.hairline = 1.0`（分隔线、输入框边框、角标描边）与
`NoWaveStroke.focus = 2.0` 是仓库唯一的线宽令牌，全仓 `NoWaveStroke.*` 被引用
43 次。

但有 **10 处 `Divider(height: 1)`** 与 **1 处 `thickness: 1`** 写字面量：

- `lib/core/common/widgets/no_wave_menu_group.dart:41-44`
  → `Divider(height: 1, thickness: 1, color: ...)`（同一处两处字面量）
- `lib/features/blog/presentation/editor/notion_export_sheet.dart:190`
  → `const Divider(height: 1),`
- `lib/features/blog/presentation/editor/notion_import_sheet.dart:515`
  → `const Divider(height: 1),`
- `lib/features/blog/presentation/pages/categories_page.dart:200`
  → `const Divider(height: 1),`
- `lib/features/messages/presentation/pages/message_inbox_page.dart:226`
  → `const Divider(height: 1),`
- `lib/features/notifications/presentation/pages/notification_inbox_page.dart:203`
  → `const Divider(height: 1),`
- `lib/features/user/presentation/pages/author_page.dart:282`
  → `const Divider(height: 1),`
- `lib/features/user/presentation/pages/author_relationships_page.dart:160`
  → `const Divider(height: 1),`
- `lib/features/user/presentation/pages/author_search_page.dart:323`
  → `const Divider(height: 1),`
- `lib/features/user/presentation/widgets/user_media_picker_sheet.dart:223`
  → `const Divider(height: 1),`

注意 `no_wave_menu_group.dart` 那处是**同一个控件里一半用令牌、一半用字面量**：
`color` 用 `NoWaveOpacity.dividerAlpha`，`height`/`thickness` 写 1。

## 影响

`Divider(height: 1)` 的 `height` 是分隔线**占位高**（不是线宽），严格说不等于
`hairline`（线宽）；但 `thickness: 1` 确实就是线宽。两者都写死，将来统一
「分隔线占位高」或「线宽」时，这些页面会不一致。

## 建议方案

1. `thickness: 1` → `NoWaveStroke.hairline`。
2. `Divider(height: 1)` 的「占位高 1」建议在 `NoWaveSizes` 里补一个
   `dividerSlot = 1.0`（或直接改用 `NoWaveStroke.hairline`，取决于设计意图
   ——**这一点需要设计者确认**：1dp 的分隔线槽位在 Material 里是刻意的，
   不是 hairline 的同义词）。
3. 守卫补规则：`RegExp(r'\bDivider\(\s*height:\s*[0-9]')` 与
   `RegExp(r'\bthickness:\s*[0-9]')`。

## 工作量

**S**。10 处 `Divider(height:)` + 1 处 `thickness:` 替换 + 补守卫规则，
约 1 个 PR、半天。视觉回归需要覆盖 10 个页面（分隔线位置与粗细）。
## 待确认项

1. `Divider(height: 1)` 的 1 是**占位高**，与 `NoWaveStroke.hairline`（线宽）
   不是同一个概念——是否新增一个 `NoWaveSizes.dividerSlot = 1.0`，
   还是设计上就认为二者等价？（本条按「不等价、需要设计者确认」写。）
2. `no_wave_menu_group.dart` 那处颜色已用令牌、尺寸用字面量，是否作为
   其它 9 处的改造样板先行落地？
## 验收标准

- [ ] `lib/` 下不再有 `Divider(height: <数字>)` 与 `thickness: <数字>`。
- [ ] 新增的分隔线尺寸令牌在 `docs/design-system.md` 的 token 表里有对应行。
- [ ] 视觉不变：上述 10 处分隔线的位置与粗细与改动前一致。

## 相关文件

- `lib/core/design/design_tokens.dart`（`NoWaveStroke`）
- `lib/core/common/widgets/no_wave_menu_group.dart`
- `lib/features/blog/presentation/editor/notion_{export,import}_sheet.dart`
- `lib/features/blog/presentation/pages/categories_page.dart`
- `lib/features/user/presentation/pages/author{,_relationships,_search}_page.dart`
- `lib/features/user/presentation/widgets/user_media_picker_sheet.dart`

**建议标签**：`tech-debt`, `P3`
""",
    },
    {
        "id": "F-010",
        "title": "[P1][ci] 设计令牌守卫的扫描面比规则窄：Icon(size:)、Container(w/h)、Size()、withAlpha()、Divider(thickness:) 全部漏网",
        "sev": "P1",
        "cat": "硬编码",
        "kind": "最佳实践建议",
        "conf": "已确认",
        "labels": ["ci", "tests", "tech-debt", "P1"],
        "existing": None,
        "body": """## 问题概述（这是 F-005 ~ F-009 的共同根因）

仓库的硬编码治理有三道门：

- `test/unit/design/no_magic_numbers_test.dart` —— 间距字面量，`ceiling = 0`；
- `test/unit/design/no_magic_radius_and_type_test.dart` —— 圆角与字号字面量，0 容忍；
- `test/unit/design/component_usage_guard_test.dart` —— 原生 Material 组件冻结预算。

前两道门是**零容忍**的，所以「有字面量就红」是仓库的事实。但它们的**扫描
正则只覆盖了几种写法**，其余写法可以自由通过而不被发现。

## 证据：`no_magic_numbers_test.dart` 的 `_patterns` 只有 5 条

```dart
RegExp(r'SizedBox\s*\(\s*(?:width|height):\s*([0-9]+(?:\.[0-9]+)?)'),
RegExp(r'SizedBox\.square\s*\(\s*size:\s*([0-9]+(?:\.[0-9]+)?)'),
RegExp(r'EdgeInsets(?:Geometry)?\.(?:all|only|symmetric|fromLTRB)\(([^)]*)\)'),
RegExp(r'\b(?:gap|spacing|runSpacing|crossAxisSpacing|mainAxisSpacing|space):\s*([0-9]+(?:\.[0-9]+)?)'),
RegExp(r'BorderSide\([^)]*\bwidth:\s*([0-9]+(?:\.[0-9]+)?)'),
```

实测漏网的写法（都在 `lib/` 里真实存在）：

| 写法 | 实例 | 数量 |
| --- | --- | --- |
| `Icon(..., size: 18)` | `comment_composer.dart:67` | 8 |
| `Container(width:/height:)` | `read_aloud_voice_picker.dart:83-84` | 3 |
| `Size(48, 48)` | `article_tag_label.dart:82` | 2 |
| `withAlpha(55)` | `offline_library_article_tile.dart:68` | 7（另有 13 处比例式、1 处复位 `0`） |
| `Divider(height: 1)` / `thickness: 1` | `no_wave_menu_group.dart:41` | 10 + 1 |
| `TextStyle(height: 1.6)` / `copyWith(height:)` | `viewer_article_body.dart:180` | 6 + 7（行高，另一类，可另议） |

（数量按 `lib/` 全量扫描统计，每一项的口径与对应的 F-00x 条一致：
`Icon(size:)` 8 处见 F-007；`Container` 3 处是 `article_conflict_review_sheet.dart:68`、
`read_aloud_voice_picker.dart:83-84`、`user_media_picker_sheet.dart:179-180`；
`Size(48, 48)` 2 处见 F-005；`withAlpha` 裸整数 7 处见 F-006；
`Divider` 10 + 1 处见 F-009；`TextStyle(height:)` 6 处与 `copyWith(height:)` 7 处
属于文本行高，是否纳入治理可另议。）

同样地，`no_magic_radius_and_type_test.dart` 的 `_radiusLiteral` 只看
`Radius.circular(`/`Radius.elliptical(`，`_fontSizeLiteral` 只看 `fontSize:`——
`Container(width:)`、`Border.all(width:)` 里的宽度、`TextStyle(height:)` 都不在
扫描面内。

补充口径说明：`Container` 里的**文本行高**（`height: 1.4` 之类）属于另一类问题，
本表把它们与「像素尺寸」分开列，避免把一个数字同时算进两处。

## 影响

- 仓库给出的信号是「数字必须来自令牌」，但实际执行的规则是「这 5 种写法的
  数字必须来自令牌」。Agent（人或模型）写代码时用 `Icon(size: 20)` 这种
  最自然的写法，CI 全绿——**守门人看起来在岗，其实只在一个门框里站岗**。
- 这是长期项目里最典型的失控路径：规范写在文档里，守卫只覆盖了一部分，
  于是「统一」慢慢漏成「大部分统一」，而没人知道漏了哪些。

## 建议方案

### 1. 把扫描面补齐（一次做完，别分批）

在 `no_magic_numbers_test.dart` 的 `_patterns` 里补：

```dart
RegExp(r'\bIcon\([^)]*\bsize:\s*[0-9]'),                 // 图标尺寸
RegExp(r'\bminimumSize:\s*(?:const\s+)?Size\('),          // 点击区
RegExp(r'\bSize\(\s*[0-9]+(?:\.[0-9]+)?\s*,'),            // 任意 Size(w, h)
RegExp(r'\bwithAlpha\(\s*\(?[0-9.]+'),                    // 透明度
RegExp(r'\bDivider\([^)]*\b(?:height|thickness):\s*[0-9]'),
RegExp(r'\bmax(?:Width|Height):\s*[0-9]'),
```

注意 `Size(` 这条会命中很多**合法**的地方（例如
`lib/core/theme/theme.dart` 的 `Size(NoWaveSizes.tapTarget, ...)` 不会命中，
但 `lib/core/common/widgets/theme_toggle_button.dart:36` 的
`Size(math.max(48.0, width), ...)` 会）。因此需要一条**豁免规则**：
允许 `lib/core/design/`、`lib/core/theme/` 定义或计算尺寸，并允许
`// design-token-ok: <理由>` 标注（这个标注机制仓库已有，
`no_magic_numbers_test.dart` 的 `_spacingLiterals` 里已在用）。

### 2. 顺序很重要：先让门禁覆盖新写法，再补存量

**不要**直接开零容忍（会立刻红一片）。照 `component_usage_guard_test.dart`
的做法：先记一份**冻结预算**（逐文件的现有计数），只降不升；把存量迁移
（F-005 ~ F-009）作为独立 PR，每迁一处删一行预算。

### 3. 加「扫描能看到自己」的反向断言

仓库里已有这个模式（`component_usage_guard_test.dart` 的
`the scan still finds what it claims to guard`、`no_magic_durations_test.dart`
的 `the scan can still see a duration`）。新加的每条规则都必须配一条这样的
断言，否则某天正则写错，门禁会静默失效。

## 工作量

**M**。6 类写法各补 1 条正则 + 每条 1 个反向断言 + 冻结预算表，
约 2–3 个 PR。规则写在 `_patterns` 里最省事，但要注意 `TextStyle(height:)`
与 `TextStyle(fontSize:)` 的区分——前者是行高、不是尺寸，建议单独处理，
不要混进「间距字面量」这一条规则里。
## 待确认项

1. `TextStyle(height:)` / `copyWith(height:)` 这类**行高**要不要纳入？
   本条统计到 6 + 7 处，但行高与间距是不同语义，纳入会让规则失去可解释性。
   建议单独设一条规则或明确排除。
2. 冻结预算表怎么记？按文件记（像 `component_usage_guard_test.dart`）
   还是按写法记？本条建议按写法记，因为同一个文件可能同时触发多条规则。
3. 规则是否会误伤 `part` 文件、`build_runner` 生成代码或第三方代码？
## 验收标准

- [ ] `no_magic_numbers_test.dart` 覆盖上表列出的 6 类写法。
- [ ] 每条新规则都有一条「扫描能看到自己」的反向断言。
- [ ] 冻结预算落地，存量只降不升；F-005 ~ F-009 各自完成后预算相应下降。
- [ ] `AGENTS.md` 的 UI 一节同步说明「哪些数字属于令牌、哪些允许写死、
      怎么标注例外」，避免规则与门禁说法不一致。
- [ ] `flutter test test/unit/design/` 全绿，覆盖率不降。

## 相关文件

- `test/unit/design/no_magic_numbers_test.dart`（`_patterns` / `_spacingLiterals`）
- `test/unit/design/no_magic_radius_and_type_test.dart`
- `test/unit/design/component_usage_guard_test.dart`（冻结预算的写法范本）
- `AGENTS.md`（「UI and design system」小节）

**建议标签**：`ci`, `tests`, `tech-debt`, `P1`
""",
    },
    {
        "id": "F-011",
        "title": "[P2][tech-debt] 标签页与分类页是两套平行实现（页面 + bloc），行为已经出现分歧",
        "sev": "P2",
        "cat": "重复逻辑",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["tech-debt", "P2"],
        "existing": None,
        "body": """## 证据

「按标签浏览」和「按分类浏览」是同一个用户动作：给一个名字，看它的文章列表。
仓库里有两套独立实现：

| | 标签 | 分类 |
| --- | --- | --- |
| 页面 | `features/blog/presentation/pages/tag_articles_page.dart`（248 行） | `features/blog/presentation/pages/category_articles_page.dart`（260 行） |
| bloc | `features/blog/presentation/blocs/tag_articles/bloc/tag_articles_bloc.dart`（152 行） | `features/blog/presentation/blocs/category_articles/bloc/category_articles_bloc.dart`（153 行） |
| 分页常量 | `features/blog/domain/tag_paging.dart:6` `kTagPageSize = 20` | `features/blog/domain/category_paging.dart:6` `kCategoryPageSize = 20` |
| 解析方式 | `ResolveTag`（按名字解析成 slug） | `GetCategory`（直接按 slug 查） |
| 失败码 | `tag.notFound` | `category.notFound` |
| 未找到态 | `TagArticlesUnknown` | `CategoryArticlesNotFound` |

用「标识符归一化 + 14-gram 滑窗」的方法测量（把除关键字外的标识符统一替换为
`ID`、字面量替换为 `STR`/`NUM`，再按 14 个 token 一窗哈希去重），重复度极高：

| 文件对 | 相同的 14-gram 窗口 | 占较小文件窗口数 |
| --- | --- | --- |
| 页面 vs 页面 | **463** | 463 / 603 = **77%** |
| bloc vs bloc | **106** | 106 / 196 = **54%** |

作为对照，同样方法下「精选书架 vs 分类目录维护」是 202 / 907 = 22%，
「私信 vs 通知仓库」是 84 / 666 = 13%——这两组虽然也高，但人工核对后判定为
「相似但不该合并」（见 F-012 与评审全文的重复逻辑表）。

## 已经出现的行为分歧

1. **标题回退不同**。分类页有 `knownName` 构造参数，标题可以在目录查询
   返回之前先显示调用方已知的名字：

   ```dart
   const CategoryArticlesPage({super.key, required this.slug, this.knownName});
   ...
   final known = widget.knownName?.trim() ?? '';
   if (state is CategoryArticlesSuccess) return Text(state.category.name);
   if (known.isNotEmpty) return Text(known);
   return Text(l10n.categoryArticlesTitle);
   ```

   标签页没有这个参数，标题只能等解析结果：

   ```dart
   appBar: AppBar(title: Text('#$displayName')),
   ```

   同一个入口，深链进来时分类页先出标题、标签页先转圈。

2. **未知分类的说法不同**。分类页说「找不到」，标签页说「未知」并把名字
   插进文案（`l10n.tagArticlesUnknown(...)`）。

3. **「还有更多」的判据不同**。分类页用 `more.length >= kCategoryPageSize`，
   标签页用 `more.length >= kTagPageSize`——两个数字相等，但**改一个不会改
   另一个**。

4. **两种「空」被区别对待**（这一条是对的，不该合并）：分类不存在 ≠ 分类存在
   但没有文章。两个 bloc 都用独立状态表达，设计是刻意的。

## 影响

- 任何一处行为调整（空态文案、分页边界、加载骨架、错误重试）都要在两个
  文件里各改一遍，漏改的那一处就是用户看到的不一致。
- 新增第三个分类轴（比如「系列」）时，Agent 会照着两个先例再写第三套。

## 建议方案

抽出一个共享的「按分类轴浏览」内核，两侧只提供**寻址方式**的差异：

- 一个泛型/抽象基类 `TaxonomyArticlesBloc`，把「解析 → 拉第一页 → 追加 →
  去重 → 判还有更多」这套流程写一次；标签侧传 `ResolveTag`，分类侧传
  `GetCategory`；寻址方式与失败码由子类提供。
- 页面侧同理：抽一个共享的 `TaxonomyArticlesView`，把 AppBar、加载态、
  空态、错误态、列表与下拉刷新写一次；标题回退策略作为参数传入
  （分类侧传 `knownName`，标签侧传 null），**差异显式化**而不是各写一遍。

分页常量统一到 `AppLimits`（与 F-008 一并处理）。

## 工作量

**L**。抽 bloc 基类 + 抽页面视图 + 两侧迁移 + 补差异场景的测试，
估算 4–6 个 PR。这是本轮重复逻辑里最大的一块。
## 待确认项

1. 标题回退策略要不要统一？分类页有 `knownName`（深链进来时立刻显示标题），
   标签页没有（先转圈）。这是**刻意的**还是**遗漏**？
   本条倾向于统一到「有已知名字就用已知名字」，但需要产品确认。
2. 「未知分类」与「分类存在但没有文章」两种空态必须保持区分（这是对的），
   合并后是否仍然保留两组独立的 bloc 状态？
3. 分页常量统一到 `AppLimits` 是否与 F-008 合并成一个 PR？
## 验收标准

- [ ] 两个 bloc 共用同一份分页/去重/状态机代码；差异点（寻址、失败码、
      标题回退）以显式参数或子类方法表达。
- [ ] 两个页面共用同一份视图代码。
- [ ] `kTagPageSize` / `kCategoryPageSize` 归一，或都改为读同一个常量。
- [ ] 现有测试全部保留并转绿；标签与分类两套 widget 测试的行为断言不变。
- [ ] `docs/features.md` 里标签与分类的说明仍与界面一致。

## 相关文件

- `lib/features/blog/presentation/pages/tag_articles_page.dart`
- `lib/features/blog/presentation/pages/category_articles_page.dart`
- `lib/features/blog/presentation/blocs/tag_articles/bloc/tag_articles_bloc.dart`
- `lib/features/blog/presentation/blocs/category_articles/bloc/category_articles_bloc.dart`
- `lib/features/blog/domain/{tag,category}_paging.dart`
- `lib/features/blog/domain/usecase/resolve_tag.dart`
- `test/widget/tag_articles_page_test.dart`、`test/widget/category_articles_page_test.dart`

**建议标签**：`tech-debt`, `P2`
""",
    },
    {
        "id": "F-012",
        "title": "[P2][tech-debt] 私信角标与通知角标是两个近乎逐行相同的 cubit，但一个是近似值、一个是精确值，界面上却长得一样",
        "sev": "P2",
        "cat": "重复逻辑",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["tech-debt", "P2"],
        "existing": None,
        "body": """## 证据

两个角标 cubit 各自约 80 行，结构完全一致：

- `lib/features/messages/presentation/bloc/message_unread_badge_cubit.dart`
- `lib/features/notifications/presentation/bloc/notification_badge_cubit.dart`

逐项对照（两文件归一化后有 **69 个相同的 14-gram 窗口**，占较小文件窗口数的 22%；
重复的是**结构**，正文几乎一致）：

| 组成 | 两者是否相同 |
| --- | --- |
| 构造时订阅 `identity.identityChanges`，账号变化即 `emit(0)` 并刷新 | 相同 |
| `_fence`（userId + sessionGeneration 的 `NowaveSessionFence`） | 相同 |
| `_stillCurrent(fence)` | 相同 |
| `_refreshGeneration` 单飞守卫 | 相同 |
| `refresh()` 的读请求 → 比对代次 → `result.fold` | 相同 |
| `close()` 取消订阅 | 相同 |

唯一差别是仓库调用与求值方式。

## 关键：两个角标的语义并不相同

- **通知角标**读服务端精确计数：
  `repository.unreadCount(fence: fence)` → `emit(count < 0 ? 0 : count)`。
- **私信角标**读不到全信箱的精确数，只能**近似**：API 没有全局未读计数端点，
  会话列表也没有游标，所以它把**最近 `MessageInboxCubit.pageLimit` 个会话**的
  `unreadCount` 求和：

  ```dart
  final unreadCount = conversations
      .take(MessageInboxCubit.pageLimit)
      .fold<int>(0, (total, conversation) =>
          total + (conversation.unreadCount < 0 ? 0 : conversation.unreadCount));
  ```

  它自己的文档注释写得很准确：「must not be presented as the exact total
  across the whole mailbox」。

## 影响

- 两个角标在个人中心里长得一模一样，用户无从判断「3」是精确值还是近似值。
  近似值会**偏小**，用户按角标进信箱却发现更多未读——这是可感知的错误。
- 重复代码本身也意味着：账号切换、单飞、关闭清理这三处一旦要改（例如
  加一个「同一账号重新登录也刷新」），要改两处。

## 建议方案

1. 抽一个共享基类，放在 `lib/core/common/cubits/`（那里已经有
   `app_user_cubit/`）：
   `AccountScopedCountCubit<T>`，负责身份订阅、`_fence`、`_stillCurrent`、
   代次守卫与 `close()`；子类只提供 `Future<Either<Failure, int>> readCount(fence)`。
2. **同时解决语义问题**：要么给私信角标一个「近似」的视觉表达（例如数字带
   `≥` 前缀，或 tooltip 说明「至少 N 条」），要么在私信角标的位置只显示
   「有未读」而不是一个会被当成精确值的数字。**这一条需要产品决定**：
   近似值显示成精确值，比不显示更糟。
3. 若产品决定保留精确值语义，则私信角标必须改成服务端提供精确计数（属于
   后端能力，登记到 `docs/backend-gaps.md`），客户端不能自己造。

## 工作量

**S–M**（抽基类本身）**+ 需要产品决定**（语义部分）。
基类抽取约 1–2 个 PR；语义修正取决于产品选择，可能只需要改一处 UI，
也可能需要服务端提供精确计数（后者不在客户端工作范围内）。
## 待确认项

1. 私信角标是近似值，界面上要怎么表达？
   - 显示 `≥N`？
   - 加 tooltip「至少 N 条」？
   - 只显示一个红点（不显示数字）？
   - 还是由服务端提供精确计数？
   **本条无法自行决定，必须由产品给出结论**——近似值显示成精确值，比不显示更糟。
2. 通知角标是精确值、私信角标是近似值，两者在同一个个人中心页面里并排出现，
   这本身是否可接受？
## 验收标准

- [ ] 两个 cubit 共用同一个基类，重复的账号围栏/单飞/关闭逻辑只有一份。
- [ ] 界面上「私信角标是近似值」这件事要么被表达出来，要么服务端提供精确
      计数。**不接受「用户看不出来」现状**。
- [ ] 账号切换时两个角标都归零，且不会出现旧账号的数字闪回。
- [ ] 现有 `test/unit/blocs/notification_badge_cubit_test.dart` 等测试转绿并
      补一例「近似值不冒充精确值」的断言。

## 相关文件

- `lib/features/messages/presentation/bloc/message_unread_badge_cubit.dart`
- `lib/features/notifications/presentation/bloc/notification_badge_cubit.dart`
- `lib/features/messages/presentation/bloc/message_inbox_cubit.dart`
- `lib/core/common/cubits/app_user/app_user_cubit.dart`
- `docs/messages.md`、`docs/notifications.md`

**建议标签**：`tech-debt`, `P2`
""",
    },
    {
        "id": "F-013",
        "title": "[P2][tech-debt] Notion 导入域内 4 个文件互相 import 形成环，仓库没有循环依赖守卫",
        "sev": "P2",
        "cat": "重复逻辑",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["tech-debt", "P2"],
        "existing": None,
        "body": """## 证据

用「文件级 import 图 + 强连通分量」扫描 `lib/`，得到 3 组循环依赖。本条是其中
最大的一组，位于 Notion 导入的领域层：

```
lib/features/blog/domain/notion_import/notion_csv.dart
lib/features/blog/domain/notion_import/notion_import_source.dart
lib/features/blog/domain/notion_import/notion_markdown.dart
lib/features/blog/domain/notion_import/notion_zip.dart
```

这 4 个文件**两两互引**：

| 文件 | 导入的同组文件 |
| --- | --- |
| `notion_csv.dart:1` | `notion_markdown.dart` |
| `notion_import_source.dart:5,7,8` | `notion_import.dart`、`notion_markdown.dart`、`notion_zip.dart` |
| `notion_markdown.dart:4,6` | `notion_csv.dart`、`notion_import_source.dart` |
| `notion_zip.dart:7,9` | `notion_import_source.dart`、`notion_markdown.dart` |

## 影响

- 这 4 个文件互相知道彼此的类型，因此**无法单独提取任何一个**：想拆
  `notion_zip.dart`，就得同时改 `notion_markdown.dart` 与
  `notion_import_source.dart`。
- Dart 允许这种循环（只要没有顶层初始化顺序问题），所以它不会报错，只会
  让「这个概念应该住在哪」变得没有答案。Agent 想加一个新的 Notion 读取器
  （比如 CSV 的变体）时，最省事的选择是继续往这团里加文件。
- 仓库有 `tool/ci/check_core_dependencies.py` 与
  `test/unit/core/layering_test.dart` 管「core 不反向依赖 feature」，
  但**没有**任何东西管「同层内的循环」。

## 建议方案

1. 先立守卫（低成本）：加一个 CI 检查，对 `lib/` 的 import 图做 SCC 分解，
   报出所有 size > 1 的强连通分量。存量以冻结清单记账（当前就这 2 组，
   见 F-014 与 F-015），只降不升。
2. 再拆：把 4 个文件里**真正共享的数据形状**抽到一个不含行为的文件里
   （例如 `notion_import_types.dart`），让 `notion_csv` /
   `notion_markdown` / `notion_zip` 都只依赖它，环就散了。
   `notion_import_source.dart` 作为「读一个来源」的编排层，只依赖其它三者。

## 工作量

**M**。抽一个 `notion_import_types.dart` + 调整 4 个文件的依赖方向，
加一个 SCC 守卫。估算 2–3 个 PR。
## 待确认项

1. 拆分后的文件名与类型归属由谁定？本条建议 `notion_import_types.dart`
   （只放共享的数据形状，不含行为），但需要作者确认这符合原始设计意图。
2. 这 4 个文件是否本来就打算作为一个「整体」演进？如果是，另一种合法做法是
   把它们合并成一个文件并承认这是一个模块——请作者选择。
## 验收标准

- [ ] 有一条 CI 检查能列出 `lib/` 中的循环依赖。
- [ ] 拆分后 `lib/features/blog/domain/notion_import/` 下不再有 size > 1 的
      强连通分量（或该组被显式登记在冻结清单里并注明原因）。
- [ ] `notion_import_test.dart`、`notion_markdown_test.dart` 等现有测试不变
      且全绿。

## 相关文件

- `lib/features/blog/domain/notion_import/notion_csv.dart`
- `lib/features/blog/domain/notion_import/notion_import_source.dart`
- `lib/features/blog/domain/notion_import/notion_markdown.dart`
- `lib/features/blog/domain/notion_import/notion_zip.dart`
- `tool/ci/check_core_dependencies.py`（现有分层检查的范本）

**建议标签**：`tech-debt`, `P2`
""",
    },
    {
        "id": "F-014",
        "title": "[P3][tech-debt] notion_import.dart 与 notion_import_plan.dart 互相 import（2 文件环）",
        "sev": "P3",
        "cat": "重复逻辑",
        "kind": "重构",
        "conf": "已确认",
        "labels": ["tech-debt", "P3"],
        "existing": None,
        "body": """## 证据

```
lib/features/blog/domain/notion_import/notion_import.dart
lib/features/blog/domain/notion_import/notion_import_plan.dart
```

- `notion_import.dart:6` → `import '.../notion_import_plan.dart';`
- `notion_import_plan.dart:4` → `import '.../notion_import.dart';`

`notion_import.dart` 定义 `NotionBundle`（一个深不可变的 bundle 快照），
`notion_import_plan.dart` 定义 `NotionImportPlan`（服务端签发的短期预览计划，
持有 bundle + scope + 过期时间 + token）。

## 影响

单个 2 文件环比 4 文件团危害小，但它说明「bundle」和「plan」两个概念没有
分层的归属。计划的文档注释里有一段很用心的说明（token 敏感、不得显示、
只按值比较 scope），它与 `NotionBundle` 的说明交错在两个文件里。

## 建议方案

- 把 `NotionBundle` 移到一个独立文件（例如 `notion_bundle.dart`），让
  `notion_import_plan.dart` 依赖它，而 `notion_import.dart` 也依赖它——
  环自然消失，两个概念各有其位。
- 或把 `NotionImportPlan` 移到 `notion_import_plan.dart` 之外的模块
  （例如 `notion_import/` 的 `plans/` 子目录），让它只依赖 bundle。

与 F-013 一起做最省事。

## 工作量

**S**。把 `NotionBundle` 移到独立文件 + 调整 2 处 import，半天。
建议与 F-013 一起做（见「待确认项」）。
## 待确认项

1. 是否与 F-013 合并为一个 PR？两处都在 `notion_import/` 目录下，
   一起做可以避免「拆了一半」的中间态。
## 验收标准

- [ ] `lib/features/blog/domain/notion_import/` 下没有 size > 1 的强连通分量
      （或该环在冻结清单里注明原因）。
- [ ] 现有 Notion 导入测试不变且全绿。

## 相关文件

- `lib/features/blog/domain/notion_import/notion_import.dart`
- `lib/features/blog/domain/notion_import/notion_import_plan.dart`

**建议标签**：`tech-debt`, `P3`
""",
    },
    {
        "id": "F-015",
        "title": "[P3][cleanup] 两处未使用的 router/app_router.dart import 造成 app_router 与两个页面的循环依赖",
        "sev": "P3",
        "cat": "冗余残留",
        "kind": "遗留清理",
        "conf": "已确认",
        "labels": ["cleanup", "tech-debt", "P3"],
        "existing": None,
        "body": """## 证据

import 图扫描发现第三组循环：

```
lib/router/app_router.dart
lib/features/blog/presentation/pages/saved_blogs_page.dart
lib/features/user/presentation/pages/reading_history_page.dart
```

`app_router.dart` 导入这两个页面（这是路由表必须的）。而这两个页面又各自
导入了 `app_router.dart`：

- `lib/features/blog/presentation/pages/saved_blogs_page.dart:16`
  → `import 'package:belog/router/app_router.dart';`
- `lib/features/user/presentation/pages/reading_history_page.dart:13`
  → `import 'package:belog/router/app_router.dart';`

**但这两个页面没有使用 `app_router.dart` 里的任何符号。** 逐个核对了该文件
的全部顶层声明（`rootNavigatorKey`、`feedNavigatorKey`、
`searchNavigatorKey`、`savedNavigatorKey`、`profileNavigatorKey`、
`AppRouterHandle`、`createAppRouter`、`viewerRoute()`、`authorRoute()`、
`categoriesRoute()`、`categoryRoute()`、`tagRoute()`、`editorRoute()`），
两个页面一个都没用到；它们用的是 `route_paths.dart` 里的 `RoutePaths`。

## 为什么会留下

`git log -S "import 'package:belog/router/app_router.dart';"` 指向
`8031284a refactor(arch): pure domain entities, route-scoped blocs and
go_router shell`——那次重构把地址从页面搬到了 `RoutePaths`，但两条 import
没有跟着删。

## 影响

- 两条无用 import 形成了一条真实存在的循环依赖（路由 → 页面 → 路由）。
  路由层是所有页面的汇聚点，这种环会让「改路由要动所有页面」的错觉成立。
- 它们也让 `flutter analyze` 的 `unused_import` 提示挂在两个页面上，干扰
  真正的分析结果。

## 建议方案

1. 删掉这两行 import（零行为变化）。
2. 加一条 CI 检查：扫描 `lib/` 中未被使用的 import（可用 analyzer 的
   `unused_import` 诊断输出做断言，或写一个简单的引用计数扫描），至少把
   「`import 'package:belog/router/app_router.dart';` 出现在非 `lib/router/`
   的文件里」列为禁止项——因为路由表只该被 `lib/app.dart` 与 `lib/router/`
   引用。
3. 顺带把 F-013 / F-014 的循环依赖检查一起加上（见 F-013 的方案）。

## 工作量

**S**。删 2 行 import，零行为变化；加一条窄规则守卫
（「`package:belog/router/app_router.dart` 只能被 `lib/app.dart` 与
`lib/router/**` 导入」）约 1 个 PR、半天。
## 待确认项

1. 是否同时做 F-022 的完整 `unused_import` 守卫（解析 analyze 输出），
   还是先用这条窄规则？窄规则更稳、更快，但不能覆盖其它未使用 import。
## 验收标准

- [ ] 两个页面不再 import `router/app_router.dart`。
- [ ] `lib/` 的 import 图里不再有 `app_router.dart` 与页面构成的环。
- [ ] 有一条 CI 检查能挡住「页面导入路由表」以及其它未使用 import。
- [ ] `flutter analyze --fatal-infos` 与 `flutter test` 全绿。

## 相关文件

- `lib/features/blog/presentation/pages/saved_blogs_page.dart:16`
- `lib/features/user/presentation/pages/reading_history_page.dart:13`
- `lib/router/app_router.dart`
- `lib/router/route_paths.dart`

**建议标签**：`cleanup`, `tech-debt`, `P3`
""",
    },
    {
        "id": "F-016",
        "title": "[P3][cleanup] AppThemeModePresentation 扩展只有测试在用，生产代码没有调用方",
        "sev": "P3",
        "cat": "冗余残留",
        "kind": "遗留清理",
        "conf": "已确认",
        "labels": ["cleanup", "P3"],
        "existing": None,
        "body": """## 证据

`lib/core/theme/theme_bloc.dart:9`：

```dart
extension AppThemeModePresentation on AppThemeMode {
  ThemeMode get themeMode => switch (this) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };
}
```

全仓检索 `AppThemeModePresentation` 与它的 getter `.themeMode`，在 `lib/`
里**只有这一处声明**，没有任何调用方。

它的唯一使用者是测试：`test/unit/theme/app_theme_mode_test.dart:29-31`。

## 为什么它存在

#107 把主题存储端口改成纯 Dart 的 `AppThemeMode`（不依赖 Flutter 的
`ThemeMode`），这个扩展就是当时留的转换器。真正的转换现在发生在
`ThemeBloc` 内部（`theme_bloc.dart:60` 的 `(await _store.load()).themeMode`
——注意这里读的是 `ThemeState.themeMode`，是另一个同名字段），
所以扩展失去了生产调用方。

## 影响

小。一个只为测试存在的公开 API 会让读代码的人以为「存储层存的是
`AppThemeMode`，UI 层到处靠这个扩展转」——而实际上只有 `ThemeBloc` 一个
地方需要转。同名 getter（`AppThemeModePresentation.themeMode` 与
`ThemeState.themeMode`）并存也容易看错。

## 建议方案

三选一：

1. **删掉扩展**，把转换内联进 `ThemeBloc`（它已经有私有的
   `_ThemeModePreference` 反向扩展，正好成对）。
2. **保留但改成私有**（`_AppThemeModePresentation`），并把那条测试改为
   通过 `ThemeBloc` 的公开行为间接验证。
3. **保留并让生产代码用它**——如果将来还有第二处需要把 `AppThemeMode`
   转成 `ThemeMode`（例如设置页的选项列表），那就应该保留，并在
   `docs/architecture.md` 里写明「只有 ThemeBloc 负责这个转换」。

倾向 1 或 3，取决于设置页是否会出现。

## 工作量

**S**。删掉扩展并把转换内联进 `ThemeBloc`（或改私有），加改一处测试。
半天。
## 待确认项

1. 设置页将来是否会出现第二处 `AppThemeMode → ThemeMode` 的转换？
   如果会，应该保留扩展并在 `docs/architecture.md` 写明「只有 ThemeBloc 负责转换」；
   如果不会，直接删。**本条需要作者对未来的设计意图给一个判断。**
## 验收标准

- [ ] `AppThemeModePresentation` 要么被生产代码使用，要么被删除；
      若保留，转换点只有一处并在文档里写明。
- [ ] 主题相关的现有测试仍覆盖「系统/浅色/深色」三种取值的往返。

## 相关文件

- `lib/core/theme/theme_bloc.dart:9`
- `lib/core/theme/app_theme_mode.dart`
- `test/unit/theme/app_theme_mode_test.dart`

**建议标签**：`cleanup`, `P3`
""",
    },
    {
        "id": "F-017",
        "title": "[P2][documentation] docs/troubleshooting.md 引用了从未存在过的 .github/workflows/flutter-test.yml 与三个不存在的 job 名",
        "sev": "P2",
        "cat": "文档",
        "kind": "遗留清理",
        "conf": "已确认",
        "labels": ["documentation", "P2"],
        "existing": None,
        "body": """## 证据

`docs/troubleshooting.md:22-34` 处理的是新手最常撞的阻塞之一
（`flutter pub get` 报 `Downloaded archive ... had wrong content-hash`）。
其中一段这样写：

> 别把「CI 也是这样配的」当成前提：`.github/workflows/flutter-test.yml` 里唯一设置
> `PUB_HOSTED_URL` 的作业是 `env-contract`，它存在的目的恰恰是断言「镜像覆盖真的生效」，
> 而 `flutter-test`、`flutter-analyze`、`android-release-check` 都不设 Pub 源、直连
> `pub.dev`。

这段话里点名的四个名字都不存在：

| 文中提到的 | 实际情况 |
| --- | --- |
| `.github/workflows/flutter-test.yml` | **这个文件在本仓库的全部历史里从未存在过。** `git log --all --diff-filter=A -- ".github/workflows/*"` 列出过的只有 `ci.yml`、`dart.yml`、`local-scripts.yml`、`mobile-packages.yml`、`read-aloud-desktop.yml`、`release.yml`，以及已删除的 `drift-bootstrap.yml`、`isar-bootstrap.yml`、`isar-native-diagnostic.yml`、`legacy-16k-proof.yml` |
| job `env-contract` | 实际叫 `environment-contract`（`.github/workflows/ci.yml:59`） |
| job `flutter-test` | 实际叫 `test`（`.github/workflows/ci.yml:233`） |
| job `flutter-analyze` | 实际叫 `analyze`（`.github/workflows/ci.yml:182`） |
| job `android-release-check` | 实际叫 `android-release`（`.github/workflows/ci.yml:319`） |

而且 **当前没有任何 workflow 设置 `PUB_HOSTED_URL`**——`grep -rn
"PUB_HOSTED_URL" .github/` 无结果。所以「唯一设置它的作业是 env-contract」
这一句在今天也是错的。

## 引入时间

这段话由 commit `4fe24afd`（2026-12-01，#400 的依赖升级）写入。
`docs/troubleshooting.md` 的状态头写「最后核对：2026-12-03」，说明此后
有人改过这个文件，但这段没改。

## 影响

- 这是一篇**面向新人的排障文档**。读者按它去 `.github/workflows/` 找
  `flutter-test.yml`，找不到；再按它去找 `env-contract` 作业，也找不到。
  读者会得出「仓库的 CI 坏了 / 文档在骗我」的结论。
- 更糟的是它给出的结论是**反的**：它说「CI 不设 Pub 源、直连 pub.dev」
  在某个文件里，这句话本身对当前仓库是对的，但支撑它的证据全部指向不存在的
  文件，因此这条结论没有可核验的依据。
- 这条文档是 #290（「把文档与代码对齐变成 CI 门禁」）落地后的产物，
  门禁本应挡住它——见 F-020。

## 建议方案

1. 把这段改成指向真实文件与真实作业名：
   `.github/workflows/ci.yml` 的 `environment-contract` / `analyze` / `test` /
   `android-release`；并明确写「当前 CI 不设置 `PUB_HOSTED_URL`，直连
   `pub.dev`；镜像相关变量只存在于本地开发机的环境里」。
2. 顺便核对同一篇里其它作业名与文件名的引用（`docs/ci-observability.md`
   与 `README.md` 引用的 `.github/workflows/ci.yml`、`local-scripts.yml`、
   `dart.yml` 都是真实存在的，措辞也对得上，可以作为改写的参照）。
3. 修完后在 F-020 的门禁里加上「文档引用的 workflow 文件与作业名必须存在」。

## 工作量

**S**。改写一段文档（对照 `.github/workflows/ci.yml` 的真实作业名），
加一处 `grep` 自查。半天。
## 待确认项

1. 这段文字的原意是「CI 也这样配」——修的时候要确认当前 CI 到底**是不是**
   不设 `PUB_HOSTED_URL`。本条已核实：`.github/` 下没有任何 workflow 设置它。
   如果这是**有意**的（例如镜像只用于本地开发机），文档应如实这么写；
   如果这是**遗漏**，那本条就从一个文档问题变成一个 CI 配置问题，需要单独立项。
## 验收标准

- [ ] `docs/troubleshooting.md` 不再出现 `flutter-test.yml`、`env-contract`、
      `flutter-test`、`flutter-analyze`、`android-release-check`。
- [ ] 文中提到的每个 workflow 文件与作业名都能在 `.github/workflows/` 里
      找到（可用 `gh workflow view` 或本地解析 YAML 核对）。
- [ ] 事实结论（CI 不设置 Pub 源）与仓库现状一致。

## 相关文件

- `docs/troubleshooting.md:22-34`
- `.github/workflows/ci.yml`（真实作业名）
- `docs/ci-observability.md`（同一主题的正确写法参照）

**建议标签**：`documentation`, `P2`
""",
    },
    {
        "id": "F-018",
        "title": "[P2][documentation] docs/README.md 把「本机文章库」文档描述成「为什么没有导入」，但导入已实现并成文",
        "sev": "P2",
        "cat": "文档",
        "kind": "遗留清理",
        "conf": "已确认",
        "labels": ["documentation", "P2"],
        "existing": None,
        "body": """## 证据

`docs/README.md:64`（文档索引里那一行）：

> - [本机文章库的导出](local-library-export.md)：整库一个文件的三种格式、有损转换怎么把丢
>   了什么说出来、以及**为什么没有导入和 DOCX**。

但：

1. 这份文档的标题已经是「**本机文章库的导出与导入**」，并且有独立的
   「## 导入这一侧」章节（`docs/local-library-export.md:91`）。
2. 导入功能已实现：`lib/features/local_library/presentation/local_library_import_sheet.dart`
   （commit `96f25dd8`，2026-12-04，「导入有屏幕了：预览三类、一次确认、结果留痕」），
   配套的 `lib/features/local_library/data/local_library_import.dart`、
   `lib/features/local_library/domain/local_article_import.dart`，
   以及 `test/widget/local_library_import_test.dart`。
3. 导入的文档在同一天由 commit `37d66d55`（「「导入这一侧」写成文档」）补上。
4. 索引这一行最后一次被改是 `a3050f34`——**在导入存在之前**。

## 影响

- 文档索引是 Agent 与新人的**第一站**。它说「这里没有导入」，读者就不会去
  看那篇文档里已经写好的「## 导入这一侧」——一个功能明明有完整实现与完整
  文档，却因为索引的一句话被当成不存在。
- 这类「索引与正文打架」比「正文过期」更隐蔽：正文是对的，索引是错的，
  而且索引通常是先被读的那一份。

## 建议方案

把 `docs/README.md:64` 改成与现状一致：

> - [本机文章库的导出与导入](local-library-export.md)：整库一个文件的三种格式、
>   有损转换怎么把丢了什么说出来、导入只认 backup 文件的原因，以及为什么没有 DOCX。

（同时把链接标题从「本机文章库的导出」改成「本机文章库的导出与导入」。）

并在 F-020 的门禁里加一条：**索引条目里描述的「有没有某功能」必须与目标
文档的标题一致**——这一条很难自动判定，可以退一步做成「索引条目的链接文本
必须等于目标文档的一级标题」，这条是可自动判定的。

## 工作量

**XS**。改 `docs/README.md` 一行（链接文本 + 描述），10 分钟。
## 待确认项

1. 无需确认——事实清楚（导入已实现并已成文）。
   唯一的可选决策是：是否顺带把 F-020 门禁的「链接文本必须等于目标文档一级标题」
   这条规则一并加上（本条建议加，理由见正文）。
## 验收标准

- [ ] `docs/README.md` 中该条目的链接文本与 `docs/local-library-export.md`
      的一级标题一致。
- [ ] 索引里不再出现「为什么没有导入」这类已被实现否定的说法。
- [ ] `bash tool/ci/check_doc_claims.sh` 仍然通过。

## 相关文件

- `docs/README.md:64`
- `docs/local-library-export.md`（标题与「## 导入这一侧」）
- `lib/features/local_library/presentation/local_library_import_sheet.dart`

**建议标签**：`documentation`, `P2`
""",
    },
    {
        "id": "F-019",
        "title": "[P2][documentation] 「本机文章库」整条功能（16 个文件 + 完整界面 + 独立路由）没有出现在 README 功能表与 docs/features.md",
        "sev": "P2",
        "cat": "文档",
        "kind": "遗留清理",
        "conf": "已确认",
        "labels": ["documentation", "P2"],
        "existing": None,
        "body": """## 证据

「本机文章库」是仓库里一个**已经上线、可以路由到、有完整界面**的功能：

- 目录：`lib/features/local_library/`，**16 个 Dart 文件**；
- 界面：列表页（`local_library_page.dart`）、编辑器页（`local_editor_page.dart` +
  `local_editor_cubit.dart`，852 行）、导入面板（`local_library_import_sheet.dart`）、
  导出面板（`local_library_export_sheet.dart`）；
- 存储：`sqlite_local_article_store.dart`；
- 编解码：`local_article_codec.dart`（555 行，三种格式）、`local_article_import.dart`、
  `local_article_export.dart`；
- 路由：`lib/router/local_library_routes.dart` + `lib/router/local_only_router.dart`
  —— **没有配置后端时，App 的初始路由就是 `/local`**（`local_only_router.dart:19`）；
- 测试：`test/widget/local_library_import_test.dart`、`local_library_pages_test.dart`、
  `local_library_source_row_test.dart`、`local_library_status_honesty_test.dart`、
  `test/unit/local_library/local_library_export_test.dart`。

但是：

- 根 `README.md` 的功能表（14 行）**没有这一行**。表里有「离线 |
  SQLite 缓存可离线阅读；搜索页「离线书库」……」，但那是**读缓存**，
  不是**本机写作库**；全表搜「本机」只命中评论那一行的一句闲笔。
- `docs/features.md`（「功能清单（详细版）」，README 每一行的完整边界说明）
  **也没有这一项**。全文搜「本机」只命中 5 处，都是别的功能的细节。
- 唯一提到它的是 `docs/local-library-export.md`，而索引对它的描述是错的
  （见 F-018）。

## 影响

- 「不登录也能用」是本机文章库最关键的产品性质——它是这个 App 在没有后端
  时仍然可用的唯一理由。README 里没有这句话，读者会以为「没有后端就什么
  都做不了」。
- 功能表是「这个 App 有什么」的答案。一条已经上线、有 16 个文件、有独立
  路由的功能缺席，会让读者（和据此判断范围的 Agent）低估这个产品。
- `docs/features.md` 的定位是 README 功能表的展开版；README 没有它，
  features.md 也没有，缺口在两处同时出现。

## 建议方案

1. **README 功能表加一行**（位置建议：紧跟「离线」之后）：

   > | 本机写作 | 不登录也能用的本机文章库：Markdown 编辑、整库导出、整库导入；无后端时的默认入口 | [本机文章库](docs/local-library-export.md) |

2. **`docs/features.md` 补一条对应的边界说明**，写清：
   - 不登录可用、只存在这台设备、不自动同步；
   - 导出有三种格式、导入只认 backup、导入是整库替换；
   - 与「离线书库」（读缓存）的区别；
   - 与服务端草稿/发布队列的区别。
3. 同步修 `docs/README.md` 索引那一行（见 F-018）。

## 工作量

**S**。README 功能表加一行 + `docs/features.md` 加一段边界说明，
半天到一天。
## 待确认项

1. README 功能表里这一行的**名称**叫什么？正文建议「本机写作」，
   但文档与代码里一律叫「本机文章库」。两处用词不一致会让读者以为是两个东西，
   需要定一个。
2. 功能表里的排序位置：正文建议紧跟「离线」之后，是否合适？
## 验收标准

- [ ] README 功能表有一行「本机文章库」，并链到 `docs/local-library-export.md`。
- [ ] `docs/features.md` 有一段对应的边界说明，且与实际界面行为一致
      （导入只认 backup、整库替换、三种导出格式）。
- [ ] 文档明确区分「本机文章库（写）」与「离线书库（读缓存）」。

## 相关文件

- `README.md`（功能表）
- `docs/features.md`
- `docs/local-library-export.md`
- `lib/features/local_library/`（16 个文件）
- `lib/router/local_only_router.dart`
- `test/widget/local_library_*.dart`

**建议标签**：`documentation`, `P2`
""",
    },
    {
        "id": "F-020",
        "title": "[P2][ci] check_doc_claims.sh 的路径检查只覆盖 lib/ 与 docs/，.github/、tool/、scripts/、test/、assets/ 的引用从不校验",
        "sev": "P2",
        "cat": "文档",
        "kind": "最佳实践建议",
        "conf": "已确认",
        "labels": ["ci", "documentation", "P2"],
        "existing": "#290",
        "body": """## 问题概述

`tool/ci/check_doc_claims.sh` 是仓库的「文档对代码」门禁（#290 落地）。它做了
五件事：状态头、索引完整性、活文档的事实断言、依赖 pin 对账、**引用路径存在性**。

最后一件的规则是：

```python
path_pattern = re.compile(r"`((?:lib|docs)/[^`\n]+)`")
```

**只匹配 `lib/` 与 `docs/` 开头的路径。** 于是 `.github/`、`tool/`、`scripts/`、
`test/`、`assets/`、`android/`、`ios/` 开头的反引号路径一律不检查。

## 证据

把规则临时扩展到全部顶层目录后扫描全部活文档（README + `docs/**`，排除
`docs/archive/`），得到 5 处不存在的路径引用：

| 位置 | 引用 | 是否真问题 |
| --- | --- | --- |
| `docs/troubleshooting.md:29` | `.github/workflows/flutter-test.yml` | **真问题**（见 F-017）：该文件从未存在 |
| `docs/deep-links.md:47` | `ios/Runner/Runner.entitlements` | 误报：文中写明「会新增 `.entitlements`」，是待建路径 |
| `docs/releasing.md:71` | `assets/flutter_assets/assets/` | 误报：构建产物路径，不在仓库 |
| `docs/sqlite-storage.md:263` | `tool/legacy_isar_fixture/` | 误报：文中在列举**已删除**的东西 |
| `docs/sqlite-storage.md:264` | `test/fixtures/legacy_isar_3_1_0/` | 误报：同上 |

也就是说：**扩展后的规则一次就抓到了一个真问题**（F-017），其余 4 处需要
人工判断（多数是「已删除」或「待创建」的正当表述）。

## 影响

- 文档里最容易被引用、最容易过期的一类路径——workflow 文件、CI 脚本、
  工具脚本——**恰好在检查范围之外**。F-017 就是这么活下来的。
- #290 的原始诉求是「把文档与代码对齐真正变成 CI 门禁」。门禁是有的，
  但覆盖面有一个洞，而洞的位置正好是 CI 自身。

## 建议方案

1. **扩展路径规则**：

   ```python
   path_pattern = re.compile(
       r"`((?:lib|docs|\.github|tool|scripts|test|assets|android|ios|macos|windows)/[^`\n]+)`"
   )
   ```

2. **加豁免机制**，否则扩展后会立刻红（4 处误报）：
   - 已有 `*`、`<`、`>`、`…` 的跳过规则；
   - 新增：路径以 `/` 开头（构建产物）、或该行包含「已删除」「会新增」
     「待」等说明性词语时跳过——更稳的做法是**显式的白名单 + 一条
     「每个白名单条目必须写明理由」的注释**，并让白名单条目在文件删除后自动
     失效（沿用 `component_usage_guard_test.dart` 的「budget 不得指向已删除
     文件」写法）。
3. 顺带把 **workflow 作业名**也纳入检查：解析 `.github/workflows/*.yml` 的
   `jobs:` 键，文档里出现的作业名（形如 `xxx` 出现在「作业/ job」上下文）
   必须存在。这能直接挡住 F-017 的另一半（三个不存在的 job 名）。

## 工作量

**M**。扩展路径正则 + 设计豁免机制 + 补 3 个以上 fixture + 处理 4 处已知的
误报，估算 2–3 个 PR。豁免机制是最花时间的部分：需要一个「每条豁免必须写明理由」
且「文件删除后豁免自动失效」的写法。
## 待确认项

1. 豁免用哪种语法？
   - 正文里的 `<!-- path-exempt: 理由 -->` 注释；
   - 文档头部元数据里的一个列表；
   - 脚本里的一个白名单常量（沿用 `component_usage_guard_test.dart` 的预算表写法）。
   本条建议第三种，因为它能复用仓库已有的「冻结预算 + 反向断言」模式。
2. 「已删除」「会新增」这类自然语言豁免要不要自动识别？
   本条建议**不要**——自然语言识别会引入新的误判来源。
## 验收标准

- [ ] 路径规则覆盖 `.github/`、`tool/`、`scripts/`、`test/`、`assets/`。
- [ ] 扩展后 `bash tool/ci/check_doc_claims.sh` 在真实仓库上通过，
      且有 3 个以上故意写错的 fixture（`tool/ci/test_check_doc_claims.py`
      已经有 4 个 fixture，沿用同一写法加新的）。
- [ ] 能挡住 `docs/troubleshooting.md` 现在的写法（把那段恢复成原文，门禁
      必须红）。
- [ ] 豁免白名单每条都有理由，且指向的文件被删后白名单条目自动失效。

## 相关文件

- `tool/ci/check_doc_claims.sh`（`path_pattern`）
- `tool/ci/test_check_doc_claims.py`（fixture 写法参照）
- 关闭的 #290（门禁的由来）

**建议标签**：`ci`, `documentation`, `P2`
""",
    },
    {
        "id": "F-021",
        "title": "[P3][documentation] docs_contract_test 只把 4 份文档当「活文档」检查，其余 50+ 份的引用有效性无人校验",
        "sev": "P3",
        "cat": "文档",
        "kind": "优化建议",
        "conf": "已确认",
        "labels": ["documentation", "tests", "P3"],
        "existing": "#290",
        "body": """## 背景

`test/unit/core/docs_contract_test.dart` 的「活文档」清单只有 4 份：

```dart
const living = [
  'docs/design-system.md',
  'docs/accessibility.md',
  'docs/startup.md',
  'docs/visual-acceptance.md',   // #366 加入
];
```

「每个文件仍存在」这条断言只对这 4 份生效。仓库里有 **62 个文档文件**
（`docs/` 58 个 Markdown + 4 个图片/其他），其余的引用有效性没有任何检查。

同样地，`tool/ci/check_doc_claims.sh` 的路径检查虽然跑全部活文档，但它只查
`lib/` 与 `docs/` 前缀（见 F-020）。

## 证据

把 `docs_contract_test.dart` 的引用检查逻辑手工套用到全部 `docs/**/*.md`
（排除 `docs/archive/`）后，发现的不存在路径引用如下（全部为正当的历史或
将来表述）：

- `docs/code-audit.md:58` —— `presentation/utils/cover_url.dart`（文中在讲
  「这个文件已删除」）
- `docs/architecture.md:106` —— 同上
- `docs/sqlite-storage.md:263-264` —— `tool/legacy_isar_fixture/`、
  `test/fixtures/legacy_isar_3_1_0/`（列举已删除的 Isar 产物）
- `docs/agent-testers.md` —— `AGENT_BRIEF.md`、`a11y.py`、`briefs/no-wave.md`、
  `findings.json`、`personas.json`、`report.md`（外部工具的模板与产物）
- `docs/assets-source/README.md` —— `flutter_native_splash.yaml`（文中写明
  「已删除」）
- `docs/mobile-packages.md` —— `BUILD-INFO.txt`、`SHA256SUMS.txt`（CI 产物，
  由 `tool/mobile/artifact_metadata.py` 生成）
- `docs/adr/0006-*.md` —— `drift/lib/...`（上游包内路径）

**结论：真正的问题只有 F-017 那一个**；其余都是「正当但没有机制区分」的
表述。这说明把引用检查扩到全部文档是可行的，只需要一个「已删除 / 待创建 /
外部产物」的显式豁免语法。

## 影响

- 文档总量 62 份、约 7,400 行，全部默认进入上下文（Agent 读索引 + 相关
  文档）。一份 3 周没更新、里面还留着已删除文件名引用的文档，会让 Agent
  误判代码形状。
- 目前只有 4 份文档享受「引用必须有效」的保护，其余的靠人。

## 建议方案

1. **给文档加一个机器可读的类别**，写进状态头那一行：

   > 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-04 @ 2678b10

   建议三类：
   - `contract` —— 描述当前行为，引用必须有效（设计系统、无障碍、启动、
     视觉验收，加上后续的架构、SQLite 存储、会话生命周期等）；
   - `snapshot` —— 记录某个时点的快照，引用允许失效，但必须标注失效点
     （历史归档、审计报告）；
   - `draft` —— 尚未实现的方案（`multi-source-program.md`、
     `notion-content-source-assessment.md`、`privacy-policy-draft.md`
     已经是这个性质，只是没有标出来）。

2. `docs_contract_test.dart` 的引用检查扩到所有 `contract` 类文档；
   `snapshot` 类跳过。

3. 豁免语法：在正文中用 `<!-- path-exempt: 理由 -->` 标注，或在文档头部的
   元数据里列一个 `exempt-paths:` 清单。**每个豁免都要有理由**。

4. **顺带解决 token 浪费**：`docs/README.md` 的索引已经按主题分组，很好；
   建议在索引里给每份文档标出类别与最后核对日期，Agent 可以据此决定要不要
   读全文。

## 工作量

**L**。给 62 份文档逐份标注类别（`contract` / `snapshot` / `draft`），
扩 `docs_contract_test.dart` 的引用检查范围，设计豁免语法。
文档分类是人工工作，占主要成本；改测试是机械工作。
## 待确认项

1. 62 份文档的类别由谁定？本条建议先只标 `contract`（约 10 份），
   其余默认 `snapshot`，避免一次性做 62 次判断。
2. 状态头加「类别」字段会不会与现有的状态头格式断言冲突？
   （`docs_contract_test.dart` 有状态头解析断言，需要同步。）
## 验收标准

- [ ] 每份 `docs/**/*.md` 有一个机器可读的状态头（含类别与最后核对日期）。
- [ ] 引用检查覆盖全部 `contract` 类文档，`snapshot` 类显式豁免。
- [ ] F-017 的写法在新门禁下会红。
- [ ] `docs/README.md` 的索引列出每份文档的类别与核对日期。

## 相关文件

- `test/unit/core/docs_contract_test.dart`（`living` 清单）
- `tool/ci/check_doc_claims.sh`
- `docs/README.md`（索引）

**建议标签**：`documentation`, `tests`, `P3`
""",
    },
    {
        "id": "F-022",
        "title": "[P2][ci] 缺少「循环依赖」与「未使用 import / 未使用公开符号」的自动守卫",
        "sev": "P2",
        "cat": "流程",
        "kind": "最佳实践建议",
        "conf": "已确认",
        "labels": ["ci", "tests", "tech-debt", "P2"],
        "existing": None,
        "body": """## 背景

仓库有非常完整的「守卫」文化：`no_magic_numbers_test.dart`、
`no_magic_radius_and_type_test.dart`、`no_magic_durations_test.dart`、
`component_usage_guard_test.dart`、`route_paths_guard_test.dart`、
`layering_test.dart`、`docs_contract_test.dart`、`external_link_guard_test.dart`、
`ui_consistency_guard_test.dart`、`ui_copy_literals_test.dart`、
`service_locator_registration_test.dart`、`content_source_guard_test.dart`……
每一道门都有「扫描能看到自己」的反向断言，模式非常好。

但有两类问题不在任何一道门的射程内。

## 证据

### 1. 循环依赖

`lib/` 的文件级 import 图有 **3 个强连通分量**：

| 环 | 文件数 | 涉及 |
| --- | --- | --- |
| A | 4 | `notion_csv` / `notion_import_source` / `notion_markdown` / `notion_zip` |
| B | 2 | `notion_import` / `notion_import_plan` |
| C | 3 | `app_router` / `saved_blogs_page` / `reading_history_page` |

`tool/ci/check_core_dependencies.py` 与 `test/unit/core/layering_test.dart`
管的是「core 不反向依赖 feature」「storage 不依赖 Flutter」——**分层方向**，
不是**同层内的环**。

### 2. 未使用的 import / 未使用的公开符号

- `lib/features/blog/presentation/pages/saved_blogs_page.dart:16` 与
  `lib/features/user/presentation/pages/reading_history_page.dart:13` 导入
  `package:belog/router/app_router.dart`，但两个文件都没有使用它的任何符号。
- `lib/core/theme/theme_bloc.dart:9` 的 `AppThemeModePresentation` 扩展只有
  测试在用。

`flutter analyze` 会提示未使用 import（`unused_import`），但 `ci.yml` 的
analyze 作业用的是 `flutter analyze --fatal-infos`——**info 级诊断会失败**，
而 `unused_import` 在当前 SDK 里恰好是 info 级，所以它不会让 CI 变红，
只是混在日志里（`analyze / flutter-analyze` 的产物 artifact 里能翻到）。

## 影响

- 「同层内的环」是长期项目里最容易悄悄长大的结构问题：环一旦形成，
  拆分的成本随环的大小指数上升，而 CI 不会说一个字。
- 未使用的 import 是**确定的**噪声源；它们让「这个页面真的依赖路由层」
  这样的判断出错（本例直接制造了一条假环）。
- 未使用的公开符号是「为测试而存在的生产 API」，它让读者以为存在一条实际
  的调用链。

## 建议方案

### 1. 循环依赖检查（建议做）

在 `tool/ci/` 加一个脚本（Python 即可，仓库已有 `check_core_dependencies.py`
的范本），对 `lib/` 的 import 图做 Tarjan SCC，报出所有 size > 1 的分量。
存量以**冻结清单**记账（当前 3 组），只降不升，并要求每个豁免写明理由。

**同时加一条更强的规则**：任何**新增**的环都直接失败（不设预算），
因为新环一定是新代码造成的。

### 2. 未使用 import（建议做）

两条，任选：
- 解析 `flutter analyze --machine` 的输出，把 `UNUSED_IMPORT` 诊断单独收成
  一个失败项（而不是混在 `--fatal-infos` 里）。这一步最省事：**同一份
  analyze 输出，换一个判定方式**。
- 或者加一条窄规则：「`package:belog/router/app_router.dart` 只能被
  `lib/app.dart` 与 `lib/router/**` 导入」。

### 3. 未使用的公开符号（建议做，但可以更轻）

加一条「公开符号只有测试在用」的扫描，输出成报告（先不失败），让人工
定期看一眼。或者更轻：给 `lib/core/theme/theme_bloc.dart` 这类文件加一个
`// public-for-test-only` 标注，让「有意为之」变得可见。

## 工作量

**M**。SCC 检查脚本（Python，参照 `check_core_dependencies.py`）+
冻结清单 + `UNUSED_IMPORT` 判定，估算 2–3 个 PR。
循环依赖部分可以直接复用本轮评审用的算法（见评审全文附录）。
## 待确认项

1. 3 组现存环是「登记为豁免」还是「本次就修」？
   本条建议登记豁免 + 逐个修（修的工单已分别开成 F-013 / F-014 / F-015），
   不建议在守卫落地的同一个 PR 里一起改——会让守卫的第一次「红」无法区分是
   新规则写错还是新环产生。
2. `UNUSED_IMPORT` 判定失败后，是否要区分「新增」与「存量」？
   建议存量也失败但给出豁免期，因为本轮已确认存量只有 2 处。
3. 「公开符号只有测试在用」这条扫描要不要进 CI？本条建议先出报告、不进 CI。
## 验收标准

- [ ] 有一条 CI 检查能列出 `lib/` 的循环依赖，当前报出 3 组并附理由。
- [ ] 新增的循环依赖会让该检查失败（有一个故意写错的 fixture）。
- [ ] `flutter analyze` 输出里的 `UNUSED_IMPORT` 诊断被单独判定为失败
      （或等价规则生效）。
- [ ] F-015 的两条 import 删除后，检查报告里的环 C 消失。

## 相关文件

- `tool/ci/check_core_dependencies.py`（现有分层检查的范本）
- `test/unit/core/layering_test.dart`
- `test/unit/design/component_usage_guard_test.dart`（冻结预算 + 反向断言的范本）
- `.github/workflows/ci.yml`（analyze / agent-contract 作业）

**建议标签**：`ci`, `tests`, `tech-debt`, `P2`
""",
    },
]

# ---------------------------------------------------------------------------
# 「未来优化方向 / 最佳实践建议」——与上面的现存问题严格分开。
# ---------------------------------------------------------------------------

BACKLOG = [
    {
        "id": "B-001",
        "title": "[P3][enhancement] 给 CI 加一层「事实一致性」检查：workflow 作业名、脚本路径、产物文件名",
        "sev": "P3",
        "cat": "未来优化",
        "kind": "最佳实践建议",
        "conf": "较可能",
        "labels": ["enhancement", "ci", "P3"],
        "body": """## 方向

（未来优化项，非现存缺陷。下面指出它针对的是哪条现存问题。）

## 证据

F-017 / F-020 暴露的是同一类问题：**文档里出现「事实」（作业名、脚本路径、
产物文件名、门禁阈值）时，没有任何机制保证它还成立**。

目前只有 `tool/ci/check_doc_claims.sh` 的几条专门规则（schema 版本、
sqlite3 版本）。而这个仓库的文档有 62 份、约 7,400 行 Markdown——
靠人维护不可持续。

具体证据见 F-017 的「证据」章节：`.github/workflows/flutter-test.yml`
从未存在过，三个 job 名全部对不上。

## 影响

把「文档写错事实」从「靠人发现」变成「CI 发现」。

F-017 说明这不是理论风险：一篇面向新人的排障文档里写了四个不存在的名字，
读者按它去找会一无所获，而结论本身也失去了可核验的依据。

## 建议方案

在 `tool/ci/check_doc_claims.sh` 里逐步加入「事实抽取 + 比对」规则：

1. **workflow 作业名**：解析 `.github/workflows/*.yml` 的 `jobs:` 键；
   文档里以「作业/job」上下文提到的名字必须存在。
2. **CI 门禁阈值**：`tool/ci/coverage_threshold.json` 的
   `minimum_line_coverage` 与文档里写的百分比必须一致。
3. **产物文件名**：`BUILD-INFO.txt` / `SHA256SUMS.txt` 这类由
   `tool/mobile/artifact_metadata.py` 生成的名字，文档提到时必须与脚本一致。
4. **Flutter / JDK 版本**：`tool/flutter_version.txt` 与 `ci.yml` 的
   `FLUTTER_VERSION`、`AGENTS.md` 与 `docs/local-development.md` 里写的
   版本号必须一致。

## 工作量

**M**。4 条规则各约 20 行 + 每条 2 个 fixture，估算 2 个 PR。
fixture 可照 `tool/ci/test_check_doc_claims.py` 的现成写法。

## 待确认项

1. 4 条规则先做哪一条？建议先做「workflow 作业名」——它能直接挡住 F-017 的
   另一半（三个不存在的 job 名）。
2. 「文档里以作业/job 上下文提到的名字」如何判定上下文？用启发式（同一段里
   出现 `job` / `作业`）还是要求文档显式标注（如 `` `job:xxx` ``）？
   后者可判定但需要改文档。

## 验收标准

- [ ] 每条新增规则都有「故意写错」的 fixture 证明它会红。
- [ ] `bash tool/ci/check_doc_claims.sh` 在真实仓库上通过。
""",
    },
    {
        "id": "B-002",
        "title": "[P3][documentation] 给文档加「最后核对日期 vs 代码变更」的漂移检测",
        "sev": "P3",
        "cat": "未来优化",
        "kind": "最佳实践建议",
        "conf": "较可能",
        "labels": ["documentation", "ci", "P3"],
        "body": """## 方向

（未来优化项，非现存缺陷。）

## 证据

每份文档的状态头写着「最后核对：YYYY-MM-DD @ commit」，但这个日期是人手工
维护的——它可以骗人。

本次评审的直接证据：`docs/troubleshooting.md` 标着「最后核对：2026-12-03」，
但里面的 workflow 引用从 2026-12-01（commit `4fe24afd`）起就是错的，
详见 F-017 的「证据」章节。

## 影响

把「谁该更新哪份文档」从记忆变成一条待办列表，对多 Agent 并行尤其有用。

仓库有 62 份文档、约 7,400 行，`docs/README.md` 是索引也是 Agent 的第一站——
索引一旦过期，后果被放大（F-018 就是索引过期）。

## 建议方案

一个纯 git 历史的漂移检测（不需要理解文档语义）：

对每份 `contract` 类文档，比较它的「最后核对 commit」与
「该文档描述的代码路径在此之后是否被改过」：

- 文档状态头里的 commit hash 已经存在（`git cat-file -e <hash>`）；
- 若该 commit 之后，文档里提到的任一文件（在 CI 里已被 `check_doc_claims.sh`
  解析出来）发生过变更，则提示「这份文档自 <date> 起没被重新核对，而它
  描述的代码变了」。

产出可以是**报告**（先不失败），积累一段时间后再决定是否升级为门禁。

## 工作量

**M–L**。核心是「文档 → 它描述的文件」这份映射。可以从正文里的反引号路径
粗略抽取，得到一个不精确但可用的映射；精度要求不高（只是提示，不是门禁）。
估算 3–4 个 PR。

## 待确认项

1. 先出报告还是直接做门禁？本条建议**先出报告**（与 B-001 的策略一致），
   跑一个周期看看误报率再决定。
2. 粗略路径映射的精度可接受吗？例如文档里写的 `lib/features/blog/` 目录
   算不算「描述了它下面的所有文件」？

## 验收标准

- [ ] 脚本能列出一批「可能过期」的文档，每条给出「它描述的哪些文件变了」。
- [ ] 输出是报告而不是硬失败（先观察一个周期）。
""",
    },
    {
        "id": "B-003",
        "title": "[P3][enhancement] 为 F-001 的 75 处冻结预算排一个分批迁移计划，并把它写进设计系统文档",
        "sev": "P3",
        "cat": "未来优化",
        "kind": "最佳实践建议",
        "conf": "已确认",
        "labels": ["enhancement", "ui-consistency", "P3"],
        "body": """## 方向

（未来优化项，非现存缺陷。）

## 证据

#373 建立了守卫并把 75 处存量记成冻结预算（逐文件计数，合计 75 处 / 28 个文件），
但**没有排期**。守卫保证「不涨」，不保证「降」。

而 `docs/design-system.md` 的「已知缺口」小节现在写的正是「75/28 与分项数字」
——一个静态数字，没有进程。

## 影响

把「75 处不一致」从一个静态数字变成一个会下降的数字。

`NoWaveButton` 的 `isLoading` / `semanticLabel` 能力在这些页面真正生效，
读屏体验改善；同时 AI Agent 每次看到 `TextButton(` 被允许时，不再读到
一条「这是允许的」信号。

## 建议方案

在 `docs/design-system.md` 的「已知缺口」小节里加一张**分批迁移表**：

| 批次 | 文件 | 处数 | 目标 PR |
| --- | --- | --- | --- |
| 1 | `message_participants_sheet.dart` | 9 | 消息参与者面板 |
| 2 | `comment_edit_dialog.dart` | 8 | 评论编辑对话框 |
| 3 | `notion_import_sheet.dart` | 7 | Notion 导入面板 |
| 4 | 其余 25 个文件 | 51 | 按 feature 分组 |

每完成一批，从守卫的 `budget` 里删掉对应行，并更新本表的进度。

## 工作量

**S**（写表本身）；后续每批迁移是 S–M，总计约 6–8 个 PR（与 F-001 重叠）。

## 待确认项

1. 迁移排期由谁定？本条只能给出「按处数从多到少」的建议顺序，
   真实的优先级取决于产品想先改善哪些页面。
2. 是否要把排期写进 `docs/design-system.md`（本条建议），还是只放在 issue
   描述里（会随 issue 关闭而失联）？

## 验收标准

- [ ] `docs/design-system.md` 有这张分批表。
- [ ] 每次迁移 PR 同时更新本表与守卫的 `budget`。
""",
    },
    {
        "id": "B-004",
        "title": "[P3][enhancement] 引入 golden 视觉回归测试（配方已写在 docs/visual-acceptance.md）",
        "sev": "P3",
        "cat": "未来优化",
        "kind": "最佳实践建议",
        "conf": "已确认",
        "labels": ["enhancement", "tests", "ui-consistency", "P3"],
        "body": """## 方向

（未来优化项，非现存缺陷。）

## 证据

`docs/visual-acceptance.md` 已经把「结构级 golden」与「像素 golden」的界线
写清楚了，也把启用像素 golden 的配方（`--update-goldens`）写在文档里。

`docs_contract_test.dart` 里有一条**双向断言**：文档说「未启用」时树里不能有
`matchesGoldenFile(`，文档说「已启用」时树里必须有。

也就是说，**这条路的路已经修好，只差有人走**——当前树里一个
`matchesGoldenFile(` 都没有。

## 影响

这是唯一能挡住「视觉无意漂移」的机制。

当前所有视觉约束（间距 0 字面量、圆角、字号）都是**间接**的——
改一个 token 仍可能让某个页面看起来不对，而且没有任何机制会告诉你。

## 建议方案

1. 先做**结构级** golden（widget 树的语义/布局断言，不比像素），
   覆盖五屏清单里的核心屏：Feed、Reader、Comments、Editor、Profile。
   这一层在 CI 里稳定，不会因为字体渲染差异而抖动。
2. 像素 golden 只在有 CI 镜像基线（同一台 runner、同一 Flutter 版本）时再开。
   本仓库的 `ci.yml` 已固定 Flutter 3.47.8，具备版本条件。

## 工作量

**M**（结构级，五屏）；**L**（像素级，含基线重建与抖动排查）。

## 待确认项

1. CI 是否有稳定的镜像环境能跑 golden？本仓库已固定 Flutter 3.47.8
   （`tool/flutter_version.txt`），版本条件具备，但**runner 镜像是否固定**
   需要确认——像素 golden 对字体渲染环境极其敏感。
2. 五屏清单以 `docs/visual-acceptance.md` 的哪几屏为准？

## 验收标准

- [ ] 至少五屏有结构级 golden 测试并进入 CI。
- [ ] `docs/visual-acceptance.md` 的「当前状态」与树里实际的 golden 数量一致
      （`docs_contract_test.dart` 的双向断言会检查）。
""",
    },
    {
        "id": "B-005",
        "title": "[P3][process] 把「公共模块索引」做成可检索的清单，降低 Agent 重复造轮子的概率",
        "sev": "P3",
        "cat": "未来优化",
        "kind": "最佳实践建议",
        "conf": "已确认",
        "labels": ["enhancement", "documentation", "P3"],
        "body": """## 方向

（未来优化项，非现存缺陷。）

## 证据

`AGENTS.md` 与 `docs/agent-development.md` 已经给出一套很具体的约定
（分层方向、依赖注入模块、设计令牌、路由常量、时长/上限的归宿），
`docs/design-system.md` 是组件目录，`docs/architecture.md` 是分层说明。

但**「已有的公共模块有哪些」没有一份可检索的清单**。这次评审里，
`NoWavePressable`（`lib/core/design/components/no_wave_pressable.dart`）
已经把「按压面 + 焦点洗色 + 箭头前移」做完了，而
`article_tag_label.dart` 与 `article_category_label.dart` 又各手写了一遍
（F-004）；`NoWaveOpacity` 已经有 5 个透明度档位，20 处 `withAlpha` 又写了
字面量（F-006）。这些不是 Agent 不知道约定，而是**找不到「已经有什么」**。

## 影响

直接降低「重复实现」这一类发现的产生概率。

这份清单也是本次评审 F-004 / F-006 / F-012 共同指向的东西：
三个问题都不是「Agent 不知道该用什么」，而是「Agent 找不到已经有什么」。

## 建议方案

在 `docs/architecture.md` 里加一节「公共模块索引」，按**能力**而不是按目录
组织，每行给出：能力 → 入口符号 → 文件路径 → 一句话用法。至少覆盖：

- 可按压面 → `NoWavePressable` / `NoWavePressArrow`
- 空态/错误态 → `NoWaveStatus`
- 行动行 / 菜单组 → `NoWaveActionRow` / `NoWaveMenuGroup`
- 骨架屏 → `NoWaveSkeleton`
- 提示条 → `showSnackBar`
- 日期 → `formatDate`
- 搜索防抖 → `SearchDebounce`
- 外部链接 → `ArticleResourceOpener`（唯一的门）
- 失败 → `Failure` + `failure_l10n.dart`（按 code 本地化）
- 配置 → `AppDurations` / `AppLimits` / `RoutePaths` / `AppSecrets`

## 工作量

**S**。纯文档，1 天。索引的行数可从上面列出的 10 项起步。

## 待确认项

1. 索引放在 `docs/architecture.md` 里（上面建议），还是单独一份
   `docs/module-index.md`？放独立文件更容易被检索到，但多一份文档要维护。
2. 谁负责在新增公共模块时更新索引？若写入 `AGENTS.md` 的「开发前先查」小节
   作为流程要求，就有了机制；否则又是一个靠自觉的清单。

## 验收标准

- [ ] `docs/architecture.md` 有「公共模块索引」一节，列出 ≥ 10 个公共能力。
- [ ] 每行都有可点击的文件路径，且路径存在（`check_doc_claims.sh` 会校验）。
- [ ] `AGENTS.md` 的「开发前先查」小节指向这一节。
""",
    },
    {
        "id": "B-006",
        "title": "[P3][process] 为「事实锚点型文档」建立锚点失效时的提示机制",
        "sev": "P3",
        "cat": "未来优化",
        "kind": "最佳实践建议",
        "conf": "较可能",
        "labels": ["documentation", "process", "P3"],
        "body": """## 方向

（未来优化项，非现存缺陷。）

## 证据

仓库的文档大量使用「issue 编号 + commit hash」作为事实锚点，例如：

- `docs/roadmap.md`：「#17、#22、#25、#26、#24、#21、#19、#20 已落地」
- `docs/code-audit.md`：「2026-11-05 更新（死代码清理与重复收敛）：删除了三处…」

锚点的好处是可核验；风险是 **issue 关闭后编号变成一段没有语义的数字**，
读者（或 Agent）无法判断它指向的是「已完成的修复」还是「仍然开放的工作」。

## 影响

读者能一眼分清「历史」与「待办」，减少把已完成的修复当成未完成工作的误判。

本次评审就撞上了这一类：#377 / #381 的功能其实已全部落地，却仍处于 open
状态——正是这种锚点失效造成的。

## 建议方案

1. 在文档里区分两类锚点：
   - 「事实锚点」——指向一个**已经发生**的变更（可关闭）。建议统一写成
     「`#373`（已关闭，2026-11-25）」的形状，或改引 commit hash。
   - 「待办锚点」——指向**仍然开放**的工作。这类锚点应当集中在一处
     （`docs/roadmap.md` 或直接引 GitHub issue 列表），不要散落在每篇文档里。
2. 加一条 CI 检查（可选）：文档里出现的 `#NNN` 若对应的 issue 已关闭，
   且该行没有「已关闭 / 完成 / 落地」等措辞，提示一次。

## 工作量

**S–M**。文档改造是机械的（S）；「CI 检查已关闭 issue 的锚点措辞」需要
访问 GitHub API，成本与权限要求更高（M），本条建议**不做**这一项。

## 待确认项

1. 「已落地」的统一形状用 `#373（已关闭，2026-11-25）` 还是直接改引 commit hash？
   后者更稳定（issue 编号不会消失，commit 不会），但可读性差一些。
2. 是否需要给散落在各文档里的 `(#NNN)` 做一次全量清理？
   估算涉及 `docs/features.md`、`docs/README.md` 等多份文件。

## 验收标准

- [ ] `docs/roadmap.md` 里的锚点明确区分已落地与待办。
- [ ] 文档里至少有一处示例使用了统一形状。
""",
    },
]

# 已有 issue 核查结果
EXISTING = [
    {
        "num": 381,
        "title": "接入编辑端的分类维护（POST /taxonomies、DELETE /taxonomies/:id）",
        "state": "部分完成",
        "labels": [],
        "url": "https://github.com/BrainEno/flutter-blog/issues/381",
        "evidence": """验收清单 8 项里 7 项已勾选 `[x]`，最后一项「真实部署上由 owner 点一次」仍是 `[ ]`。

代码侧证据（均在当前 main 上）：
- `lib/features/blog/data/repositories/taxonomy_admin_repository_impl.dart` 与
  `lib/features/blog/domain/repositories/taxonomy_admin_repository.dart`
  —— 新建（`POST /taxonomies`，body 只有 `{kind, slug, name, description}`）
  与删除（`DELETE /taxonomies/:id`）都接上了；
- `lib/features/blog/presentation/pages/taxonomy_admin_page.dart`（502 行）——
  维护页，且无条件显示「这是目录的一页，不是目录的全部」；
- `lib/router/route_paths.dart:75` `RouteSegments.taxonomyAdmin` +
  `app_router.dart:462` 的路由；
- `lib/features/auth/presentation/bloc/editorial_capacity_cubit.dart` —— 入口
  只在 `granted`/`unknown` 出现、`denied` 不出现；
- `test/widget/taxonomy_admin_page_test.dart` 与
  `test/unit/blog/taxonomy_admin_repository_test.dart`。

**未完成**：只剩「owner 在真实部署上新建/挂载/删除一个分类并回填」这一条，
仓库内无法验证（没有可连的 no-wave 部署）。""",
        "comment": """进展同步（自动核查，未在本沙箱执行任何真机或部署验证）：

代码侧验收清单 8 项中 7 项已在仓库里落地，对应实现与测试如下：

- 目录读走读者在用的 `CategoryRepository`（同一个 `_parseCategory`、同一个
  `kCategoryListLimit`），页面无条件显示「这是目录的一页，不是目录的全部」，
  满页时补「这一页已经满了…」——
  `lib/features/blog/presentation/pages/taxonomy_admin_page.dart`、
  `lib/features/blog/data/repositories/category_repository_impl.dart`；
- 新建只发 `{kind, slug, name, description}`（连可选的 `locale` 也不发）——
  `lib/features/blog/data/repositories/taxonomy_admin_repository_impl.dart`；
- 删除先过 `showNoWaveConfirmDialog`，确认前不发任何请求；`deleted:false`
  说成「服务端没有删掉它」，不谎报成功——
  `lib/features/blog/presentation/pages/taxonomy_admin_page.dart`；
- 403 / 404 / 405 / 网络失败 / 读不懂的 2xx 各有各的说法，写请求不自动重试；
- 入口只按 `EditorialCapacityCubit` 的 `granted`/`unknown` 出现，`denied` 不出现
  —— `lib/features/auth/presentation/bloc/editorial_capacity_cubit.dart`；
- 双语 l10n 与 320dp / 2× 字号 / 读屏可达由
  `test/widget/taxonomy_admin_page_test.dart` 钉住。

仍未完成、且只有 owner 能做的最后一条：真实部署上新建一个分类、挂到一篇
文章、再删掉它，并回填「未核对」1/2/3 条的实际行为。本仓库没有可连的
no-wave 部署，代码不能替代这一步。

建议：本条在 owner 完成最后一次真机/真部署验证后关闭；如果希望先把代码侧
的部分归档，可以先按上面的勾选状态更新清单。
""",
    },
    {
        "num": 377,
        "title": "[P2][Feature] 客户端丢弃 GET /me 的 isEditor，因此没有编辑台入口：精选书架（PUT /featured）只能读",
        "state": "部分完成",
        "labels": [],
        "url": "https://github.com/BrainEno/flutter-blog/issues/377",
        "evidence": """验收清单 8 项里 7 项已勾选 `[x]`，最后一项「真实部署上由 owner 点一次」仍是 `[ ]`。

代码侧证据（均在当前 main 上）：
- `lib/features/auth/data/repositories/account_editorial_repository_impl.dart:70-72`
  —— `GET /me` 的 `isEditor` 被读成三态 `granted`/`denied`/`unknown`，非布尔
  归 `unknown`；
- `lib/features/auth/domain/account_editorial_capacity.dart`、
  `lib/features/auth/presentation/bloc/editorial_capacity_cubit.dart`；
- `lib/features/blog/domain/repositories/featured_shelf_repository.dart:99`
  `save(...)` + `lib/features/blog/data/repositories/featured_shelf_repository_impl.dart`
  —— `PUT /featured` 整份覆盖；
- `lib/features/blog/presentation/pages/featured_shelf_page.dart`（533 行）——
  读当前书架、增删、上下移、一次保存；无条件显示「算法回退」说明；
- `lib/router/route_paths.dart:69-71,203` `RouteSegments.featuredShelf` /
  `RoutePaths.featuredShelf`；
- `test/unit/blog/featured_shelf_repository_test.dart`、
  `test/unit/blog/featured_shelf_write_guard_test.dart`、
  `test/widget/featured_shelf_page_test.dart`。

**未完成**：只剩 owner 在真实部署上确认 `isEditor` 可用并保存一次。""",
        "comment": """进展同步（自动核查，未在本沙箱执行任何真机或部署验证）：

代码侧验收清单 8 项中 7 项已在仓库里落地：

- `GET /me` 的 `isEditor` 读成三态，非布尔 / 404 / 405 都归 `unknown`
  —— `lib/features/auth/data/repositories/account_editorial_repository_impl.dart:70-72`
  （`test/unit/auth/account_editorial_repository_test.dart` 11 例）；
- `PUT /featured` 接入、只发 `{"articleIds": [...]}`、本地对 20 上限收口
  —— `lib/features/blog/data/repositories/featured_shelf_repository_impl.dart`
  （`featured_shelf_repository_test.dart` 13 例 +
  `featured_shelf_write_guard_test.dart` 5 例）；
- 精选书架页可读可写，按内容语言读写，保存前二次确认，页面无条件显示
  「算法回退」说明 —— `lib/features/blog/presentation/pages/featured_shelf_page.dart`；
- 入口在 `granted`/`unknown` 出现、`denied` 不出现
  —— `lib/features/user/presentation/pages/profile_page.dart`
  （`test/widget/profile_page_test.dart` 2 例）；
- 双语 l10n、亮/暗、320dp、2× 字号、读屏可完成「删一条 + 上移 + 保存」
  —— `test/widget/featured_shelf_page_test.dart` 3 例。

仍未完成、且只有 owner 能做的最后一条：在真实部署上确认该部署的
`isEditor` 是否可用，再保存一次并回读验证顺序。本仓库没有可连的 no-wave
部署，代码不能替代这一步。

建议：本条在 owner 完成这一次真部署验证后关闭。
""",
    },
    {
        "num": 368,
        "title": "[P2][Release] 完成生产 Android 签名配置与受控发布预演",
        "state": "仍有效",
        "labels": ["P2", "ci"],
        "url": "https://github.com/BrainEno/flutter-blog/issues/368",
        "evidence": """4 条验收标准全部未勾选，且都属于 owner 侧动作，本次评审无法推进。

仓库侧的准备是齐的：
- `.github/workflows/release.yml` 有 tag / production environment / 身份 /
  版本 / 证书 / API origin 的门禁；
- `tool/release/validate_release.py` 与 `tool/release/verify_apk.sh` 存在，
  且 `python3 -m unittest discover -s tool/release -p 'test_*.py'` 本次评审
  实跑 **16 项全过**；
- `tool/release/test_android_signing.sh` 在 CI 的 android-release 作业里跑。

CI 的 QA APK 仍然用 debug key + `https://example.invalid`
（`.github/workflows/ci.yml` 的 env fixture），确实不能证明生产安装与后端连接。""",
        "comment": """状态复核（2026-12-06 评审）：

本条仍然有效，四条验收标准均未勾选，且全部属于 owner 侧的凭据与环境动作，
Agent 无法代为完成。

仓库侧的准备已就位，本次评审实跑通过：
- `python3 -m unittest discover -s tool/release -p 'test_*.py'` → 16 项全过；
- `tool/release/validate_release.py`、`tool/release/verify_apk.sh`、
  `tool/release/test_android_signing.sh` 均在树内，且 release 作业会跑签名
  守卫的测试；
- `.github/workflows/release.yml` 已包含 tag 必须在 main、production
  environment、application ID / 证书指纹 / API origin 的前置门禁。

仍然缺的只有 owner 侧动作：
1. 在受保护的 `production` environment 里配置 required reviewers、签名
   secrets / 变量与真实 HTTPS API origin；
2. 独立核验证书指纹、application ID 与版本号；
3. 跑一次受控 build + verify，并在受控设备上安装、连接目标服务；
4. 记录升级路径与数据迁移结果。

在第 3 步之前，请继续保持 `docs/releasing.md` 里「尚未实际发布」的措辞，
不要把 CI 的 QA APK 当作可分发安装包。
""",
    },
    {
        "num": 367,
        "title": "[P2][Product] 配置并验证 no-wave HTTPS App Links 与 iOS Universal Links",
        "state": "仍有效",
        "labels": ["enhancement", "P2"],
        "url": "https://github.com/BrainEno/flutter-blog/issues/367",
        "evidence": """仓库侧的负向约束已经钉住（issue 正文自己也标了 `[x]` 的那一条）：

- `scripts/tests/test_platform_configs.py` 的 `ArticleDeepLinkSurfaceTests`
  断言 Android 的 VIEW 过滤器恰为 `[{scheme: nowave, host: article}]`、
  全 manifest 无 `autoVerify` / 无 `"*"` / 无 `pathPrefix`，iOS 两个 plist 的
  `CFBundleURLTypes` 逐字等于现状且不存在 `com.apple.developer.associated-domains`
  与任何 `.entitlements`。
- 本次评审实跑 `python3 -m unittest discover -s scripts/tests -p 'test_*.py'`
  → **34 项全过**（含上述断言）。

未完成的 4 条全部依赖 owner 提供的 canonical HTTPS origin、正式
bundle/application ID 与签名身份，以及 web 侧托管
`/.well-known/assetlinks.json` 与 `/.well-known/apple-app-site-association`。
issue 正文已明确：这一条要的是「与**批准**的清单一致」，而批准哪个 origin
是 owner 的决定。""",
        "comment": """状态复核（2026-12-06 评审）：

本条仍然有效。仓库侧的负向约束确实已经钉住，本次评审实跑
`python3 -m unittest discover -s scripts/tests -p 'test_*.py'` → 34 项全过，
其中 `ArticleDeepLinkSurfaceTests` 覆盖：

- Android 的 VIEW 过滤器恰为 `[{scheme: nowave, host: article}]`，全 manifest
  无 `autoVerify`、无 `"*"`、无 `pathPrefix`；
- iOS 两个 plist 的 `CFBundleURLTypes` 逐字等于现状，且不存在
  `com.apple.developer.associated-domains` 与任何 `.entitlements`；
- 三处与 Dart 常量 `kArticleDeepLinkScheme` / `kArticleDeepLinkHost` 对齐
  （改任一处即红）。

也就是说「今天这一面没有写宽」是有机器证据的，缺的只是 owner 的批准清单。
剩余四条都要 owner 侧动作：

1. 定下 canonical HTTPS origin（含是否带 `www`、是否带端口），与
   `WEB_BASE_URL` 完全一致；
2. 在 web origin 上公开托管 `/.well-known/assetlinks.json` 与
   `/.well-known/apple-app-site-association`；
3. 把批准值写进 `scripts/tests/test_platform_configs.py` 的同一条断言
   （这需要 origin 定了才能做）；
4. 真机验证冷启动 / 热启动 × 普通 slug、编码与非 ASCII slug、非文章 URL、
   malformed URL，以及未安装 App 时回退 web。

第 1 条定下来之后，第 3 条可以在本仓库内独立完成；第 2、4 条需要域名与
web owner 配合。
""",
    },
    {
        "num": 365,
        "title": "[P2][UI/UX] 完成 Android 与 iOS 真机读屏、最大字号和关键屏幕验收",
        "state": "仍有效",
        "labels": ["P2", "ui-consistency"],
        "url": "https://github.com/BrainEno/flutter-blog/issues/365",
        "evidence": """6 条验收标准全部未勾选，全部需要真机/模拟器与人工读屏。

自动化侧已经有的：
- `test/widget/a11y_text_scale_test.dart`（Flutter 测试环境的字号缩放）；
- `test/widget/persona_sweep.dart` + `persona_sweep_fonts_test.dart`
  （6 人设 × 17 界面的结构级巡检）；
- `test/widget/no_wave_design_test.dart`、`design_components_test.dart`
  （亮/暗与组件级断言）。

本次评审未能执行任何 widget 测试：沙箱里没有 Flutter/Dart SDK
（`which flutter dart` 无输出，`tool/flutter_version.txt` 固定 3.47.8），
因此这些测试的当前状态**未验证**，只能按仓库的 CI 记录采信。""",
        "comment": """状态复核（2026-12-06 评审）：

本条仍然有效，六条验收标准均未勾选，全部需要 Android / iOS 真机或模拟器
与人工读屏，Agent 无法代为完成。

仓库侧的自动化部分已具备，可作为走查的起点：
- `test/widget/persona_sweep.dart`（6 人设 × 17 界面）与
  `persona_sweep_fonts_test.dart`——结构级巡检，可复现；
- `test/widget/a11y_text_scale_test.dart`——测试环境里的字号缩放；
- `test/widget/no_wave_design_test.dart`、`design_components_test.dart`
  ——亮/暗与组件级断言。

建议的走查顺序（按 `docs/accessibility.md` 的清单，Feed → Reader → 评论 →
Editor → Profile），每一步记录：机型、OS 版本、系统字号、亮/暗、步骤、结果。

需要说明的一点：本仓库没有 pixel golden 测试（`docs/visual-acceptance.md`
写明「当前状态：未启用」），因此「视觉」这一项只能靠人眼判断，建议在走查
记录里对每张截图标注「是否可接受」，以便后续决定要不要引入 golden。
""",
    },
    {
        "num": 364,
        "title": "[P1][Testing] 为 no-wave 部署补齐文章发布与媒体生命周期集成验收",
        "state": "仍有效",
        "labels": ["P1", "tests"],
        "url": "https://github.com/BrainEno/flutter-blog/issues/364",
        "evidence": """6 条验收标准全部未勾选，全部依赖一个「明确版本的 staging / test
后端」。

客户端侧已有的（本次评审已核对存在）：
- `lib/features/blog/data/publish/publish_queue_runner.dart` 与
  `test/unit/publish/publish_queue_runner_test.dart`——本地幂等与重试有测试；
- `lib/core/config/app_durations.dart` 的 `publishRetrySchedule` /
  `publishRetryAfter`——重试退避是一处配置；
- `docs/publish-queue.md` 记录了封面先上传并持久化 `cover_url`、文章失败后
  不重复上传封面的顺序。

但这些都只证明客户端自己的行为，无法证明目标部署的 `POST /articles` 是否
真的支持 `Idempotency-Key`、以及媒体 orphan 的清理策略。""",
        "comment": """状态复核（2026-12-06 评审）：

本条仍然有效，六条验收标准均未勾选，全部依赖一个「明确版本的 staging / test
后端」，这是 owner 侧的前置输入。

客户端侧能自己做的部分已经就位，本次评审已核对存在：
- `lib/features/blog/data/publish/publish_queue_runner.dart` +
  `test/unit/publish/publish_queue_runner_test.dart`——队列、幂等键与重试有
  本地测试；
- `lib/core/config/app_durations.dart` 的 `publishRetrySchedule` /
  `publishRetryAfter`——重试退避只有一处定义；
- `docs/publish-queue.md` 记录了「先单独上传封面并把 `cover_url` 持久化、
  之后重建文章不再重复上传」的顺序。

仍需 owner / 服务端提供的前置：
1. 一个明确版本的 staging 或 test 后端（不连生产）；
2. 该部署对 `POST /articles` 的 `Idempotency-Key` 的实际行为的答复；
3. 媒体 orphan 的清理/保留策略。

拿到前置后，建议的验证矩阵（按 issue 正文的「受控复现」）：
成功响应丢弃 → 用同一个幂等键重放 → 最终只有一篇文章；账号隔离；队列恢复；
封面上传成功但文章失败后重放不重复上传。
""",
    },
]
