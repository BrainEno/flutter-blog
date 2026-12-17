# 架构与约定

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 42cf6a30

> 从根 README 移出（#298）。依赖注入按功能拆在 `lib/di/`（#304），组合根是
> `lib/init_dependencies.dart`。

按 feature-first + 核心层分层的简化整洁架构：

```
lib/
├── core/                  # 与业务无关的基础设施
│   ├── common/            # 全局 cubit（AppUser）与通用控件
│   ├── config/            # 配置值唯一来源：等待时长 app_durations、分页/上限 app_limits（#295）
│   ├── error/             # Failure 契约 + 异常映射（error_mapper）
│   ├── l10n/              # 界面语言、内容语言，以及 Failure/标签/作者名文案 helper
│   ├── network/           # 连接检查
│   ├── nowave/            # API 客户端（envelope/401 刷新/媒体上传）+ 会话管理
│   ├── secrets/           # 编译期环境（API base URL、WEB base URL）
│   ├── startup/           # 启动失败兜底界面（依赖初始化抛错时）
│   ├── storage/           # Drift/SQLite：建表、迁移与原始行读写（Isar 已于 #107 移除）
│   ├── theme/             # 主题与 ThemeBloc
│   ├── usecases/          # UseCase 抽象
│   └── utils/             # AppLogger、重试、Snackbar、分享/深链解析等
├── features/
│   ├── auth/              # 登录注册（no-wave /auth/*）
│   ├── blog/              # 文章域：datasources / repositories / usecases / bloc / pages
│   └── user/              # 个人资料
├── l10n/                  # ARB 目录（中文/英文）+ 生成物（git 忽略，pub get 生成）
├── router/                # go_router 路由（页面级 bloc 随页面创建销毁）；路径与跳转地址集中在 route_paths.dart（#295）
└── main.dart              # 入口 + 全局错误钩子
```

关键约定：

- **目录名只有一种拼法**（#420）：层目录用复数或单数各一个名字——`usecases`、
  `repositories`、`bloc`——不再同时存在 `usecase`/`usecases`、
  `repository`/`repositories`、`bloc`/`blocs`。每个 feature 的每层只有**一个根**：
  `presentation/bloc/` 在 `presentation/` 之下，不会再有 `features/user/bloc/`
  这样的第二个根。一个 feature 可以按业务域再分组（`domain/authoring/`、
  `data/notion_import/`），那不归这条管。`tool/ci/check_dir_layout.py` 按白名单
  检查这条规则。
- **数据流向**：UI → Bloc → Usecase → Repository（`Either<Failure, T>`）→
  Datasource。Repository 是唯一把异常翻译成 `Failure` 的地方。
- **认证意图只有一个闸门**（`lib/features/auth/domain/auth_intent_gate.dart`）：
  登录、注册、退出各自领一个单调递增的 intent，容器里只有一份（数据层、bloc 与
  账号安全的仓储都从容器取同一个实例）。数据层在采纳会话前后校验，bloc 用同一个
  id 决定要不要改写 UI 与缓存。**账号绑定的写**（改密码、改邮箱、请求验证邮件）
  只**观察**这个闸门，不自己领：改密码不决定谁在登录，自己领一个反而会把在途的
  登录取消掉；观察到已经有更新的 intent 出现就拒绝这次写入——那一刻会话代次还没
  变，光靠代次拦不住。密码找回是匿名流程（一次性令牌就是凭据，不带会话），没有
  会话可拦，因此不接这个闸门。
- **文章后端与 Notion bundle**：文章列表、详情、互动与发布仍由 no-wave `apps/api`
  提供。编辑器已支持用户主动导入或导出经 no-wave 后端处理的 Notion bundle；这不会
  直连 Notion API、读取 Notion 数据库或把 token 写入 App。
- **Notion 作为第二个运行时内容源**：读路径与装配都已落地，读者可以在设置里填一个
  Notion 集成令牌与一个 data source id，把 App 指向那个工作区。工作区是**只读**的：
  列表、详情与搜索做得到，其余读写方法回答 `source.unsupported`。工作区有自己的
  GetIt 作用域（`lib/di/notion_scope.dart`），压在远端作用域**之上**——GetIt 从最内层
  往外解析，压在上面的赢，关掉它后端的注册连同会话原样回来。**换源不是登出**：
  两台服务器、两份凭据，读者指着工作区看文章时仍然登录着后端。令牌只进平台安全存储，
  data source id 与活动目标进 app 自己的 metadata，都不进包、不进日志。所需抽象、风险
  与分期见 [Notion 内容源评估](notion-content-source-assessment.md)、
  [ADR-0013](adr/0013-runtime-content-source-switch-with-a-target.md) 与
  [多来源程序评估](multi-source-program.md)。
- **分层方向**：依赖只能从 feature 指向 `lib/core`，不能反向；`lib/core/storage`
  不得导入 Flutter UI 类型。规则由 `tool/ci/check_core_dependencies.py` 在 CI 中
  强制（`--root` 可对任意目录跑，unittest 也在真实仓库上验证）。
