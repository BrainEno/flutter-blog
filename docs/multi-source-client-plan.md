# 多内容源客户端：审查报告与后续规划

> 状态：draft，待审核（**仅文档，不含代码**） ｜ 最后核对：2026-11-29，基于 `main` @ bd202d0 ｜ 范围：把 App 从「只连一个 no-wave 后端」扩展为可实时切换的多内容源客户端：no-wave、手机本地文件夹（Obsidian 式 vault）、Notion 数据库（Bottom Think）
>
> 本文替代之前的方案稿，并更正其中的错误（见 §5）。它与 [Notion 内容源评估](notion-content-source-assessment.md) 的关系：评估稿给出的 B1–B8 地基问题仍是技术依据；本文记录的产品决定与分期以本文为准。

## 0. 摘要（审核人先读这一节）

**需求**：三个内容源可实时切换；本地文章以 `.md` 文件保存并可编辑、发布；Notion 数据库（Bottom Think）可读取，并支持元数据与正文实时回写；切换到本地或 Notion 时不要求登录 no-wave。

**结论**：技术上可行，但风险分布很不均匀。

- **低风险**：切换到本地/Notion 时取消 no-wave 登录强制（路由守卫源感知）、本地 Markdown 发布到 no-wave（复用现有发布路径）、Notion 只读。
- **中风险**：源抽象与运行时切换（仓库里目前没有这一机制）、Notion 元数据回写、Markdown 格式的 docx 导出。
- **高风险**：
  1. 手机端「选择文件夹作为仓库」需要原生代码，且 iOS 当前不支持（见 §4.1）；
  2. Notion 正文块级回写，误删用户内容的风险最高（见 §4.2）；
  3. 直连 Notion 会改变 README 与隐私承诺（见 §4.3）。

**建议**：先做地基（源抽象、登录解耦），再做本地库（v1 用 App 私有目录，原生文件夹授权另立），最后做 Notion（只读 → 元数据回写 → 正文回写，正文回写默认关闭）。

**需要审核人决定的事项**见 §8（6 项）。

## 1. 审查范围、方法与限制

- **范围**：`main` @ bd202d0 的源码、文档与 CI 配置；Notion 连接器对目标数据库做的只读结构查询；GitHub 上 `flutter/packages` 中 file_selector 各平台实现的源码。
- **方法**：逐项读取源码与平台实现，确认后才写入结论。
- **证据标记**：
  - **[已核对]**：本轮读取源码或平台代码确认；
  - **[沿用]**：来自既有文档（如 Notion 评估稿），本轮未重新核对官方文档。
- **限制**：
  - 工作环境没有 Flutter/Dart SDK，且 pub.dev 不可达，因此**没有编译、没有运行测试、没有真机验证**；
  - Notion 官方 API 文档本轮未重新核对，相关事实沿用评估稿（标注为 [沿用]）。

## 2. 现状审查

