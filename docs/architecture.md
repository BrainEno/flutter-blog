# 架构与约定

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 0d4cfa2c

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
- **文章后端与 Notion bundle**：文章列表、详情、互动与发布仍由 no-wave `apps/api`
  提供。编辑器已支持用户主动导入或导出经 no-wave 后端处理的 Notion bundle；这不会
  直连 Notion API、读取 Notion 数据库或把 token 写入 App。把 Notion 数据库作为第二个
  运行时文章内容源仍处于评估阶段，所需抽象、风险与分期见
  [Notion 内容源评估](notion-content-source-assessment.md)，现有 no-wave 行为
  不受影响。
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
  [旧草稿说明](unclaimed-drafts.md)。阅读历史按用户 ID 去重（不区分
  后端），退出时尽力清理。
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

| 能力 | 入口符号 | 文件 | 用法 |
| --- | --- | --- | --- |
| 可按压面 | `NoWavePressable` | `lib/core/design/components/no_wave_pressable.dart` | 包住可点内容；自带按下下沉、焦点/悬停洗色。`sink: false` 用于不该缩放的短标签 |
| 按压时的箭头 | `NoWavePressArrow` | `lib/core/design/components/no_wave_pressable.dart` | 放在可按压行末尾；按下/悬停/聚焦时前移一格 |
| 骨架屏 | `NoWaveSkeleton` | `lib/core/design/components/no_wave_skeleton.dart` | 加载中的占位块 |
| 空态 / 错误态 | `NoWaveStatus` | `lib/core/common/widgets/no_wave_status.dart` | 一整页或一块区域的「没有内容 / 出错了」 |
| 行动行 | `NoWaveActionRow` | `lib/core/common/widgets/no_wave_action_row.dart` | 设置类页面里的一行可点项 |
| 菜单组 | `NoWaveMenuGroup` | `lib/core/common/widgets/no_wave_menu_group.dart` | 一组带标题的行动行 |
| 提示条 | `showSnackBar` | `lib/core/utils/show_snackbar.dart` | 唯一的 SnackBar 出口 |
| 日期格式 | `formatDate` | `lib/core/utils/format_date.dart` | 按 locale 输出日期；不要自己拼 |
| 搜索防抖 | `SearchDebounce` | `lib/core/utils/search_debounce.dart` | 输入框的防抖；`dispose()` 里释放 |
| 外部链接 | `ArticleResourceOpener` | `lib/core/utils/article_resource_opener.dart` | **唯一**调用 `launchUrl` 的地方；它做白名单判定，页面按返回值说不同的话 |
| 失败契约 | `Failure` + `failure_l10n.dart` | `lib/core/error/failures.dart` | 按 `code` / `l10nKey` 本地化；原始异常文本不进 UI |
| 时长 | `AppDurations` | `lib/core/config/app_durations.dart` | 超时、防抖、自动保存、保留窗口 |
| 分页与上限 | `AppLimits` | `lib/core/config/app_limits.dart` | 页大小、行数上限、搜索/分页边界 |
| 路由 | `RoutePaths` | `lib/router/route_paths.dart` | 路径与跳转地址；动态段统一 `Uri.encodeComponent` |
| 编译期配置 | `AppSecrets` | `lib/core/secrets/` | `API_BASE_URL`、`WEB_BASE_URL` |
| 账号级计数角标 | `AccountScopedCountCubit` | `lib/core/common/cubits/account_scoped_count_cubit.dart` | 账号维度的未读数徽标基类：身份订阅、账号围栏、单飞守卫、关闭清理只有一份；子类只提供 `readCount(fence)` 并在构造函数末尾调 `start()` |
| 标签/分类浏览 | `TaxonomyArticlesFlow` | `lib/features/blog/presentation/bloc/taxonomy_articles/taxonomy_articles_flow.dart` | 标签与分类共用的分页、去重与状态流程；寻址、失败码和状态文案由各 bloc 自己覆写 |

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