- **配置值单一来源**（#295）：超时、防抖、自动保存间隔、重试表与保留窗口写在
  `lib/core/config/app_durations.dart`；分页大小与行数上限写在
  `lib/core/config/app_limits.dart`；路由 `path:` 片段与页面跳转地址写在
  `lib/router/route_paths.dart`（动态段统一 `Uri.encodeComponent`）。调用方只引用
  常量；`test/unit/design/no_magic_durations_test.dart` 与
  `test/unit/core/route_paths_guard_test.dart` 拒绝在别处新增字面量。动画时长仍来自
  `NoWaveMotion`。
- **文章寻址双轨**：公开读 / 点赞按 slug（即 `Blog.id`），更新按服务端 UUID
  （`BlogModel.articleId`，仅写入路径使用）。
- **正文模型**：普通编辑器写入 no-wave `contentBlocks` v0 纯文本块（首张图
  视为封面）；只读的结构化 v0/v1 解析器保留块、行内样式与媒体顺序，转换为
  阅读和朗读共用的惰性 AST，不构造 HTML。未知/损坏格式明确警告。站点相对
  资源与头像（`/avatars/me.webp`，no-wave `validateProfileUrl` 允许的格式）
  仅按 `WEB_BASE_URL` 解析，不猜测 API origin；未配置时保留中性占位；
  不安全的 URL 不可交互、也不会被加载。作者主页的网站链接（服务端随资料返回的
  `websiteUrl`）与正文链接走同一个出口 `ArticleResourceOpener`
  （`lib/core/utils/article_resource_opener.dart`）：白名单判定与 `launchUrl`
  都收在那一处，返回值区分「被白名单拒绝」与「平台没有打开」，页面据此说不同的
  话；过不了判定的地址仍显示为可复制的文字，但不给可点按钮。于是 `lib/` 里只剩门
  这一个文件会调用 `launchUrl`（由 `test/unit/core/external_link_guard_test.dart`
  钉住），唯一例外是关于页那些编译期常量链接（`mailto:`、仓库地址）——它们不来自
  服务端，也就不需要白名单。
- **Failure 契约**（`core/error/failures.dart`）：`kind`
  （network/timeout/auth/permission/validation/storage/server/unknown）+
  面向用户的中文兜底 `message` + 稳定 `code` + 可选本地化标识 `l10nKey` +
  仅供诊断的 `cause`。UI 根据标识使用 ARB 资源显示本地化错误；原始异常
  文本不进入 UI（后端错误码经 `error_mapper` 分类）。
- **本地存储**：Drift (SQLite) 保存文章缓存、草稿、阅读历史与离线资料；
  会话通常保存在平台安全存储，不可用时可能回退 SQLite。新版草稿按后端、
  账号与文章隔离；旧版无归属草稿保留但不自动展示或分配，导出与降级限制见
  [旧草稿说明](unclaimed-drafts.md)。阅读历史按后端、账号与文章去重
  （`reading_history` 的主键含 `backend` 与 `source`），它本身是设备本地的，
  但换后端后新后端名下看不到旧后端写的行；退出时尽力清理。它归属的命名空间
  跟着**当前活动的来源**走：把 App 指向一个 Notion 工作区后，读进度记在该工作区
  自己的 `notion:<data source id>` 命名空间下，两个工作区不会共用一把键。
  离线资料按后端和账号隔离；旧版没有归属信息的资料缓存保留但不再展示，
  联网后重新获取。存储失败、已在途写入或系统备份可能使退出清理不完整，
  不承诺物理擦除。
- **首页离线范围**：本机只保存曾获取的文章，不会预下载完整站点；其他设备
  上的删除或更新可能尚未同步，图片也不保证已缓存。首页在连接探测离线或
  首次请求遇到网络/超时错误时显示本机缓存；服务端权限、校验等错误不会
  被伪装成缓存成功。同一次滚动固定使用首页选定的数据源：恢复网络后下拉
  刷新以重新选择；在线翻页期间断网则提示错误并保留已有列表。缓存按
  `updated_at DESC, id ASC` 排序，SQLite 执行分页，每页最多解码 10 条。
  在线「最新」在兼容服务器使用游标；旧部署回退 offset，缓存、热门、精选和关注
  仍使用 offset，列表变化时可能重复或遗漏。游标对高密度时间边界会明确停止并提示，
  不是完整快照；具体限制见 [首页分页说明](latest-feed-cursor.md)。下拉刷新可重新加载。
  v4 数据库迁移仅添加对应索引，不删除文章、草稿或其他本地数据；索引会占用
  少量额外空间，首次升级的耗时随缓存大小增长。回退到旧版前应备份数据库，
  旧版不保证能打开新版 schema。

## 公共模块索引

按**能力**而不是按目录组织的清单：写代码前先在这里找一遍，找到了就用，找不到
再自己写。这份清单存在的理由很具体——评审里出现过三次「已知有公共组件，却
在页面里又手写了一遍」：标签与分类标签各写了一套 48×48 的点击区（`NoWavePressable`
早就有了），二十处 `withAlpha` 写了字面量（`NoWaveOpacity` 早就有了），两个角标
cubit 各写了一套账号切换守卫。这些都不是不知道约定，而是**找不到已经有什么**。

所以这里每行给出：能力 → 入口符号 → 文件 → 一句话用法。

这张表不再是手写的：事实来源是 `docs/module-index.json`，检索入口是
`python3 tool/module_index.py search "<能力>"`，`tool/ci/check_module_index.py`
保证 JSON、这张表和代码三者不漂移。改索引要改 JSON，然后运行
`python3 tool/module_index.py render`；规则、豁免与流程见
[公共模块索引（可检索清单）](module-index.md)。