| 领域 | 现状 | 证据 | 对本需求的含义 |
| --- | --- | --- | --- |
| 启动与依赖注入 | 单后端：`initDependencies` 强制要求 `API_BASE_URL`，随即构造唯一的 `NowaveApiClient` 与 `NowaveSessionManager`。仓库中**没有** GetIt 的 reset 或 scope 切换调用 [已核对] | `lib/init_dependencies.dart` | 运行时切换源需要新机制（见 §4.4） |
| 领域契约 | `BlogRepository` 的 `uploadBlog` / `editBlog` / `uploadCover` 直接依赖 `NowaveSessionFence`；`CommentRepository` 也依赖它 [已核对] | `lib/features/blog/domain/repositories/blog_repository.dart:21,35,169`；`comment_repository.dart:30` | 源抽象的第一个阻塞点（评估稿 B1） |
| 路由守卫 | `protectedPrefixes = [saved, profile, editor]`；未登录则重定向到登录页 [已核对] | `lib/router/route_paths.dart`；`lib/router/app_router.dart:186` | **这就是“登录卡死”的直接来源**：本地/Notion 源下编辑器也会被拦到登录页 |
| 登录状态的使用面 | 27 个文件引用登录状态 [已核对] | `grep` 结果 | 解耦需要逐页标注能力，工作量不小 |
| 本地数据库 | SQLite，schema 版本为 **v22** [已核对] | `lib/core/storage/app_database.dart:26` | 见 §5：上一版写的 v7/v8 是错的 |
| 缓存隔离 | `blog_cache` 主键为 `(backend, id, content_locale)`；`reading_history` 主键为 `(backend, user_id, blog_id)`；`publish_queue`、`account_drafts` 也都带 `backend` 列。`backend` 由 API origin 派生 [已核对] | `app_database.dart:380–470`；`lib/core/storage/backend_key.dart` | **隔离机制已存在**，可以复用：为 Notion 与本地定义各自的 backend 键即可，不必新增列 |
| 草稿 | `account_drafts` 按 `backend + user` 隔离，**依赖账号存在** [已核对] | `lib/features/blog/data/datasources/sqlite_draft_store.dart` | 无账号的本地文章没有归宿，需要新存储（vault） |
| 编辑器 | Markdown 编辑器，2 秒防抖自动保存，有专注模式 [沿用] | `README.md` 功能表、`docs/editor-architecture-roadmap.md` | 可复用到本地源 |
| 朗读 | 基于 Markdown AST [已核对] | `lib/features/blog/presentation/read_aloud/read_aloud_document.dart` | Markdown 产出的文章（本地、Notion）自动可朗读 |
| 正文模型 | `Blog.document`（no-wave `contentBlocks` v0/v1）与 `Blog.content`（Markdown）并存，`document` 缺失时退回 Markdown [沿用] | `docs/architecture.md` | 本地与 Notion 只需产出 Markdown |
| 发布队列 | 按 `backend + user` 隔离，带幂等键 [已核对] | `sqlite_publish_queue_store.dart`；`docs/publish-queue.md` | 本地 → no-wave 发布可复用 |
| Notion 现状 | 只有编辑器的 Notion bundle 导入/导出，经 no-wave 后端处理；App **不直连** Notion、不保存 token [已核对] | `README.md`「Notion 的范围」；`lib/` 中无 `notion.com` 常量 | 直连 Notion 改变既有承诺（见 §4.3） |
| 外链出口 | 服务端给出的地址只能经 `ArticleResourceOpener.open`；`lib/` 中只允许一处 `launchUrl` [沿用] | `AGENTS.md`；`test/unit/core/external_link_guard_test.dart` | Notion 页面链接必须走同一出口 |
| 密钥 | `AppSecrets` 是编译期常量，契约测试钉住 [已核对] | `test/unit/core/app_secrets_define_test.dart` | Notion token **不能**走这条通道 |
| 守卫测试 | 魔法数字、路由常量、DI 登记、分层、文档契约等 [已核对] | `test/unit/design/`、`test/unit/core/`、`test/unit/di/` | 新代码会被这些守卫检查，盲写风险高 |
| CI | 6 个 workflow：`ci`、`dart`、`local-scripts`、`mobile-packages`、`read-aloud-desktop`、`release` [已核对] | `.github/workflows/` | 每期用 PR 驱动 CI，作为编译与测试证据 |

## 3. 需求逐条审查

