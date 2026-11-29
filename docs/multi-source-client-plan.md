# 多内容源客户端：实施方案（no-wave / 本地 / Notion）

> 状态：draft（方案稿，**尚无代码实现**） ｜ 最后核对：2026-11-29 @ bd202d0 ｜ 范围：把 App 从「只连一个 no-wave 后端」改成「可实时切换的多内容源客户端」，并新增本地文章库与 Notion 数据库读写
>
> 本文承接 [Notion 内容源评估](notion-content-source-assessment.md)。那份评估给出了 B1–B8 地基清单与“只读”的分期；本文记录已确认的产品决定，并把它们落到具体代码改动点。两份文档冲突时，以本文的产品决定为准，地基问题仍以评估稿的 B1–B8 为技术依据。

## 0. 已确认的产品决定

| 议题 | 决定 |
| --- | --- |
| Notion 数据库 | 连接 **Bottom Think** 数据库（字段：`Page` 标题、`Slug`、`Excerpt`、`Date`、`Published` 勾选、`FeaturedImage` 文件、`Tags` 多选）。具体 ID 只放在本机配置，不写入仓库 |
| Notion 连接方式 | 用户在 App 内粘贴 Integration Token，存于设备安全存储（`flutter_secure_storage`，项目已依赖）。token 不进 `env.json`、不进 `AppSecrets`、不进安装包 |
| Notion 编辑范围 | **正文也实时回写**：标题、Slug、摘要、标签、封面、Published 与正文块都能在 App 里改并写回 Notion |
| 本地文章存储 | **本地文件夹（类 Obsidian 的 vault）**：每篇文章是一个真正的 `.md` 文件，带 YAML front matter |
| 切换源与登录 | 切到「本地」或「Notion」时**不要求**登录 no-wave；只有 no-wave 源的账号功能需要登录 |
| 发布 | 本地文章可发布到 no-wave（走现有 `uploadBlog`）或 Notion（创建/更新页面） |

## 1. 现有代码的硬约束（已核对）

以下是这次改动必须正面处理的现状，每一条都对应到具体文件：

1. **启动只允许一个后端。** `lib/init_dependencies.dart` 强制要求 `API_BASE_URL`，然后直接构造唯一的 `NowaveApiClient` 与 `NowaveSessionManager`，`initDependencies` 之后才注册模块。没有“内容源”的概念。
2. **领域契约绑死 no-wave。** `lib/features/blog/domain/repositories/blog_repository.dart` 直接 import `core/nowave/nowave_session_fence.dart`，`uploadBlog` / `editBlog` 的参数是 `NowaveSessionFence?`（评估稿 B1）。
3. **路由守卫把 `/saved`、`/profile`、`/editor` 一律视为需要 no-wave 登录。** `lib/router/route_paths.dart` 的 `protectedPrefixes = [saved, profile, editor]`，`lib/router/app_router.dart` 的 redirect 用 `AppUserCubit` 判断。这正是你说的“被登录卡死”的来源：在本地或 Notion 源下，编辑器也会被拦到登录页。
4. **本地缓存没有源维度。** `blog_cache` 主键是 `(id, content_locale)`（schema v7，`lib/core/storage/app_database.dart`），`reading_history` 是 `(user_id, blog_id)`。Notion 的 page id 与 no-wave 的 slug 迟早撞车（评估稿 B3）。
5. **“文章 id”同时是三样东西。** `Blog.id` 是 slug，`BlogModel.articleId` 是服务端 UUID，分享链接用 `WEB_BASE_URL` 拼接（评估稿 B4）。
6. **`articleWebUrl` / 深链只认 no-wave 形状**，`nowave://article/<slug>`（`lib/core/utils/article_deep_link.dart`）。
7. **密钥是编译期常量。** `AppSecrets` 用 `String.fromEnvironment`，`test/unit/core/app_secrets_define_test.dart` 钉住了这一契约。Notion token 绝不能走这条路。
8. **App 当前不直连 Notion。** README「Notion 的范围」写明：App 不直连 Notion API、不保存 Notion token。本方案会改变这条承诺，必须同步更新 README、`docs/privacy-policy-draft.md` 与 `docs/features.md`，并在 PR 中说明（见 §6 风险 R1）。
9. **Notion 相关的导入/导出是另一条能力**（`lib/features/blog/data/notion_import/`、`notion_export/`，经 no-wave 后端处理）。它不受本方案影响，保持原样。