<!-- module-index:start -->
<!-- 由 `tool/module_index.py` 从 `docs/module-index.json` 生成。
     改 JSON，然后运行 `python3 tool/module_index.py render`；
     不要手改这张表 - `tool/ci/check_module_index.py` 会比对。 -->

### 按压与反馈

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 下拉刷新 | `NoWaveRefresh` | `lib/core/design/components/no_wave_refresh.dart` | 无 spinner 的下拉刷新；刷新中的状态自己传进去，不要另写一套刷新控件。 |
| 可按压面 | `NoWavePressable` | `lib/core/design/components/no_wave_pressable.dart` | 包住可点内容；自带按下下沉、焦点/悬停洗色。`sink: false` 用于不该缩放的短标签。（同文件另有公开名 `NoWavePressState`） |
| 按压时的箭头 | `NoWavePressArrow` | `lib/core/design/components/no_wave_pressable.dart` | 放在可按压行末尾；按下/悬停/聚焦时前移一格。 |
| 文字链接按钮 | `NoWaveLinkButton` | `lib/core/design/components/no_wave_link_button.dart` | 行内的链接式按钮；不要用 Material 的 `TextButton`，它有自己的圆角和内边距。 |

### 按钮与确认

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 主次按钮 | `NoWaveButton` | `lib/core/design/components/no_wave_button.dart` | 页面主行动与次行动的按钮；`NoWaveButton.primary` 是纸墨配色的那一种。（同文件另有公开名 `NoWaveButtonVariant`） |
| 确认对话框 | `showNoWaveConfirmDialog` | `lib/core/design/components/no_wave_confirm_dialog.dart` | 破坏性或不可逆动作的二次确认；不要直接用 `AlertDialog`。 |

### 状态与占位

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 列表末尾标记 | `NoWaveEndMark` | `lib/core/design/components/no_wave_end_mark.dart` | 列表到底的标记；分页结束用它收尾。 |
| 加载文案 | `NoWaveLoadingLabel` | `lib/core/design/components/no_wave_loading_label.dart` | 整页或整块的加载文案；不要自己拼「加载中…」。 |
| 忙碌指示 | `NoWaveBusyMark` | `lib/core/design/components/no_wave_busy_mark.dart` | 按钮或局部区域的转圈指示；整页等待用 `NoWaveLoadingLabel`。 |
| 提示条 | `NoWaveNotice` | `lib/core/design/components/no_wave_notice.dart` | 页面内的横幅提示；瞬时反馈用 `showSnackBar`。（同文件另有公开名 `NoWaveNoticeTone`） |
| 空态与错误态 | `NoWaveStatus` | `lib/core/common/widgets/no_wave_status.dart` | 一整页或一块区域的「没有内容 / 出错了」；带可选的行动按钮。 |
| 角标 | `NoWaveBadge` | `lib/core/design/components/no_wave_badge.dart` | 图标上的小计数；账号维度的未读数用 `AccountScopedCountCubit` 取数。（同文件另有公开名 `NoWaveBadgeTone`） |
| 骨架屏 | `NoWaveSkeleton` | `lib/core/design/components/no_wave_skeleton.dart` | 加载中的占位块；列表骨架用 `NoWaveSkeletonList`，段落用 `NoWaveSkeletonBlock`。（同文件另有公开名 `NoWaveSkeletonBlock`、`NoWaveSkeletonDivider`、`NoWaveSkeletonLine`、`NoWaveSkeletonList`） |

### 版面与转场

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 分栏容器 | `NoWaveColumn` | `lib/core/design/components/no_wave_column.dart` | 页面的竖向版面；间距走 `NoWaveSpacing`。 |
| 列表注记 | `NoWaveListNote` | `lib/core/design/components/no_wave_list_note.dart` | 列表项下面的一行小字说明。 |
| 区块标题 | `NoWaveSectionHead` | `lib/core/design/components/no_wave_section_head.dart` | 设置类页面的区块标题。 |
| 区块标题与眉标 | `NoWaveSectionHeading` | `lib/core/common/widgets/no_wave_section_heading.dart` | 长文与详情页的区块标题；上面的眉标用 `NoWaveEyebrow`。（同文件另有公开名 `NoWaveEyebrow`） |
| 淡入转场 | `NoWaveFadeTransition` | `lib/core/design/components/no_wave_fade_transition.dart` | 淡入淡出的页面转场；时长走 `NoWaveMotion`。 |
| 页面进入转场 | `NoWaveEntrance` | `lib/core/design/components/no_wave_entrance.dart` | 新页面的入场；淡入淡出用 `NoWaveFadeTransition`。（同文件另有公开名 `NoWaveEntranceScope`、`NoWaveEntranceScopeState`） |