| 编号 | 需求 | 可行性 | 主要难点 | 等级 |
| --- | --- | --- | --- | --- |
| R-1 | 多个 API 来源、兼容多种数据格式 | 可行 | 源抽象；DI 按源装配；现有代码没有“源”的概念 | 中 |
| R-2 | 实时切换数据源展示 | 可行 | 切换时取消在途请求、清理页面状态、暂停源特定后台任务（发布队列）；防止草稿与发布的竞态 | 中 |
| R-3 | 手机端本地存储与编辑（类 Obsidian，`.md` 文件） | 有条件可行 | 移动端文件夹授权（§4.1）；front matter 与正文的往返一致；外部修改冲突 | 高 |
| R-4 | 本地文章可发布到 no-wave | 可行 | 账号只在发布那一刻需要；复用离线发布队列 | 低 |
| R-5 | 本地保存为 docx 与 md | md 可行；docx 需要新依赖 | `archive` 目前只是 `image` 包的传递依赖（`pubspec.lock` 中为 transitive），需要显式声明；docx 样式保真有限 | md 低；docx 中 |
| R-6 | 读取 Notion 数据库（Bottom Think） | 可行 | token 存设备端；直连 API（§4.3）；限流约 3 请求/秒 [沿用]；签名图片 URL 约 1 小时过期 [沿用]；未知块类型 | 中 |
| R-7 | Notion 元数据实时回写（标题、Slug、摘要、标签、封面、Published） | 可行 | 各属性类型的写入格式；文件上传 id 须在 1 小时内挂到页面上 [沿用]；需要 `last_edited_time` 冲突检测 | 中 |
| R-8 | Notion 正文实时回写 | 高风险，可做但需保护 | Notion 没有批量替换接口；块级 diff；误删风险；不认识的块不得删除；单个 rich text 上限 2000 UTF-16 单位 [沿用]；长文写入耗时长 | **高** |
| R-9 | 切到本地/Notion 时不强制 no-wave 登录 | 可行 | 路由守卫源感知（§2）；启动时的会话恢复等待只应在 no-wave 源下进行；27 个登录相关文件需逐一判断 | 中 |
| R-10 | “实时” | 语义受限 | Notion 没有向客户端推送的通道（无 webhook，App 不运行后台服务）。只能做到：编辑后约 2 秒防抖写回；打开文章与回到前台时拉取 | 语义约束，需在 UI 中说明 |

## 4. 关键风险深挖

### 4.1 移动端「选择文件夹作为仓库」（已更正）

上一版写的是“Android 与 iOS 都不支持文件夹选择”。本轮核对 `flutter/packages` 源码后，结论修正如下 [已核对]：

- **Android**：`file_selector_android` 实现了 `getDirectoryPath`，底层使用 `ACTION_OPEN_DOCUMENT_TREE`，并通过 `FileUtils.getPathFromUri` 把 tree URI 反解为文件系统路径（仓库内有对应的单元测试）。问题在于：
  - 返回的是**路径而非持久授权**；Android 11+ 的分区存储下，对任意目录的直接文件读写不可靠；
  - 外部存储提供者（如云盘）可能无法反解出路径，返回 null。
- **iOS**：`file_selector_ios` 的 Dart 实现只覆盖了文件选择（`openFile` / `openFiles`），**没有覆盖 `getDirectoryPath`**，因此会落到平台接口的默认实现（抛出未实现异常）。

**结论**：要做真正的“选文件夹作为 vault”，两端都需要原生代码：

- Android：SAF，调用 `takePersistableUriPermission` 持久化 tree URI，通过 `DocumentFile` 读写；
- iOS：`UIDocumentPickerViewController(forOpeningContentTypes: [.folder])`，保存 security-scoped bookmark。

这两部分在当前环境无法编译和验证，需要真机、Xcode 与 Android Studio。

**建议的 v1 替代方案**：App 私有 vault 目录（`Documents/vault`）。iOS 开启文件共享后，用户可以在“文件”App 中直接看到它；导出时用系统分享面板发送整个 vault 压缩包（或单篇 `.md`）。v1 可以不写任何原生代码。原生文件夹授权作为 Phase 6 另立 PR。

### 4.2 Notion 正文实时回写

这是全案风险最高的部分。建议作为硬性要求写入 P5：