仓库里有大量守卫测试（`no_magic_*`、`route_paths_guard_test`、`layering_test`、`app_modules_test`、`docs_contract_test`、`app_secrets_define_test`），新增代码必须逐一满足，否则 CI 直接失败。

## 2. 目标架构

### 2.1 内容源抽象

- `ContentSourceKind`：`nowave` / `notion` / `local`。当前激活的源持久化到 SQLite 元数据表（与 `CONTENT_SOURCE` 编译期默认值并存，用户切换优先）。
- `ArticleRef { source, id }`：所有文章寻址都带源。no-wave 的 `id` 是 slug，Notion 的 `id` 是 page id，本地的 `id` 是文件的相对路径（稳定、可读）。
- `ContentSourceCapabilities`：声明每个源支持什么（评论、点赞、关注、回收站、服务端搜索、相关推荐、媒体上传、编辑器、发布）。UI 按能力显示入口；不支持的功能显示“当前内容源不可用”，而不是一个会失败的按钮（评估稿 B6）。
- 每个源一套仓库实现，统一由一个**只读/读写的文章领域接口**承接（列表、单篇、保存、发布、删除）。no-wave 的现有 `BlogRepository` 作为其中一个实现保留，行为不变。

### 2.2 数据格式适配

App 内部的“规范文章”定义为：**元数据 + Markdown 正文**。

| 源 | 读 | 写 |
| --- | --- | --- |
| no-wave | 现有 `ArticleDocument`（contentBlocks v0/v1）→ Markdown（已有降级路径 `MarkdownBody(blog.content)`） | 现有 `uploadBlog` / `editBlog`，正文由 Markdown 转换；无法无损表示的文章保持“引导到网页端”的现有行为 |
| Notion | Notion blocks 树 → Markdown（新写的转换器，未知块显式占位，不静默丢弃） | 见 §4.3：块级 diff，只改动本 App 能表示的块，其余块原样保留 |
| 本地 | `.md` 文件（YAML front matter + 正文），与 Obsidian 兼容 | 原子写入（临时文件 + rename） |

朗读功能基于 Markdown AST（`read_aloud_document.dart`），所以 Notion 与本地文章自动可朗读。

### 2.3 本地文章库（vault）

- 用户选择一个文件夹作为 vault；App 只读写该文件夹内的 `.md` 文件，不删除用户文件以外的内容。
- 元数据（front matter）：`title`、`slug`、`tags`、`summary`、`cover`、`published`、`updated_at`、`nowave_article_id`、`notion_page_id`（发布后回填，便于再次发布时更新而不是重复创建）。
- 索引放在 SQLite（Drift）里，只做缓存，可随时从文件夹重建；**文件夹是唯一真相**，删除索引不会丢文章。
- 冲突：文件在外部被改动时（通过 mtime / 内容哈希比对），编辑器给出“外部已修改”的选择，不静默覆盖。

### 2.4 登录与路由

- `RoutePaths.isProtected` 改为**源感知**：只有当前源为 no-wave 时，`/profile`、`/saved` 中的账号数据才需要登录；编辑器在本地源下不需要登录；Notion 源下改为检查 token 是否已配置，未配置则跳到“连接 Notion”设置页，而不是 no-wave 登录页。
- 冷启动不再因为 no-wave 会话恢复超时而阻塞本地/Notion 源（`runBootSequence` 里的 `AuthIsUserLoggedIn` 等待只在 no-wave 源下进行）。

## 3. 分期（每期独立合并、独立验收）

### P0 地基（先做，越晚越贵）