### 导航

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 印记切换器 | `NoWaveStampSwitcher` | `lib/core/design/components/no_wave_stamp_switcher.dart` | 两三个互斥选项之间的切换（像邮戳那样盖上去）。 |
| 应用字标 | `NoWaveWordmark` | `lib/core/common/widgets/no_wave_wordmark.dart` | 应用名字的字标；品牌资源在 `tool/brand`。 |
| 底部标签栏 | `NoWaveTabBar` | `lib/core/design/components/no_wave_tab_bar.dart` | 底栏；每个目的地用 `NoWaveTabDestination` 描述。（同文件另有公开名 `NoWaveTabDestination`） |
| 整页报头 | `NoWaveMasthead` | `lib/core/common/widgets/no_wave_masthead.dart` | 整页顶部的报头；页内窄条用 `NoWaveRunningHead`。 |
| 滑动标签页 | `NoWaveSlidingTabs` | `lib/core/design/components/no_wave_sliding_tabs.dart` | 可滑动的分段标签；每个标签用 `NoWaveSlidingTab` 描述。（同文件另有公开名 `NoWaveSlidingTab`） |
| 返回顶部 | `NoWaveReturnToTop` | `lib/core/design/components/no_wave_return_to_top.dart` | 长列表滚到底后出现的回到顶部；出现与否由 `NoWaveReturnToTopState` 决定。（同文件另有公开名 `NoWaveReturnToTopState`） |
| 阅读进度 | `NoWaveReadingProgress` | `lib/core/design/components/no_wave_reading_progress.dart` | 正文页顶部的阅读进度线。 |
| 页内报头 | `NoWaveRunningHead` | `lib/core/design/components/no_wave_running_head.dart` | 正文页顶部的窄条；整页的报头用 `NoWaveMasthead`。 |

### 通用控件

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 主题切换按钮 | `ThemeToggleButton` | `lib/core/common/widgets/theme_toggle_button.dart` | 切换纸墨主题的按钮；主题状态由 `AppThemeModePresentation` 读出。 |
| 头像 | `NoWaveAvatar` | `lib/core/common/widgets/no_wave_avatar.dart` | 圆形头像与占位；图片地址用 `resolveAvatarUrl` 解析。 |
| 菜单组 | `NoWaveMenuGroup` | `lib/core/common/widgets/no_wave_menu_group.dart` | 一组带标题的行动行。 |
| 行动行 | `NoWaveActionRow` | `lib/core/common/widgets/no_wave_action_row.dart` | 设置类页面里的一行可点项；一组行动行用 `NoWaveMenuGroup`。 |
| 语言菜单按钮 | `LanguageMenuButton` | `lib/core/common/widgets/language_menu_button.dart` | 切换界面语言的按钮；标签文案用同文件的 `languageLabel`。（同文件另有公开名 `languageLabel`） |

### 反馈出口

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 全局提示条宿主 | `rootScaffoldMessengerKey` | `lib/core/utils/global_snackbar.dart` | 挂在 `MaterialApp.router` 上的根 messenger key；页面级反馈仍走 `showSnackBar`。 |
| 提示条出口 | `showSnackBar` | `lib/core/utils/show_snackbar.dart` | 唯一的 SnackBar 出口；页面不要直接调 `ScaffoldMessenger.of(context).showSnackBar`。（同文件另有公开名 `NoWaveSnackBarContent`） |

### 格式化与工具

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| OPC 包写入 | `buildLocalDocxPackage` | `lib/features/local_library/domain/local_docx_package.dart` | 把若干 part 装进一个 ZIP 容器（本地头 + 中央目录 + EOCD + CRC-32），`[Content_Types].xml` 排第一。它不知道 Word 是什么；不可信归档的读取不走这里，那是 `ZipArchive` 的位置，而两边的数字都取自 `zip_format.dart` 这一份。 |
| ZIP 格式常量与校验 | `ZipFields` | `lib/core/archive/zip_format.dart` | 记录签名、字段偏移、通用位与压缩方法，加一个 `zipCrc32`。写侧（`local_docx_package.dart`）与读侧（`zip_archive.dart`）共用同一份数字：同一个包的偏移在两处说法不同就是坏文件，不是两种策略。这些不进 `AppLimits`——改这里只会产出一个谁也都打不开的包。（同文件另有公开名 `zipCrc32`） |
| 不可信归档读取 | `ZipArchive` | `lib/core/archive/zip_archive.dart` | 读陌生人写的 ZIP：目录必须在文件末尾闭合、ZIP64 与分片一律拒绝、条目上限由调用方给，内容要同时兑现条目声明的长度与 CRC-32，解压边解边按上限截断。哪个条目重要、名字是什么意思、总共能装多少内容都不在这里决定——Notion 导入与 OPC 包识别各有各的答案。不要再手写第二个归档解析器。（同文件另有公开名 `ZipArchiveEntry`、`ZipArchiveFormatException`、`ZipArchiveProblem`） |
| 图片选择 | `pickImage` | `lib/core/utils/pick_image.dart` | 从相册选图；失败抛 `PickImageException`，成功给出 `PickedImage`。（同文件另有公开名 `PickImageException`、`PickedImage`） |
| 头像地址 | `resolveAvatarUrl` | `lib/core/utils/avatar_url.dart` | 把服务端给的相对或绝对头像地址解析成可显示的 URL；不猜 API origin。 |
| 搜索防抖 | `SearchDebounce` | `lib/core/utils/search_debounce.dart` | 输入框的防抖；`dispose()` 里释放。 |
| 日期与数字格式 | `formatDate` | `lib/core/utils/format_date.dart` | 按 locale 输出日期；不要自己拼。同文件还有相对时间、百分比和数字的写法。（同文件另有公开名 `formatDateline`、`formatNumber`、`formatPercent`、`formatRecent`、`formatWeekdayShort`） |
| 本机库导出为 Word | `buildLocalLibraryDocx` | `lib/features/local_library/domain/local_docx_document.dart` | 整库一个 `.docx`：用渲染时同一套 Markdown 语法映射成 WordprocessingML，返回字节与损失清单（`mediaDropped` / `formatFlattened` / `metadataDropped`）。只写不读（ADR 0015）；样式都在 `styles.xml` 里定义，别处不要自己拼 OOXML。 |
| 稳定哈希 | `stableHash32` | `lib/core/utils/stable_hash.dart` | 跨次运行一致的 32 位哈希；缓存键、去重都用它，别用 `Object.hash`。 |
| 认出 Word 文件 | `looksLikeLocalDocx` | `lib/features/local_library/domain/local_docx_package.dart` | 按内容判断字节是不是 Word 文档，不看文件名：目录读得动就照中央目录点名「word/document.xml」与「[Content_Types].xml」这两个 part，读不动（截断、ZIP64、分片）才退回开头 `localLibrarySniffBytes` 字节的粗判。导入侧用它给出「这是 Word 文件，还读不回来」，而不是让二进制去撞文本解码器。 |
| 预计阅读时长 | `calculateReadingTime` | `lib/core/utils/calculate_reading_time.dart` | 由正文算出预计阅读时长；不要在页面里另算一套字数/速度。 |