1. **先快照**：写入前读取远端块树与 `last_edited_time`，快照持久化到本地，用于撤销。
2. **差异预览**：生成块级差异（新增 / 修改 / 删除 / 保留），用户确认后才写入。
3. **删除上限**：单次删除块数超过阈值时必须二次确认。
4. **不认识的块只读且永不删除**：数据库、嵌入、同步块、表格等原样保留。
5. **串行写入与幂等**：请求按 `Retry-After` 退避；以块内容哈希判断是否已写入，避免重试时重复追加。
6. **冲突检测**：远端 `last_edited_time` 已变化，则进入冲突界面，禁止覆盖。
7. **默认关闭**：仅对用户显式开启的文章生效；先在一个专门的测试页面上验证。

“实时”的语义：编辑后约 2 秒防抖写回；打开文章与回到前台时拉取远端版本。不存在 Notion 推送到客户端的通道，UI 文案必须写清楚这一点，否则用户会以为另一台设备的修改会自动出现。

### 4.3 直连 Notion 与隐私承诺

- 现有 README「Notion 的范围」、`docs/privacy-policy-draft.md`、`docs/features.md` 都写明：App 不直连 Notion API，不保存 Notion token。直连会改变这一承诺，属于**产品政策变更**，必须在同一批 PR 中同步更新这三处文档。
- token 只保存在设备安全存储（`flutter_secure_storage`，项目已依赖）；设置页说明它能读写的范围、存放位置，以及如何撤销（在 Notion 的 integration 设置中移除连接）。
- **替代路径（未采纳，供参考）**：由自托管代理（如 Cloudflare Worker）持有 token，手机不接触 token。好处是 token 不落在设备上；代价是多维护一个要部署的服务。

### 4.4 切换源的运行时状态

- 仓库目前没有 GetIt reset 或 scope 切换；AuthBloc、PublishQueueService 等在启动时就开始工作。
- 设计建议：每个源一个 scope（GetIt 的 `pushNewScope` / `popScope`，或自研的 `SourceRegistry`）。切换时：
  1. 取消在途请求；
  2. 页面级 Bloc 随路由重建，不跨源保留；
  3. 暂停源特定的后台任务（发布队列只属于 no-wave，切换时暂停）；
  4. 各源的缓存保留，互不读写。
- 风险：切换与草稿自动保存、发布队列之间的竞态。需要一个“切换中禁止写入”的小状态机。

### 4.5 数据隔离（复用现有机制）

- 复用现有的 backend 命名空间：no-wave = API origin；Notion = `notion://<database_id>`；本地 = `local://<vault_id>`。缓存、阅读历史、发布队列、草稿因此天然隔离，**不需要为隔离本身做大规模 schema 改动**。
- 需要约定的点：阅读历史的 `user_id` 在本地与 Notion 源下为空，需要明确哨兵值。
- 确实需要新表的部分：Notion 块快照（用于撤销）、Notion 属性映射、本地文章索引（可选，可从文件重建）。每一项都要递增 schema 版本（当前 v22，下一个为 v23），并写迁移测试，同时更新 `docs/sqlite-storage.md`。

### 4.6 docx

- `archive` 是 `image` 包的传递依赖。直接使用时，需要在 `pubspec.yaml` 显式声明，版本与 `pubspec.lock` 对齐，并更新 `docs/architecture.md` 的依赖说明。
- docx 的样式保真有限：段落、标题、列表、粗体/斜体、图片可以做；复杂排版不做。建议明确写明“docx 是导入/导出格式，不是编辑格式”。

## 5. 对上一版方案的更正

| 项 | 上一版的说法 | 更正 |
| --- | --- | --- |
| SQLite schema 版本 | 当前 v7，需要升到 v8 | **当前为 v22**（`app_database.dart:26`） |
| 缓存隔离 | 需要为 `blog_cache`、`reading_history` 新增 `source` 列 | 两张表主键已含 `backend`，复用 backend 命名空间即可，新增列非必须 |
| Android 文件夹选择 | 不支持 | 有实现，但返回路径而非持久授权，不可靠 |
| iOS 文件夹选择 | 不支持 | 确实未实现（默认抛出异常） |
| 其余条目 | 路由守卫、DI 装配、Notion 字段映射、限流与签名 URL | 本轮核对仍然成立 |

