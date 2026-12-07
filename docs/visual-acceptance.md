# 核心屏的视觉验收策略（#366）

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-07 @ 5817ae40

这一页回答一个具体问题：**「这一屏看起来对」要怎么被可复现地判定**。可复现的意思是
——同一条命令、同一台机器与换一台机器，得出的结论一样；结论变了，原因只有「画面真的
变了」，不是「跑在了别的操作系统上」。

清单里的每一屏都由 `test/widget/persona_sweep.dart` 的 `screens` 定义（屏名逐字取自
它的 `Screen('<name>', …)`），每一条「已钉住」都写成 `文件` → 「用例标题」，且被
`test/unit/core/docs_contract_test.dart` 核对：文件不存在、或那个标题在该文件里找不到，
就是红。**这份文档因此不是意图陈述，而是一张指向强制面的索引。**

## 噪音从哪来，这一页怎么处置它

| 噪音源 | 现象 | 本仓库的处置 |
| --- | --- | --- |
| 平台自带字体 | 同一句文案在 macOS / Windows / Ubuntu 上字宽不同，行尾换行点随之移动 | 自动化遍加载 **Ahem**（每个字固定 1em 的实心方块），宽度取「一个词能有多宽」的最宽情况；真实字宽的那一遍只判截断，见下 |
| 应用自带字体（Inter Tight / Instrument Serif） | 抗锯齿的字形边缘让对比度检查拿字形自身的两种灰去比背景 | 那一遍**不查对比度**，只查布局与单行截断（`test/widget/persona_sweep_fonts_test.dart`） |
| 像素级比对（截图 diff） | 字体渲染、emoji 字形、Flutter 版本升级都会改像素 | **未启用**，见「像素 golden 的启用条件」 |
| 结构级比对（语义树 + 排版） | 不经过字体栅格化，同一份代码在任何机器上写出同一个文件 | **已启用**，见「结构级 golden」 |
| 真机读屏与系统字号 | TalkBack/VoiceOver 的焦点顺序、Rotor、Dynamic Type 上限，测试环境里根本没有 | 不在本仓库能证成的范围，归 [#365] 与 `docs/accessibility.md` 的「四、只能靠真机/模拟器确认的部分」 |

所以这里的「视觉验收」目前是**结构级 golden**：语义树里的名字、控件的矩形是否 ≥
`NoWaveSizes.tapTarget`（48.0）、文字与它背后颜色的对比度比值、有没有 `BOTTOM
OVERFLOWED BY`、英文界面里有没有夹进中文——这些都是从 widget/semantics 树里读出来的
数字，不经过字体栅格化，因此跨平台可复现。

## 五屏清单

每屏四格。**复现**是能直接跑的命令；**画面必须成立**写的是可判定的事实（带数字的都
指向常量，不写「合适宽度」这种话）；**已钉住**是替这条事实站岗的测试；**测不到**是
这一屏剩下的人工活与其归属。

### `feed` ｜ 首页（列表）

- 复现：`flutter test test/widget/persona_sweep_test.dart`（6 个人设 × 顶部与滚到底两处审计）；
  只想收集发现而不失败：加 `--dart-define=PERSONA_SWEEP_REPORT=true`。
- 画面必须成立：加载中 / 错误 / 空 / 到底四种状态各有各的句子，不能靠转圈表达（见
  `test/unit/design/no_spinner_test.dart` → 「pages and sections do not spin」）；卡片上的
  标签、日期在 2× 字号与 320 dp 下仍是整行可读；刷新失败后重试不重复插条。
- 已钉住：`test/widget/localized_feed_search_test.dart` → 「large text and keyboard access work on an article card」；
  同文件 → 「refresh errors and repeated retries preserve the feed」；`test/widget/a11y_text_scale_test.dart`
  → 「the empty/error status stays readable and announced」。
- 测不到：图片解码后的真实视觉密度、长句在真实字体下的换行位置（那一遍只判单行截断）。

### `article (guest)` / `article (signed in)` / `article (text-size sheet)` ｜ 阅读页

- 复现：`flutter test test/widget/reader_text_size_test.dart test/widget/persona_sweep_test.dart`。
- 画面必须成立：正文列宽被 `NoWaveSizes.contentColumn`（680.0）夹住，宽屏上不摊成
  一整行；文内字号是**相对阅读文本的比例**而不是绝对像素，所以切字号时读者停在同一
  处；标题、作者、封面三者任一为空时头部仍成立。
- 已钉住：`test/widget/a11y_text_scale_test.dart` → 「the reader header keeps its title, author and cover」；
  `test/widget/reader_text_size_test.dart` → 「at a large system text size the steps stack, names whole」。
- 测不到：真实字体下的行距观感、代码块/引用块的排版节奏；朗读播放的原机音频表现。

### `login` / `signup` / `login (rejected)` ｜ 认证表单

- 复现：`flutter test test/widget/localized_auth_test.dart test/widget/persona_sweep_test.dart`。
- 画面必须成立：表单被 `NoWaveSizes.formMeasure`（480.0）限定（`lib/features/auth/presentation/widgets/auth_frame.dart`），
  窄屏下退化为满宽而不是横向溢出；密码首尾空格不被吃掉（那是用户输入的一部分）；被拒
  登录后的错误行既可见又被播报；最小 iPhone 尺寸 + 2× 字号下提交键仍可点。
- 已钉住：`test/widget/localized_auth_test.dart` → 「login preserves leading and trailing password spaces」。
- 测不到：真实键盘（含第三方输入法候选窗）遮挡提交键的情形。

### `profile` ｜ 个人中心

- 复现：`flutter test test/widget/profile_page_test.dart test/widget/persona_sweep_test.dart`。
- 画面必须成立：未读数以徽标形式出现时必须是**一行**，超上限就显式封顶而不是换行或
  截断；只有服务端说过 `denied` 才隐掉编辑入口行，`unknown`（没答过）必须保留入口；
  主题切换要立刻生效且重启后仍是那个值。
- 已钉住：`test/widget/profile_page_test.dart` → 「a large count is capped so the row stays one line」；
  同文件 → 「the catalogue row follows the same role rule」；同文件 → 「an editor is offered the row, and unknown role keeps it」。
- 测不到：账号在真实部署上的角色结论（要连那个服务器）；导出类长操作的真实耗时体感。

### `author page` ｜ 作者主页

- 复现：`flutter test test/widget/author_page_test.dart test/unit/core/article_resource_opener_test.dart`。
- 画面必须成立：白名单外的链接（`javascript:`、`file:`、`data:`、`intent:`、带
  user:pass 的 http）**不出现可点的按钮**——按钮的 `onPressed` 为 `null`，因此不存在
  通向 `launchUrl` 的路径；头像地址为空时不预留空洞。
- 已钉住：`test/widget/author_page_test.dart` → 「a plain http(s) website address stays tappable」；
  白名单与 `launchUrl` 收在同一个门里那件事由 `test/unit/core/article_resource_opener_test.dart` 逐形状钉。
- 测不到：**在真机上点一下**是否把链接交给了预期的外部应用（这一步要 `WEB_BASE_URL`
  已配置的部署，归 [#369] 剩下那格）。

## 公共那一遍跑的具体是什么

`test/widget/persona_sweep.dart` 的头部注释是权威说明，摘要如下（改检查项时要同时改
那份注释，别只改这里）：

1. 布局不溢出、不抛异常；
2. 每个可点控件 ≥ 48×48（用的是应用自己的 `NoWaveSizes.tapTarget`，比 iOS 的 44 pt 严）；
3. 每个可点控件有读屏能念出来的名字；
4. 文字相对其背后颜色满足 WCAG 对比度下限；
5. 单行的标签、按钮、名字、日期不被截断（多行标题按设计截断不算问题）；
6. 英文界面里不出现中文。

第 2 条在别处还有一份不依赖人设的独立断言：`test/unit/design/design_tokens_test.dart` →
「every tappable component is at least 48pt tall」。第 1 条里「没有转圈」的例外名单也不许变成长期豁免：
`test/unit/design/no_spinner_test.dart` → 「the allowlist does not outlive the code it excuses」。

被应用栏挡住一半的控件如果顶部那一遍已通过点击区检查，不再重复报——那是滚动遮挡，
不是控件太小。

## 结构级 golden

> 结构级 golden：已启用，5 屏（`feed`、`article`、`login`、`profile`、`author`）

这一层回答的是「这一屏**有什么**」，不是「这一屏**像不像**」。

像素 golden 问的是「昨天这张图长什么样」，而答案由机器给：另一台 runner 把同一个字形
栅格化出半个像素的差别，比对就红了，而红的原因没人能动手改。结构级 golden 问的是
「这一屏上有什么」——读屏能到达的控件、它念出来的字、这些字用什么字号排版、每个东西
占住哪个框。每一个数字都从 widget 树里读出来，不经过字体栅格化，所以同一份代码在
任何机器上写出同一个文件，文件变了就是屏幕变了。

这一层补的是既有规则补不上的那一格。仓库里已经有「点按目标 ≥ 48pt」「对比度下限」
「不溢出」「英文界面不夹中文」这些门禁，它们说的是**必须成立**；golden 说的是**现在
是这样**，所以一次有意的改动（新加一个动作、改一个按钮的措辞）会以一份评审能读的
diff 出现，一次没打算做的改动会以一份没人能解释的 diff 出现。

### 五屏

| golden | 屏 | 上面「五屏清单」里的那一屏 |
| --- | --- | --- |
| `feed` | 首页（列表） | `feed` |
| `article` | 阅读页 | `article (guest)` |
| `login` | 认证表单 | `login` |
| `profile` | 个人中心 | `profile` |
| `author` | 作者主页 | `author page` |

issue #443 的建议方案列的是 Feed、Reader、Comments、Editor、Profile。这一页的五屏是
准的：验收标准指向的是这一页，而这一页的五屏正是 `test/widget/persona_sweep.dart`
已经打开的那五屏，于是 golden 与人设扫描可以并排读。Comments 与 Editor 没有进这一
版：评论动作与编辑器各自另有钉住它们的用例（见「五屏清单」里各屏的「已钉住」）。

- 已钉住：`test/widget/structural_golden_test.dart` → 「the feed keeps the recorded structure」；
  同文件 → 「the reader keeps the recorded structure」；同文件 →
  「the sign-in form keeps the recorded structure」；同文件 →
  「the profile keeps the recorded structure」；同文件 →
  「the author page keeps the recorded structure」。

### 基线从哪来，怎么重录

- 基线在 `test/goldens/<name>.structure.txt`。每一份都是**录**出来的，不是手写的：
  捕获的代码在 `test/support/structural_golden.dart`，清单在
  `test/support/structural_golden_screens.dart`。
- 本仓库的沙箱没有 Flutter/Dart SDK，所以唯一能录基线的机器是 CI。
- **比对与写回是两个工作流，分开是有意的。**
  - `.github/workflows/ci.yml` 的 `structural-goldens` 作业**只读**：它拿仓库里已有的
    基线做严格比对（`--dart-define=GOLDEN_STRICT=true`），并把捕获作为产物上传。
    这个作业只有 `contents: read`，它不录、不写、不提交——判定基线的那个东西，
    不该同时有权改写基线。
  - `.github/workflows/update-goldens.yml` 是**唯一**能写回分支的地方，只有手动触发
    （`workflow_dispatch`）。它分三步：`goldens / record` 录并上传基线，
    `goldens / update` 是唯一持有 `contents: write` 的阶段，校验分支没有移动之后
    复制、提交、推送，`goldens / verify` 再按新提交触发一次 `ci.yml` 并等那次
    运行的结果。每一步失败都硬失败，推送失败不会降级成警告。
  - 为什么写回要手动：往别人的分支上提交是副作用。自动写回意味着贡献者会在自己的
    分支上看到一个自己没写、也解释不了的提交；而一次有意的结构改动，本来就该由改动
    的人在 PR 里说清楚，而不是让机器替他改证据。
- 本地重录：`flutter test --dart-define=GOLDEN_UPDATE=true test/widget/structural_golden_test.dart`，
  然后把 `test/goldens/` 下的变化一起提交。改了 UI 的人不必先跑这一步——CI 会把差异
  摊在 PR 上，评审看那份 diff 就行。
- 改了 UI 而没打算改结构时，那份 diff 就是「没打算做」的证据。

### 这一层不替代什么

它不比像素，所以它看不见渐变、阴影、圆角的具体弧度和字形的形状；那些由
`test/widget/persona_sweep.dart` 那一遍的对比度与溢出检查负责。像素 golden 仍然是
「未启用」，原因见下一节。

## 像素 golden 的启用条件

**当前状态：未启用**（`test/` 下没有任何 `matchesGoldenFile`）。要让像素比对有意义，
缺的不是一个 flag，而是三件同时成立：

1. **只在固定 runner 上生成与比对**。CI 现在跑 ubuntu/macos/windows 三家，三家字体的
   栅格化结果必然不同；golden 只能由其中一个（建议 ubuntu-latest）判定，另两家跑结构级
   断言。
   「固定」不只是指「同一家 OS」：2026-12-07 macOS 那一档的 runner 从 Apple Silicon 换成了
   Intel（`macos-26-intel`，见 [CI 可观测性](ci-observability.md)），同一家 OS 的字形栅格化
   结果照样会变。所以这一条真正要求的是**锁死一个具体的 runner 标签**，而不是「macOS 就
   够了」；真正做判定的 `goldens / structural` 作业跑在 `ubuntu-latest` 上，这一档不受影响。
2. **字体固定**。要么加载仓库自带的 Inter Tight / Instrument Serif 并断言加载成功，要么
   在 Ahem 下生成——后者失去「真实观感」的价值，所以第 1 条与这一条必须一起动。
3. **有重生成流程**。golden 一旦入库就是二进制资产，改 UI 的人必须能在本地
   `flutter test --update-goldens <file>` 之后把 diff 摊在评审里；CI 只负责「比对」，
   不负责「替谁生成」。本仓库沙箱环境没有 Flutter/Dart SDK，因此**这条流程目前无法在
   本仓库内被验证**，这也是它停在「条件」而不是「做法」的原因。

在这三条成立之前，把「截图一致」写成验收标准会让下一次 Flutter 升级变成一场无人能解释
的红色雪崩——那种红既不是设计错了也不是代码错了，最后大家学会的是点 `--update-goldens`，
而那个动作恰好会把真的回归一起吸收掉。

## 与相邻文档的分工

- `docs/accessibility.md`：文案规则、加载态/动效、真机人工步骤清单（本文件的「测不到」
  那一格基本都归它的第四节）。
- `docs/agent-testers.md`：人设从哪来、为什么分两遍跑、报告模式。
- `docs/design-system.md`：组件目录与 token 清单（本文件引用的 `NoWaveSizes.*` 数字在那儿有
  定义处；`test/unit/core/docs_contract_test.dart` 保证每个 token 都有说明）。
- `test/unit/core/docs_contract_test.dart`：把本文件的引用与用例标题钉成活的。

[#365]: https://github.com/BrainEno/flutter-blog/issues/365
[#369]: https://github.com/BrainEno/flutter-blog/issues/369