### 链接与分享

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 分享文章 | `shareArticle` | `lib/core/utils/article_share.dart` | 把文章交给系统分享面板；网页地址、分享文字和摘要用同文件的几个函数。（同文件另有公开名 `articleWebUrl`、`articleWebUrlFor`、`shareArticleText`、`shareSummary`） |
| 外部链接唯一出口 | `ArticleResourceOpener` | `lib/core/utils/article_resource_opener.dart` | **唯一**调用 `launchUrl` 的地方；它做白名单判定，页面按返回值说不同的话。（同文件另有公开名 `ArticleResourceLaunch`、`ArticleResourceOutcome`） |
| 外链白名单 | `resolveArticleResourceUrl` | `lib/core/utils/article_resource_url.dart` | 判定一个地址能不能打开：http(s) 且无凭据，站内相对地址按 `WEB_BASE_URL` 解析。（同文件另有公开名 `isValidArticleResourceUrl`） |
| 深链解析 | `articleLocationFromDeepLink` | `lib/core/utils/article_deep_link.dart` | 把进来的 URI 解析成路由位置；scheme、host 与网页路径段由内容源声明，同文件的常量是它的别名。（同文件另有公开名 `initialLocationForRoute`、`kArticleDeepLinkHost`、`kArticleDeepLinkScheme`、`kArticleWebPathSegment`、`nowaveArticleLink`） |

### 网络与重试

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 连接中断重试 | `retryOnConnectionClosed` | `lib/core/utils/retry_on_connection_closed.dart` | 连接在响应前断掉时的指数退避重试；退避时长走 `AppDurations`。 |

### 诊断

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 日志 | `AppLogger` | `lib/core/utils/app_logger.dart` | 开发期日志与内存诊断缓冲；不要把令牌、邮箱、密码或正文写进去。 |
| 诊断导出正文 | `composeDiagnosticsExport` | `lib/core/utils/diagnostics_report.dart` | 拼出导出的纯文本；脱敏、条数上限与格式标签都在同文件。（同文件另有公开名 `describeDiagnosticsWindow`、`kDiagnosticsExportFormat`、`kDiagnosticsExportMaxEntries`、`redactDiagnosticsText`） |
| 诊断抬头 | `buildDiagnosticsHeader` | `lib/core/utils/diagnostics_header.dart` | 导出文件抬头：版本、构建、平台、语言与 API origin。 |
| 诊断文件导出 | `DiagnosticsFileExporter` | `lib/core/utils/diagnostics_file_export.dart` | 把诊断正文写成文件并交给系统分享；导出动作的结果用 `DiagnosticsExportAction` 区分。（同文件另有公开名 `DiagnosticsExportAction`、`DiagnosticsFileSharer`） |
| 诊断缓冲 | `DiagnosticsBuffer` | `lib/core/utils/diagnostics_buffer.dart` | 有界的进程内诊断记录；只留类别、状态码、路径和耗时，不留正文。（同文件另有公开名 `DiagnosticsEntry`） |

### 配置与常量

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 分页与上限 | `AppLimits` | `lib/core/config/app_limits.dart` | 页大小、行数上限、搜索/分页边界的唯一来源；页面里不写数字。 |
| 时长 | `AppDurations` | `lib/core/config/app_durations.dart` | 超时、防抖、自动保存、保留窗口的唯一来源。 |
| 编译期配置 | `AppSecrets` | `lib/core/secrets/app_secrets.dart` | `API_BASE_URL`、`WEB_BASE_URL`；编译期注入，不要在运行时猜。 |
| 路由路径 | `RoutePaths` | `lib/router/route_paths.dart` | 路径与跳转地址；动态段统一 `Uri.encodeComponent`。路径段常量在 `RouteSegments`。 |
| 透明度档位 | `NoWaveOpacity` | `lib/core/design/design_tokens.dart` | 页面用到的透明度只从这里取；写 `withAlpha(0.5)` 这样的字面量就是重复实现。其余令牌见设计系统文档。 |