1. **P0-a 领域去 no-wave 化**：`WriteScope` 替换 `NowaveSessionFence` 出现在 domain 层（评估稿 B1）。语义不变，现有 `user_edit_fence_test.dart` / `me_scoped_fence_test.dart` 作为回归网。
2. **P0-b 内容源配置与切换**：`ContentSourceKind`、持久化的激活源、DI 按源懒构造；`initDependencies` 仅在激活源为 no-wave 时强制 `API_BASE_URL`（评估稿 B2）。`lib/init_dependencies.dart` 必须保持 ≤150 行（#304）。新注册需要 `lib/di/` 模块并登记 `test/unit/di/app_modules_test.dart`。
3. **P0-c 源维度的缓存**：schema v8，`blog_cache`、`reading_history`、点赞/收藏索引加 `source` 列并进主键；老数据迁移为 `nowave`。必须有迁移测试，并更新 `docs/sqlite-storage.md`（评估稿 B3）。
4. **P0-d 路由与登录源感知**：`RoutePaths` / `app_router.dart` 的守卫改为按源判断；补 `route_paths_guard_test` 的覆盖。

### P1 本地文章库（不依赖 Notion，最先可用）

5. 文件夹选择（见 §6 风险 R2：移动端平台差异）、front matter 解析/写入、`.md` 读写与原子保存。
6. 编辑器接入本地源：沿用现有 Markdown 编辑器与 2 秒防抖保存，保存目标改为 vault 文件。
7. 本地文章列表、搜索（基于 SQLite 索引）、删除（移入系统回收，不直接 `delete`）。

### P2 Notion 只读源

8. `NotionClient`：`Notion-Version: 2026-03-11` 固定；429/529 按 `Retry-After` 退避，上限固定；游标原样回传；错误映射为稳定 code（`notion.unauthorized` / `notion.not_found` / `notion.rate_limited` / `notion.incomplete`）。单测使用本地 JSON 样本，不打真网。
9. Bottom Think 字段映射（可覆盖，不写死在代码里）：`Page`→标题，`Slug`→slug，`Excerpt`→摘要，`Date`→日期，`Published`→发布状态，`FeaturedImage`→封面，`Tags`→标签。多数据源数据库先取 `data_sources[0].id`，不把 database id 当 data source id。
10. Blocks → Markdown 转换器：段落、标题、列表、引用、代码、分割线、图片、待办、折叠、书签；未知类型输出显式占位并记录 block id。嵌套深度设上限。
11. 图片：Notion 托管文件的签名 URL 约 1 小时过期，**不写入 SQLite 作为长期地址**，按需用 block id 重新取。
12. 列表页不抓正文；正文打开时抓取并按 `last_edited_time` 判新旧。

### P3 Notion 实时回写（用户的明确要求）

13. **元数据回写**：标题、Slug、摘要、标签、Published 通过 `pages` 更新属性；封面走文件上传 API（上传 id 1 小时内必须挂到页面上）。
14. **正文块级回写**（最难的一块）：
    - 写入前先读取远端块树与 `last_edited_time`；若远端已变化，进入冲突界面，不覆盖。
    - 用“块级 diff”而不是“删光重写”：只替换本 App 能表示的块，**不认识的块（数据库、嵌入、同步块等）必须原样保留，不得删除**。Notion 没有批量替换接口，删除用 `archived: true`，追加用 `append block children`（每次最多 100 个块）。
    - 限流：约 3 请求/秒，写入串行排队，失败可重试且幂等（以块内容哈希判断是否已写入）。
    - 文本单个 rich text 上限 2000 UTF-16 单位，需要切分。
15. 不做 Notion webhook（需要服务端，且 App 不运行后台服务）。“实时”的含义是：编辑时防抖写回（约 2 秒），打开文章和回到前台时拉取远端版本。这个语义要写在设置页里，不能暗示“另一台设备的修改会推送过来”。

### P4 发布

16. 本地 → no-wave：复用 `BlogRepository.uploadBlog`，只在发布那一刻要求 no-wave 登录；离线发布继续走现有发布队列（`docs/publish-queue.md`），并按源隔离。
17. 本地 → Notion：在 Bottom Think 中创建页面（`parent: data_source_id`），回填 `notion_page_id` 到 front matter。
18. 发布状态与撤回：Notion 侧通过 `Published` 勾选表达，no-wave 侧沿用现有草稿/发布语义。

### P5 docx（后续）

19. `.docx` 是 zip + OOXML。读写需要新依赖（例如 `archive`，目前只作为 `image` 的传递依赖存在于 `pubspec.lock`）。新增依赖必须在 `pubspec.yaml` 显式声明，并更新 `docs/architecture.md` 的依赖说明。docx 不参与 Notion 同步，只做本地导入/导出。

