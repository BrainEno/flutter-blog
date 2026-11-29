# ADR 0001：多内容源架构（Multi-Source, Local-First）

> 状态：draft ｜ 最后核对：2026-11-29 @ f7dc6a7（分期表已随 P1 数据层更新） ｜ 提议中，尚未接受；分支 `arena/ba733786-flutter-blog`
>
> 本 ADR 只记录现状审计、架构问题、目标形态与分期计划。**它不声称任何功能已经实现。**
> 其中标注「需决策」的条目在用户确认前不会编码。

## 1. 背景

目标是把 Flutter Blog 从「只能连 no-wave 后端的客户端」升级为可以独立使用三种内容源的
统一内容管理客户端：

1. no-wave REST API（现有，需保持零退化）；
2. Notion Database（新增，需独立授权）；
3. Local：SQLite 本地文章库 + 本地文件（新增，不需要任何账户）。

## 2. 现状审计（以仓库代码为准，commit `bd202d0`）

| 维度 | 现状 | 证据 |
| --- | --- | --- |
| 启动 | 入口强制 `API_BASE_URL`，启动即构造唯一的 `NowaveApiClient` 与 `NowaveSessionManager` | `lib/init_dependencies.dart`，`lib/core/secrets/app_secrets.dart` |
| 内容源抽象 | 没有「内容源」概念；`BlogRepository` 只有一个实现 `BlogRepositoryImpl`（636 行，全部面向 no-wave） | `lib/features/blog/domain/repositories/blog_repository.dart`，`lib/features/blog/data/repositories/blog_repository_impl.dart` |
| 领域层泄漏 | 领域接口直接 `import 'package:belog/core/nowave/nowave_session_fence.dart'`，写方法参数是 `NowaveSessionFence?` | `blog_repository.dart` 前三行与 `uploadBlog` / `editBlog` 签名 |
| 文章实体 | `Blog.id` 是 no-wave slug；`authoringArticleId`、`authoringRevision`（不透明 revision）、`locale`、`categories`、`document`（no-wave `contentBlocks` v0/v1）均为 no-wave 专属字段 | `lib/features/blog/domain/entities/blog.dart` |
| 本地存储身份 | `blog_cache` 主键 `(id, content_locale)`，无 source 维度；`reading_history` 主键 `(user_id, blog_id)`，无 source 维度 | `docs/sqlite-storage.md`，`lib/core/storage/app_database.dart` |
| 草稿 | `account_drafts` 已按 `backend` 命名空间隔离，但**草稿必须归属某个 no-wave 账户**，不存在「无账户草稿」 | `docs/sqlite-storage.md` v6、v17 |
| 路由守卫 | `/editor` 等受保护前缀在未登录时强制跳转登录页 —— **场景 A（未登录直接用 Local 写作）目前不可能** | `lib/router/app_router.dart` redirect，`RoutePaths.isProtected` |
| 认证 | 单一会话（access/refresh token），带并发刷新、单飞（single-flight）、会话代际（generation）与 SQLite 回退；没有任何「按源隔离」的会话抽象。SQLite 回退可能含 token | `lib/core/nowave/session/*`，`docs/sqlite-storage.md` Android 备份边界 |
| Notion | 仓库明确声明：App **不直连** Notion API、**不保存** Notion token，Notion 仅通过 no-wave 后端做 bundle 导入/导出；把 Notion 数据库作为运行时内容源仍是「评估中」 | `README.md`「Notion 的范围」，`docs/notion-content-source-assessment.md` |
| 密钥 | `AppSecrets` 使用 `String.fromEnvironment`，值会被编译进安装包 —— **不能用于 Notion token** | `lib/core/secrets/app_secrets.dart` |
| 文件格式 | 无 DOCX 支持（全仓库 `docx` 检索为空）；无 TXT / Markdown 文件导入导出；存在 JSON「部分文字导出」，文档明确**不是完整备份** | 全仓库检索；`docs/features.md` |
| 数据库 | schema 版本 22，迁移链完整，有 `sqlite_storage_test.dart` 等迁移测试 | `docs/sqlite-storage.md` |
| 编辑器 | 编辑器写入 no-wave `contentBlocks` v0 纯文本，`plainEditorCompatible` 决定是否可编辑；这是 no-wave 专属逻辑 | `lib/features/blog/domain/entities/blog.dart` `editableBody` |

## 3. 架构问题（为什么不能直接「加一个 Notion 类」）

1. **没有内容源边界。** 所有 UI 与 Bloc 都直接依赖 `BlogRepository` 的唯一实现，而该接口的
   方法语义（slug、UUID、revision、session fence、离线缓存回退）都是 no-wave 的。
   新增源只能写成 `if (isNotion)` 的分支，违反「UI 不依赖具体实现」。
2. **领域契约被后端协议污染**（`NowaveSessionFence` 进入 domain）。这是抽象漏掉的信号，
   必须先清掉，否则 Notion 实现只能伪造一个 fence。