### 契约与本地化

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 失败契约 | `Failure` | `lib/core/error/failures.dart` | 按 `code` / `l10nKey` 本地化；原始异常文本不进 UI。分类见 `FailureKind`。 |
| 失败文案 | `localizedFailure` | `lib/core/l10n/failure_l10n.dart` | 把稳定 failure code 翻成本地化文案；没有对应文案时用 `localizedFailureOr` 的兜底。（同文件另有公开名 `localizedFailureOr`） |
| 标签本地化 | `localizedTag` | `lib/core/l10n/tag_l10n.dart` | 把服务端的标签值翻成本地化名字；内置标签在同文件里。 |
| 界面语言 | `ContextL10n` | `lib/core/l10n/l10n.dart` | 页面读本地化字符串的入口；当前 locale 用 `resolveAppLocale` 解析。（同文件另有公开名 `resolveAppLocale`） |

### 共享流程

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 分类轴分页状态 | `TaxonomyPaging` | `lib/features/blog/presentation/bloc/taxonomy_articles/taxonomy_paging.dart` | 标签与分类共用的分页事实：已经走到第几行、还有没有下一页、下一页是否在路上、上一次失败的原因；状态之间怎么移动只有一份规则。 |
| 标签与分类浏览 | `TaxonomyArticlesFlow` | `lib/features/blog/presentation/bloc/taxonomy_articles/taxonomy_articles_flow.dart` | 标签与分类共用的分页、去重与状态流程；寻址、失败码和状态文案由各 bloc 自己覆写。 |
| 账号级计数角标 | `AccountScopedCountCubit` | `lib/core/common/cubits/account_scoped_count_cubit.dart` | 账号维度的未读数徽标基类：身份订阅、账号围栏、单飞守卫、关闭清理只有一份；子类只提供 `readCount(fence)` 并在构造函数末尾调 `start()`。 |