## 6. 修订后的后续规划

每一期都是独立 PR，每期都要满足 AGENTS.md 的检查（见 §7）。

**Phase 0：决策与文档**（即本 PR）

**Phase 1：地基**（不含 Notion 与本地功能）

1. **1a** 领域去 no-wave 化：`WriteScope` 替换 domain 层的 `NowaveSessionFence`，语义不变，现有 fence 测试作为回归网。
2. **1b** 源注册表与激活源持久化：`ContentSourceKind`，默认 `nowave`，行为不变；`initDependencies` 仅在 no-wave 为激活源时强制 `API_BASE_URL`。
3. **1c** 路由与登录源感知：`isProtected` 按源判断；本地源不要求登录。
4. **1d** 能力声明 `ContentSourceCapabilities`，UI 按能力隐藏入口或显示“当前内容源不可用”。
5. **1e** 源切换状态机：取消在途请求、暂停源特定后台任务、切换中禁止写入。

**Phase 2：本地 vault**（v1 使用 App 私有目录）

6. **2a** 存储：目录结构、front matter 解析与写入、原子写（临时文件 + rename）。
7. **2b** 编辑器接入本地源，复用 2 秒防抖保存。
8. **2c** 列表与搜索（SQLite 索引，可从文件重建）。
9. **2d** 删除进入系统回收站语义；检测外部修改并提示，不静默覆盖。
10. **2e** Markdown 导入/导出；docx 导入/导出（需要显式依赖 `archive`，可后置）。
11. **2f** 本地 → no-wave 发布：复用 `uploadBlog` 与发布队列。

**Phase 3：Notion 只读**

12. **3a** `NotionClient`：固定 `Notion-Version: 2026-03-11`；429/529 按 `Retry-After` 退避，上限固定；错误映射为稳定错误码；用 JSON 样本做单元测试，不打真网。
13. **3b** Bottom Think 字段映射：可配置，数据库 ID 只存本机配置，不写入仓库。多数据源数据库先取 `data_sources[0].id`。
14. **3c** blocks → Markdown：未知块输出显式占位，不静默丢弃。
15. **3d** 图片按需重新获取，不长期缓存签名 URL。
16. **3e** 隐私与 README 更新：必须与 3a 同 PR 或更早合并。

**Phase 4：Notion 元数据回写**

17. 标题、Slug、摘要、标签、Published 通过 `pages` 更新属性；封面走文件上传，并在 1 小时内挂载。

**Phase 5：Notion 正文回写**（默认关闭）

18. 快照、差异预览、删除上限、冲突检测、串行写入与幂等，见 §4.2。

**Phase 6：原生文件夹授权**（Android SAF / iOS bookmark），需真机验收，另立 PR。

## 7. 验证计划与当前状态

- **已完成**：源码核对、平台实现核对、Notion 目标数据库的只读结构查询。**本 PR 没有任何代码改动**。
- **未完成 / 受阻**：Dart 编译、单元测试、真机验证、Notion 真实写入、CI 绿灯。本 PR 仅修改文档，CI 结果应视为基线。
- **每期需要的证据**：
  - CI 运行链接（format、analyze、test、coverage、Android release build）；
  - 真机清单（Android 与 iOS 各一台）；
  - Notion 测试页面的写入前后对比与快照。
- **每期必跑的检查**（AGENTS.md）：`dart format` 改动文件、`flutter analyze --fatal-infos`、`flutter test --coverage`（覆盖率门槛只升不降）、`flutter build apk --release`。守卫测试不得放宽预算。

## 8. 待审核人决策