3. **文章身份不带来源。** 同一个字符串 id 可能同时存在于 no-wave 与 Notion；缓存、阅读历史、
   深链、分享、点赞都会串号。这是**数据错误覆盖**风险，优先级最高。
4. **正文模型是 no-wave 格式。** Local Markdown、Notion blocks、no-wave contentBlocks 需要
   一个中立的 Canonical 表示与各自的转换边界，而不是把 `ArticleDocument` 当通用模型。
5. **本地写作依赖账户。** 草稿按账户与后端命名空间存放，路由又强制登录。要满足「不登录也能完整写作」，
   需要一个与账户无关的 Local 源，并把路由守卫改为「只保护 no-wave 专属页面」。
6. **认证是单例。** 会话管理器假设只有一个后端；Notion 与 Local 不能共享它的生命周期，也不能
   因为它的 401 而退出应用。
7. **密钥通路不适用于 Notion。** Notion token 必须走运行时输入 + 安全存储，且不能进入安装包。

## 4. 决策

### D1 内容源边界（采纳，待实施）

在一个尚未创建的新目录（拟名 content 功能目录，名称待定）中定义与后端无关的端口：

- `ContentSourceId`：`nowave` | `notion` | `local`，可扩展；
- `ArticleRef { ContentSourceId source; String id; }`：文章的**全局身份**，所有缓存键、
  阅读历史键、深链与分享都使用它；
- `ArticleSource`（读）/ `ArticleWriter`（写）/ `ArticleSearch` 等**小接口**，每个源只实现它能做的部分，
  并通过 `ContentSourceCapabilities` 声明能力，UI 按能力渲染入口；
- 现有 `BlogRepository` 保留为 no-wave 实现的适配器（Adapter），**不删除**，以保证回归。

### D2 Canonical 文章模型（采纳，待实施）

- `CanonicalArticle`：标题、正文（Markdown 为主表示）、摘要、标签、分类、作者、时间、
  `ArticleRef`、`SyncState`；
- `SourceMetadata`：各源独有字段以**不透明键值**保留（no-wave 的 `authoringRevision`、
  Notion 的 page id / database id / 属性快照等），不会因为映射而丢失；
- `RemoteIdentifier`（远端 id + 远端版本/`last_edited_time`）与 `LocalIdentifier` 分开记录；
- `ContentRepresentation`：`markdown`（可无损编辑）与 `structured`（只读保留，如 no-wave v1 块、
  Notion 不支持的块）两种，**无法无损表示时只读，并显示兼容性提示，不静默降级**。

### D3 Local 源（采纳，待实施）

- 新增独立 SQLite 表（schema v23+，迁移仅增不删）：`local_articles`、`local_folders`、
  `local_article_revisions`（自动保存快照，用于编辑恢复）；
- 与账户无关；切换账户或数据源**不删除**本地数据；
- 删除前二次确认；备份为 JSON 全量（含所有 Local 文章、文件夹与元数据），恢复时校验 schema 版本；
- DOCX 与 Markdown/TXT 文件作为 **导入/导出转换器**，每种转换返回「内容损失报告」（不支持的样式、
  图片、表格等明确列出），**不是改扩展名**。

### D4 认证隔离（采纳，待实施）

- 每个源拥有独立的 `SourceAuth` 生命周期；no-wave 的会话机制**原样保留**（包括单飞刷新、代际、安全存储）；
- 启动不触发 no-wave 刷新；进入 Local 不触发任何网络认证；进入 Notion 不要求 no-wave 有效；
- 任一源的 401 只让**该源**进入「需要重新授权」状态，不得退出应用。

### D5 Notion 集成方式（**需决策**，见 §6 Q1）

- 官方 OAuth（public integration）的 token 交换**必须**使用 client secret，不能放进客户端；
  因此 OAuth 需要一个服务端组件（no-wave 后端或独立代理）持有 secret；
- 若用户使用 internal integration，可在设备上粘贴 token 并存入安全存储，这是**运行时输入**，
  不违反「不得硬编码 Integration Secret」，但 token 能访问其授权的全部页面，必须在 UI 中说明；
- 未决定前，**不实现** OAuth 流程，只实现与授权方式无关的 `NotionClient` 与映射层，并用 Mock 测试。

### D6 同步状态（采纳，待实施）

`SyncState` 区分：`localOnly`、`synced`、`localModified`（本地改动待同步）、
`remoteModified`（远端较新）、`conflict`（两边都改）、`failed`（上次同步失败，保留本地内容）。
Notion 没有实时推送，只实现**显式刷新 + 有上限的轮询**（遵守 3 req/s 限流与 `Retry-After`），
不宣称实时同步。冲突检测基于远端 `last_edited_time` / no-wave revision 与本地基线版本比较。

### D7 跨源操作语义（采纳，待实施）