### 内容源与身份

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| Notion API origin | `kNotionApiOrigin` | `lib/core/content_source/content_source.dart` | 所有 Notion 工作区共用的 API origin；它说明请求去哪里，不说明数据是谁的——身份在 data source 里。 |
| Notion 命名空间派生 | `notionNamespaceFor` | `lib/core/content_source/content_source.dart` | 给定 data source id 得出 Notion 行的命名空间（`notion:<id>`）；不按 origin 派生，因为所有工作区共用同一个 origin。 |
| Notion 探活路径 | `kNotionMeProbePath` | `lib/core/content_source/content_source.dart` | Notion 没有健康检查端点，探活用「这个 token 是谁的」代替；200 说 origin 通且凭据可用，401 说凭据不可用。 |
| Notion 来源派生 | `notionContentSource` | `lib/core/content_source/content_source.dart` | Notion 来源的唯一派生点：命名空间、只读能力、origin 与探活路径都出自这里；没有公开页面，所以没有分享链接。 |
| 上下文取来源 | `ContentSourceContext` | `lib/core/content_source/content_source_scope.dart` | `BuildContext` 上的来源扩展：当前子树的能力、当前来源、以及按 id 问某个来源；先读最近的作用域，再退回启动来源。 |
| 上次切换结果 | `lastBackendSwitchOutcome` | `lib/core/content_source/backend_switch_service.dart` | 刚那次切换的结果，给替换掉的那棵树之后的新树看；null 表示没有可报告的事。 |
| 上次换源结果 | `lastSourceSwitchOutcome` | `lib/core/content_source/source_switch_service.dart` | 换源那一下的结果，给被换掉之后才建起来的那棵树看：换源丢弃的正是提问界面所在的来源作用域。 |
| 信息流顺序 | `BlogFeedKind` | `lib/core/content_source/feed_kind.dart` | 一个来源的信息流可以按哪几种顺序读；能力声明里按集合给出，界面只渲染来源真正支持的那几个标签页。（同文件另有公开名 `allBlogFeedKinds`） |
| 公开链接形状 | `PublicArticleLink` | `lib/core/content_source/public_article_link.dart` | 一个来源的文章在 app 之外怎么寻址：网页 origin、路径段与自定义 scheme；没有公开页面的来源就没有它。 |
| 内容源标识 | `ContentSourceId` | `lib/core/content_source/content_source.dart` | 来源的稳定标识（nowave / notion / local）；线上字符串由 `wireName` 给出，不写死枚举序号。 |
| 写入作用域 | `WriteScope` | `lib/core/content_source/write_scope.dart` | 写入所代表的「代表谁」的令牌；故意是空标记类型，领域层只传递、不读取，由各来源在自己的边界上认领。 |
| 切换协调 | `BackendSwitchCoordinator` | `lib/core/content_source/backend_switch_service.dart` | 同一时刻只允许一次换后端；它属于根容器，所以这条规则跨远端作用域依然成立（ADR 0012）。（同文件另有公开名 `BackendSwitchStage`） |
| 切换结果 | `BackendSwitchOutcome` | `lib/core/content_source/backend_switch_service.dart` | 一次换后端的结果；除 `switched` 外都表示「什么都没变」。 |
| 切换记录 | `BackendSwitchRecord` | `lib/core/content_source/backend_switch_service.dart` | 一次换后端的结构化记录：两个 origin、起止与耗时、结果、失败的阶段、是否回滚、容器代数；不含任何错误原文。（同文件另有公开名 `BackendSwitchFailure`） |
| 后端白名单 | `ApiOriginAllowlist` | `lib/core/content_source/api_origin_allowlist.dart` | 编译期写死的可切换 origin 列表；运行期切换只能从中选，一个 origin 时不提供切换。 |
| 命名空间派生 | `contentSourceNamespaceFor` | `lib/core/content_source/content_source.dart` | 来源的行所归属的命名空间；远端来源缺 origin 时抛错，不编一个空命名空间。 |
| 当前来源 | `activeContentSource` | `lib/core/content_source/content_source_scope.dart` | 当前生效的来源；不在任何作用域里时退回注册表给出的启动来源。 |
| 当前来源能力 | `activeSourceCapabilities` | `lib/core/content_source/content_source_scope.dart` | 当前来源的能力；连注册表都没有时给「没有能力」，入口因此被隐藏而不是坏掉。 |
| 待写缓冲条目 | `PendingBufferWriter` | `lib/core/content_source/pending_buffer_writer.dart` | 一份未落盘的文本与它的写盘动作。 |
| 待写缓冲登记 | `PendingBufferWriters` | `lib/core/content_source/pending_buffer_writer.dart` | 打开中的编辑器登记的未落盘文本；换后端前先把它们写到磁盘上。 |
| 抄进本机库 | `LocalArticleCopier` | `lib/features/local_library/domain/local_article_copy.dart` | 把别的来源的一篇文章变成本机的一篇普通文章：先 `buildLocalArticleCopyPlan` 问「会不会写、写什么、丢了什么」，再 `applyLocalArticleCopy` 落笔。入口只看 `copyToLocalLibrary`，不看是哪个源。 |
| 换后端服务 | `BackendSwitchService` | `lib/core/content_source/backend_switch_service.dart` | 换后端的顺序就是契约：先查白名单，再把未落盘文本写到磁盘，再清会话，最后才换 origin。 |
| 探活路径 | `kNowaveHealthProbePath` | `lib/core/content_source/content_source.dart` | no-wave API 的探活路径；写在拥有它的来源里，网络层不硬编码某个后端的 URL 布局。 |
| 文章引用 | `ArticleRef` | `lib/core/content_source/article_ref.dart` | 「哪一篇文章」的唯一答案：一个来源加一个 id；serverId 与 revision 是写入要用的两个facet，不属于身份。 |
| 文章的作者日期 | `LocalArticle` | `lib/features/local_library/domain/local_article.dart` | 本机一篇普通文章。`authoredAt` 是**文章自己的日期**（front matter 的 `authored_at`/`date`，其次文件修改时间，都没有就是 null），和 `updatedAt`（设备写这一行的那一刻）是两件事：写回 Notion 的日期栏只允许前者。备份格式到 v3 才带这个字段，v2 文件的校验和仍按 v2 形状计算，所以旧文件不会被误判成损坏。 |
| 文章页路径段 | `kNowaveArticlePathSegment` | `lib/core/content_source/public_article_link.dart` | 公开网页应用放文章页的路径段。 |
| 本机 Markdown 批量导入 | `readMarkdownImportBatch` | `lib/features/local_library/domain/local_article_markdown_import.dart` | 多选 `.md` 文件读成本机文章：`markdownImportId` 用**文件内容的摘要**当 id（不是文件名、不是修改时间），所以同一批文件再按一次得到「已在库里」而不是两份库；`buildLocalArticleMarkdownPlan` 把它变成 `LocalArticleImportPlan`，交给既有的 `applyLocalArticleImport` 落笔。平台侧只有 `LocalArticleMarkdownImporter` 一个口子（四条 seam），额度在 `AppLimits.markdownImport*`。代价写死在注释里：内容改了就是另一篇，旧的不会被替换。 |
| 本机命名空间 | `localSourceNamespace` | `lib/core/content_source/content_source.dart` | 本机库的行所归属的命名空间；固定值，不随 origin 变化。 |
| 本机文章的身份 | `LocalArticleIds` | `lib/features/local_library/domain/local_article.dart` | `local:` 前缀的三道关：`ensureLocalId`（写入前拒绝 no-wave slug 与 Notion page id）、`newDraftSlot`（只有缓冲区、永远不是行）、`fromDigest`（给一个没有 id 的文件按内容派生稳定 id：FNV-1a 64 加字节长度，钉在公开向量上）。别处不要自己拼 `local:` 字符串。 |
| 来源作用域 | `ContentSourceScope` | `lib/core/content_source/content_source_scope.dart` | 把一个来源包在子树外，让 widget 问「我能做什么」而不点名来源。 |
| 来源切换拒绝 | `SourceSwitchRefusal` | `lib/core/content_source/source_switch_service.dart` | 目标没配置好时抛出的拒绝，带稳定 code 而不是句子；界面按 code 给出本地化文案。 |
| 来源切换服务 | `SourceSwitchService` | `lib/core/content_source/source_switch_service.dart` | 在两个内容源之间切换：换源不是登出，no-wave 会话保持不变；一次只允许一次切换。 |
| 来源切换结果 | `SourceSwitchOutcome` | `lib/core/content_source/source_switch_service.dart` | 一次来源切换的结果；除 switched 外都表示「什么都没变」。 |
| 来源描述 | `ContentSource` | `lib/core/content_source/content_source.dart` | 一个来源的完整描述：命名空间、能力、origin、公开链接与探活路径。 |
| 来源注册表 | `ContentSourceRegistry` | `lib/core/content_source/content_source_registry.dart` | 本次启动有哪些来源的唯一答案；远端条目由 `replaceRemoteOrigin` 替换，来源行与存储层因此不会各说各话。 |
| 来源状态行 | `ContentSourceStatus` | `lib/core/content_source/content_source_status.dart` | 屏幕上的「内容存在哪里」：哪个来源、有没有远端、远端是谁；只认命名空间，不做可达性判断。 |
| 来源目标 | `ContentSourceTarget` | `lib/core/content_source/content_source.dart` | 「哪个来源 + 哪一个」的组合：no-wave 用 origin，Notion 用 data source id；命名空间由它派生，持久化时只写它不含凭据。 |
| 来源目标存储 | `ContentSourceTargetStore` | `lib/core/content_source/content_source_target_store.dart` | 把「当前读哪个来源」写进 AppDatabase.metadata；只有目标，没有令牌，所以备份里没有凭据。 |
| 来源线名解析 | `contentSourceIdFromWire` | `lib/core/content_source/content_source.dart` | 把线上字符串解析成 `ContentSourceId`；未知名字返回 null，不静默落成第一个枚举值。 |
| 来源能力声明 | `ContentSourceCapabilities` | `lib/core/content_source/content_source.dart` | 一个来源「能做什么」的声明；UI 按能力渲染，不按来源分支。未被读取的位由守卫测试拦住。 |
| 深链 host 段 | `kNowaveDeepLinkHost` | `lib/core/content_source/public_article_link.dart` | 自定义 scheme 形式的 host 段：`nowave://article/<id>`。 |
| 溯源存储端口 | `ArticleProvenanceStore` | `lib/features/local_library/domain/article_provenance_store.dart` | 读 / 记一篇本机文章的抄录来源。没有 delete：删记录是「删那一行」里的一个动作，由删行的事务连带做掉，端口里不放第二个删除入口。 |
| 网页 origin 解析 | `parseWebBaseUrl` | `lib/core/content_source/public_article_link.dart` | 解析 `WEB_BASE_URL`；解析不出来不算错误，只是这个来源没有公开页面，分享入口因此隐藏。 |
| 自定义 scheme | `kNowaveDeepLinkScheme` | `lib/core/content_source/public_article_link.dart` | no-wave 构建在两个平台注册的自定义 scheme。 |
| 设备身份 | `DeviceIdentity` | `lib/core/common/identity/device_identity.dart` | 设备自己那份账号副本：设备半边的行按它归档；同一个账号重复发布不算变化。 |
| 账号变化端口 | `AccountChangeListener` | `lib/core/common/identity/device_identity.dart` | 账号变了时被告知的端口；只带身份，不带授权结论。 |
| 跨源副本溯源 | `ArticleProvenance` | `lib/core/content_source/article_provenance.dart` | 「这一行是从哪儿抄来的」的唯一答案：来源 + 身份 + namespace + 抄的那一瞬间两侧的版本号。不存正文——正文永远只在本机库那一行里。 |
| 远端命名空间派生 | `nowaveNamespaceFor` | `lib/core/content_source/content_source.dart` | 给定 origin 得出 no-wave 行的命名空间；只有注册表与组合根两处调用，这个窄就是不变式。 |
| 远端来源派生 | `nowaveContentSource` | `lib/core/content_source/content_source.dart` | no-wave 来源的唯一派生点：命名空间、能力、origin、公开链接与探活路径都出自这里。 |