## 4. 每期的验收与证据要求

- 每个 PR 必须通过 AGENTS.md 规定的检查：`dart format` 改动文件、`flutter analyze --fatal-infos`、`flutter test --coverage`（覆盖率门槛只升不降）、`flutter build apk --release`。
- 新增的守卫测试（魔法数字、路由常量、DI 登记、分层检查）必须全部通过，**不得放宽预算**。
- 每个 PR 说明：改动文件、可观察行为、命令与结果、迁移影响、风险、未验证项。
- **真机验证**（Android SAF、iOS 文件夹授权、Notion 真实库写入）不得在没有实际执行时报告为完成。

### 4.1 本方案撰写时的验证状态

- 本次工作环境**没有 Flutter/Dart SDK**，且 pub.dev 不可达，因此**任何 Dart 代码都未编译或测试**。本文档是唯一已交付的内容。
- 数据库结构（Bottom Think）是通过 Notion 只读查询得到的，仅用于字段映射设计，未写入任何数据。

## 5. 安全与隐私

- Notion token：仅存设备安全存储；设置页说明它能读写的范围、存放位置与撤销方法（在 Notion 的 integration 页面移除连接）。
- 仓库守卫：新增 CI 检查，仓库内出现 `ntn_` / `secret_` 形态的字符串直接失败（评估稿 B8）。
- 日志与诊断：token、页面 id、正文内容不得进入诊断缓冲区；诊断导出需脱敏。
- 隐私政策草案与 README「隐私」一节需要更新：本 App 将在用户授权后直接访问 `api.notion.com`，且会把正文写入用户自己的 Notion 工作区。
- 数据边界：本地 vault 与 Notion 数据不会上传到 no-wave 后端，除非用户明确执行“发布到 no-wave”。

## 6. 风险与待决策项

| 编号 | 风险 / 待决策 | 说明 | 建议 |
| --- | --- | --- | --- |
| R1 | App 直连 Notion 改变既有承诺 | README 与评估稿都写明“不直连、不存 token”。这是产品政策变更 | 在 P2 之前更新 README、隐私草案、功能清单；PR 中单独说明 |
| R2 | **移动端“选择文件夹”平台差异** | `file_selector` 的 `getDirectoryPath` 在 Android 与 iOS 上**不支持**（主要支持桌面端）。Android 需要 SAF（`ACTION_OPEN_DOCUMENT_TREE` + 持久化 URI 权限），iOS 需要文件夹选择 + security-scoped bookmark。这需要原生代码，本环境无法编译 | **需要你决定**：(a) 写原生平台通道（真机与 Xcode/Android SDK 验证成本高）；或 (b) 移动端使用 App 私有的 vault 目录，通过系统分享/“文件”App 导出到任意位置（iOS 可开启文件共享）；桌面端再用原生选择器 |
| R3 | 正文块级回写的数据丢失 | 块级 diff 若实现错误，会删除 Notion 中用户的内容 | P3 之前先做只读对照测试；写入前必须有“删除块数量”上限与人工确认；先在一个测试页面上验证 |
| R4 | 限流与配额 | 约 3 请求/秒，正文写回一篇长文可能很慢 | 串行队列 + 进度提示；超限显示“稍后重试”而不是失败 |
| R5 | 缓存中的 Notion 图片过期 | 签名 URL 约 1 小时失效 | 不长期缓存签名 URL（见 P2-11） |
| R6 | 开发与验证环境 | 当前无法编译 Dart，所有实现都要靠 CI 与真机补证据 | 每期用 draft PR 驱动 CI；真机步骤写进 PR 的未验证清单 |
| R7 | 工作量 | P0–P4 合计是多周级别的工作，且 P3 的正文回写风险最高 | 按期合并，每期都可单独使用；不要求一次性交付 |

## 7. 下一步

1. 你确认 **R2（移动端 vault 的目录方案）**：原生 SAF/bookmark，还是 App 私有目录 + 导出。这个决定决定 P1 的形状。
2. 确认 **R1**：允许 App 直连 `api.notion.com`，并同意更新隐私与功能说明。
3. 确认后从 **P0-a** 开始，每期一个 PR，由 GitHub CI 给出编译与测试的证据。