- **Copy**：在目标源创建独立副本，不建立关联；
- **Publish**：在目标源创建或更新，成功后记录目标 `RemoteIdentifier`；失败保留源文章与草稿；
- **Sync**：建立持续关联 —— **本次不实现**，不得把单向发布包装成双向同步；
- 幂等：发布前按已记录的远端 id 判断「更新」而非「再创建」；重复点击只产生一个远端文章；
- 未经用户确认永不删除原文章。

## 5. 分期计划（每期可独立合并、独立验收）

| 期 | 内容 | 验收 | 本次状态 |
| --- | --- | --- | --- |
| P0-a | 领域去 no-wave 化：用不透明 `WriteScope` 替换 `NowaveSessionFence` 出现在 domain 的位置；no-wave 行为不变 | 现有 `user_edit_fence_test.dart`、`me_scoped_fence_test.dart` 不改断言通过 | **未开始** |
| P0-b | 引入 `ContentSourceId` / `ArticleRef`；DI 按源注册；`API_BASE_URL` 仅在激活 no-wave 时要求 | 无 no-wave 配置可启动（验收标准 1 的前提） | **未开始** |
| P0-c | 缓存与阅读历史加 `source` 维度，schema v23 迁移，老行归入 `nowave` 命名空间 | 迁移测试；旧数据可读 | **未开始** |
| P0-d | 探针、诊断、分享、深链按源解析 | 现有深链测试通过 | **未开始** |
| P1 | Local 源：SQLite 表、CRUD、搜索、文件夹、自动保存、编辑恢复、JSON 备份/恢复 | 飞行模式场景 B；JSON 往返测试 | **部分完成（数据层）**：schema v23、`SqliteLocalArticleStore`、`LocalArticleCodec` 的 JSON 与 Markdown 已有测试；UI、DI 注册、路由放行、备份恢复入口未做 |
| P2 | Markdown 原生编辑（复用现有编辑器）；TXT 导入/导出；DOCX 导入/导出 + 损失报告 | 场景 I；DOCX 往返测试 | **部分完成**：TXT 与 Markdown 的编解码及损失报告已测试；DOCX 与编辑器接入未做 |
| P3 | Notion：`NotionClient`（固定 `Notion-Version`、429 退避）、可配置属性映射、blocks↔Markdown、只读列表与详情 | Mock 集成测试；**真实 API 未验证** | **未开始，依赖 Q1、Q2** |
| P4 | Notion 写入（创建/更新标题、正文、支持的属性）与发布 | Mock 测试；场景 C、F | **未开始** |
| P5 | 跨源 Copy/Publish、幂等、冲突检测 | 场景 G、H | **未开始** |
| P6 | 认证隔离测试、回归测试矩阵 | 场景 A–J 全部有测试 | **未开始** |

## 6. 需要用户决定或提供的事项

- **Q1 Notion 授权方式**：
  (a) internal integration token 粘贴到设备安全存储（实现快，但 token 能读其授权的全部页面）；
  (b) 公开 integration OAuth，需要一个持有 `client_secret` 的服务端（no-wave 后端或独立代理）；
  (c) 暂不做 Notion 运行时源，只保留现有 bundle 导入/导出。
- **Q2 Notion 测试资源**：需要一个用于人工验证的 Notion 数据库及其 integration 授权，
  以及它的属性结构（名称与类型）。没有它，映射只能按可配置默认值实现并以 Mock 验证。
- **Q3 验证环境**：本沙箱无法访问 pub.dev 与 Flutter 引擎下载源，无法在本地运行
  `flutter analyze` / `flutter test`。需要用 GitHub Actions（可访问 pub.dev）验证每个阶段，
  或由用户提供可联网的构建环境。
- **Q4 范围确认**：六个阶段约为数十个 PR 的工作量。建议先批准 P0（地基）与 P1（Local 源），
  再逐期推进；Notion（P3–P5）等待 Q1、Q2。

## 7. 后果与风险

- 正面：UI 与 no-wave 协议解耦；新增源只需实现端口；身份隔离消除串号风险。
- 负面：P0 会触及 router、缓存、深链、诊断多处，回归面大；需要现有测试作为安全网。
- 风险：Notion 的 1 小时过期图片 URL、180 req/min 限流与不完整列表（`incomplete_reason`）
  都要求本地缓存与刷新策略是设计前提，不是附加功能（详见
  [Notion 内容源评估](../notion-content-source-assessment.md)）。
- 风险：SQLite 回退会话中可能含 token，Local 源的备份不得包含 no-wave 会话数据。

## 8. 已知限制（本次提交）

- 沙箱无法运行 Flutter；`flutter analyze`、`flutter test`、`dart format` 的结论来自 GitHub Actions（PR #385，最终提交 f7dc6a7：CI 主工作流 analyze、format、test 均通过）。
- 本次新增的 Local 数据层**没有 UI 入口**，用户还不能在应用里使用它。
- 第 2 节的现状描述基于静态阅读，未在真机或真实 no-wave 部署上验证。