<!-- module-index:end -->

设计令牌（`NoWaveSpacing` / `NoWaveSizes` / `NoWaveRadius` / `NoWaveOpacity` /
`NoWaveIconSize` / `NoWaveStroke` / `NoWaveMotion`）在
`lib/core/design/design_tokens.dart`，用法见[界面设计系统](design-system.md)。

## 图片与媒体约定

- **上传**：`POST /me/media`，请求体为图片原始字节，MIME 放 `Content-Type`
  头。服务端统一**重编码为 WebP** 并剥离元数据，资产不可变（每次上传新 id）。
- **读取**：`GET /api/v1/media/:id`，immutable + ETag。公开 URL 由客户端统一
  构造为 `$API_BASE_URL/api/v1/media/<id>`（上传响应的 `src` 字段缺 `/v1`
  段，属上游不一致，勿直接使用）。
- **取消 ≠ 失败**：`pickImage()` 取消返回 `null`，真失败抛
  `PickImageException`，调用方（编辑器/资料页）对失败弹提示，不再吞掉。
- **重试与回收**：媒体上传当前没有服务端幂等键，相同内容多次提交仍会创建独立资产；封面和头像在连接失败或超时后不自动重发。失败时服务端是否已保存可能未知，手动重试仍可能产生重复资产；明确的 401 经刷新会话后的单次重放不属于断流盲重试。no-wave `13271b21` 已新增媒体库与手动删除，但其引用检查存在[误删风险](https://github.com/BrainEno/no-wave/issues/146)；修复前不要使用网页媒体库删除图片。Flutter 没有接入媒体列表或删除，也不提供回滚；没有定时回收。
- **缓存**：封面与头像 URL 不可变，无需 `?v=` cache-busting（`Blog.imageUrl`
  直接使用；曾经包一层的 `presentation/utils/cover_url.dart` 是恒等函数，
  2026-11 的整理中已删除）。