| 编号 | 议题 | 选项 | 建议 |
| --- | --- | --- | --- |
| D1 | 移动端本地仓库形态 | A：App 私有 vault + 导入/导出；B：原生文件夹授权 | 先做 A，B 另立 PR（Phase 6） |
| D2 | Notion 连接方式 | A：设备端 token 直连（改变既有承诺）；B：自托管代理 | 单人自用可选 A，但必须同步更新隐私文档 |
| D3 | 正文回写的安全默认值 | 默认关闭；快照；删除上限；冲突检测 | 同意 |
| D4 | docx 的时间点 | 与本地 md 同期；或后置到 Phase 2e | 后置 |
| D5 | 源切换时的后台任务 | 发布队列只属于 no-wave，切换时暂停 | 同意 |
| D6 | CI 守卫 | 仓库内出现 `ntn_` 形态的 token 字符串即失败 | 同意 |

## 9. 风险登记

| 编号 | 风险 | 等级 | 缓解措施 |
| --- | --- | --- | --- |
| R1 | 直连 Notion 改变既有隐私承诺 | 高 | D2 决策；同步更新三处文档 |
| R2 | 移动端文件夹授权需要原生代码，iOS 当前不支持 | 高 | v1 采用私有 vault；原生授权另立 Phase 6 |
| R3 | 正文回写误删用户内容 | 高 | 快照、差异预览、删除上限、默认关闭、测试页先验证 |
| R4 | Notion 限流与配额（约 3 请求/秒） | 中 | 串行队列、进度提示、超限时显示“稍后重试” |
| R5 | 签名图片 URL 约 1 小时过期 | 中 | 不长期缓存签名 URL，按需重取 |
| R6 | 源切换竞态（草稿、发布队列） | 中 | 切换状态机；切换中禁止写入 |
| R7 | 当前环境无法编译 Dart | 高（环境） | 每期用 PR 驱动 CI；真机步骤写入未验证清单 |
| R8 | 总工作量大 | 高 | 按期合并，每期都可单独使用 |

## 10. 附录：事实来源

- 启动与 DI：`lib/init_dependencies.dart`
- 领域契约：`lib/features/blog/domain/repositories/blog_repository.dart`，`lib/features/blog/domain/repositories/comment_repository.dart`
- 路由守卫：`lib/router/route_paths.dart`（`protectedPrefixes`），`lib/router/app_router.dart`（redirect）
- 存储：`lib/core/storage/app_database.dart`（schema v22，`blog_cache` / `reading_history` / `publish_queue` / `account_drafts`），`lib/core/storage/backend_key.dart`
- 草稿：`lib/features/blog/data/datasources/sqlite_draft_store.dart`
- 发布队列：`lib/features/blog/data/datasources/sqlite_publish_queue_store.dart`，`docs/publish-queue.md`
- 朗读：`lib/features/blog/presentation/read_aloud/read_aloud_document.dart`
- 密钥契约：`test/unit/core/app_secrets_define_test.dart`
- 外链出口：`AGENTS.md`，`test/unit/core/external_link_guard_test.dart`
- 依赖：`pubspec.yaml`，`pubspec.lock`（`archive` 为 transitive，`file_selector` 为 direct）
- 平台实现（GitHub，`flutter/packages`）：`packages/file_selector/file_selector_android`（`getDirectoryPath` 与其单元测试），`packages/file_selector/file_selector_ios`（`lib/file_selector_ios.dart` 未覆盖 `getDirectoryPath`）
- Notion 目标数据库（Bottom Think）结构：2026-11-29 通过连接器只读查询；字段为 `Page`（标题）、`Slug`、`Excerpt`、`Date`、`Published`（复选框）、`FeaturedImage`（文件）、`Tags`（多选），以及 `Sub-item` / `Parent item` 两个关系字段。数据库 ID 不写入本文。
- Notion API 行为（版本、限流、签名 URL、块类型限制）：沿用 [Notion 内容源评估](notion-content-source-assessment.md)，本轮未重新核对官方文档。
