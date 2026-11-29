# 统一内容源：本机、no-wave 与 Notion

> 状态：draft ｜ 最后核对：2026-11-29 @ bd202d0 ｜ 范围：领域接口、本机源、Notion 源与跨源发布的**代码与单元测试**已写好；`flutter analyze` / `flutter test` / CI / 真机尚未运行（见 §9）

本文说明这次改动的形状：为什么把「内容源」抽出来、三个实现各自的边界、跨源复制/发布/冲突的规则、认证隔离怎么做到、支持哪些文件格式、数据库怎么迁移，以及**哪些部分还没有在真实环境里验证**。

它不替代以下文档，各管一段：

- [Notion 作为第二个内容源：可行性评估](notion-content-source-assessment.md)：为什么当初判断「可行但只能降级」，以及 Notion 的能力缺口。
- [SQLite 存储](sqlite-storage.md)：`belog.sqlite` 的版本节奏与降级限制（本文只讲 v23 新增的三张表）。
- [架构与约定](architecture.md)：目录分层、`Failure` 契约、依赖注入模块。
- [发布队列](publish-queue.md)：no-wave 发布失败后的排队重试。那是**另一个**机制，与本文的跨源发布会话不共用状态。

## 1. 一句话结论

App 里现在有三个可以独立使用的文章源：**本机 SQLite**（不需要账号，离线可用）、**no-wave 后端**（需要 no-wave 账号）、**Notion 数据库**（只需要一个 Notion Integration token）。三者共用一个领域接口 `ArticleSource`，由 `ArticleSourceManager` 决定当前用哪一个；跨源只需要「复制到本机」和「发布到远端」两个动作，任何写入都以目标源的回复为准，失败时源文章一个字节都不变。

## 2. 领域契约

### 2.1 文章是规范模型，不是三个模型的并集

- `lib/features/blog/domain/entities/article.dart`：`Article` = 标题、Markdown 正文、摘要、标签、文件夹、草稿标记、封面、正文格式、`ContentLoss`、远端链接、同步状态、`sourceMetadata`。
- 主键是 `ArticleRef{source, id}`，**从不**只有裸 id。字符串形式是 `source:id`（`ArticleRef.key`），可直接做 Map 键或日志标识。这挡住了「`local:1` 打开成 `notion:1`」这一类错误。
- `Article.contentFormat` 只有 `markdown` 与 `plainText`。后者表示「没有标记的纯文本」，提升到 Markdown 是无损的（纯文本是 Markdown 的子集），转换器不会替作者编造结构。
- `ArticleRemoteLink.revision` 是**乐观并发令牌**，语义由源决定：Notion 用 `last_edited_time`，no-wave 用服务端的工作版本号。它不是「最后一次同步时间」。
- `ContentLoss` 记录转换丢掉了什么：丢弃的块数、被压平的块数、过期图片数、被截断的字符数，加一组稳定码（`notion.*`、`docx.*`、`format.*`、`nowave.*`）。UI 展示它，写入方不得把有损转换当作无损。

### 2.2 端口

- `lib/features/blog/domain/sources/article_source.dart`：`ArticleSourceId`（`local` / `nowave` / `notion`，含 `wireName` 与 `tryParse`）、`ArticleRef`、`ArticleSourceCapabilities`（能否富文本、是否必须登录、能否作为发布目标）。
- `lib/features/blog/domain/sources/article_source_port.dart`：`ArticleSource`（`status` / `list` / `get` / `create` / `update` / `delete` / `refresh`）、`ArticleQuery`、`ArticlePage`、`ArticleDraft`、`ArticleUpdate`、`ArticleSourceStatus`、`sourceConflict()` 等失败助手。

`ArticlePage.isComplete` 是刻意的：Notion 有「一次查询只返回有限行」的限制，本机有单次读取上限。为 false 时界面说「可能不是全部」，而不是假装读完了。

### 2.3 三个实现

| 源 | 文件 | 认证 | 亮点 | 已知缺口 |
| --- | --- | --- | --- | --- |
| 本机 | `lib/features/blog/data/sources/local_article_source.dart` | 无 | 始终 ready；离线全功能 | 无富文本；不能作为发布目标 |
| no-wave | `lib/features/blog/data/sources/nowave_article_source.dart` | no-wave 账号 | 复用现有 `BlogRepository`，每次写入带 `NowaveSessionFence` | 结构化正文无法无损编辑时只读 |
| Notion | `lib/features/blog/data/sources/notion_article_source.dart` | Integration token | 动态 schema + 字段映射；分页；限流 | 表格只能压平；正文写入不支持嵌套列表 |

三个实现都在 `lib/di/sources_module.dart` 里注册，`app_modules.dart` 追加一行。没有新的第三方依赖。

## 3. 切换源

`lib/features/blog/data/sources/article_source_manager.dart`：

- `select(id)` 只做两件事：写一行 `content_source_choice`、换 `active`。**不发请求、不读另一个源的 token、不删任何数据。**
- 冷启动用 `ensureRestored()`（幂等），记住上次的选择；记不住或记的值这个版本不支持，就回到本机——本机永远存在。
- `statuses()` 逐个询问状态，**任何一个源抛异常都只变成它自己的 `unavailable`**，不影响其它源，也不会让页面报错。

界面在搜索标签页的工具栏里（`lib/features/blog/presentation/pages/content_sources_page.dart`）：不需要登录就能到达，因为在 `RoutePaths.searchContentSources` 这条路由上没有任何 `isProtected` 前缀。

## 4. 本机作为一等源

数据表在 [SQLite 存储](sqlite-storage.md) 的 v23；读写封装在 `lib/features/blog/data/local/sqlite_local_article_store.dart`：

- **写入串行化**：所有写走同一条队列，所以「自动保存」不会超过「先创建」，删除之后的迟到自动保存不会让文章复活。
- **自动保存**：`LocalEditorCubit` 在停止输入 `AppDurations.editorAutoSave`（2 秒）后真的写库，不是只留在内存。飞机模式下也一样，因为整条路径没有网络调用（验收场景 B）。
- **离开保护**：有未落盘文本时，返回先 flush；flush 失败才弹「放弃 / 继续编辑」，且放弃必须作者确认。
- **崩溃恢复**：因为自动保存就是落盘，重开就是那篇文章的最新文本，没有额外的「草稿恢复」状态需要维护。
- **删除**：`SqliteLocalArticleStore.delete` + 界面的 `showNoWaveConfirmDialog`；删本机文章不可撤销，文案直说。
- **发布链接**：`local_article_links` 记录 `(target_source, remote_id, remote_revision, sync_state, content_loss, last_published_at)`，主键 `(local_id, target_source)`，并对 `(target_source, remote_id)` 建索引，用于「这条远端文章是本机哪一篇发出去的」。

### 4.1 没有后端也能启动

本机源在数据层成立还不够：在启动层，如果 `API_BASE_URL` 缺失就直接抛错，用户根本走不到内容源中心。
所以启动分成两种形态（细节见[启动](startup.md#两种-boot-形态)）：

- `API_BASE_URL` 存在且合法 ⇒ `BootMode.nowave`，与以前完全一样。
- 缺失或空串 ⇒ `BootMode.localOnly`：只注册数据库、文档目录、恒离线 `ConnectionChecker`、本机源与
  内容源那一套；no-wave 模块首句 `if (!context.isNowaveEnabled) return;`；路由树没有四标签
  shell，`/` 重定向到 `/search/content-sources`，登录/注册四条路由不注册。`NoWaveBootApp` 也
  不再无条件把 `AuthBloc` 放上根（那会在本地模式第一帧抛错）。
- 存在但非法（`ftp://`、相对路径、带 query/fragment）⇒ 仍然抛 `StateError` 走启动失败页。

## 5. 文件格式

`lib/features/blog/domain/files/` 与 `lib/features/blog/data/local/local_article_files.dart`。

| 格式 | 导入 | 导出 | 说明 |
| --- | --- | --- | --- |
| Markdown `.md` | 是（含 front matter） | 是（原生可编辑） | 无结构损失；行首 H1 会变成标题并从正文移除，不会重复 |
| 纯文本 `.txt` | 是 | 是 | 标题取文件名；导出时可选是否带标题/摘要头部 |
| Word `.docx` | 是 | 是 | 见下 |
| JSON | 整篇文章或整库备份 | 是 | 备份外层是 `{format, version, exportedAt, articles[]}` |

DOCX 是手写的 OOXML + ZIP（`docx_archive.dart` 负责 ZIP，`docx_document.dart` 负责文档）：

- 读取：标题 1–6、引用、代码、一级列表嵌套、粗体/斜体/删除线/行内代码、链接；表格**压平并计数**，图片**丢弃并计数**，超长报错而不是截断。加密条目拒绝，解压尺寸有上限。
- 写入：同一套结构 + `word/numbering.xml`（`numId 1` 项目符号、`numId 2` 十进制，各 6 级），否则 Word 里的列表段落只有缩进没有符号。ZIP 用 stored（不压缩）+ 真实 CRC-32。
- 两条链路都产出 `ContentLoss`：`docx.images_dropped`、`docx.tables_flattened`、`format.docx_structure_flattened`、`format.markdown_signs_removed` 等。界面在导入完成和导出前展示。

上限：单个文本文件 2 MiB 字符，ZIP 512 条目 / 64 MiB。文件**读进内存**、不复制到缓存目录；导出写入 App 自己的 `article_exports/`，再交给系统分享面板——和现有的诊断导出、数据导出走同一个出口，不会静默上传。

## 6. Notion

### 6.1 认证：为什么是 Integration token，不是 OAuth

`docs/notion-content-source-assessment.md` 已经写过一次；这里给结论和代码位置：

- Notion 的公共 OAuth 需要 `client_secret` 和可公开回调的 `redirect_uri`。把 secret 放进客户端包等于发给所有安装者；这个 App 也没有可托管的回调服务。**所以这次不假装实现了 OAuth。**
- 落地的是内部集成（Integration）token：作者在 notion.so/my-integrations 创建连接、把目标数据库 share 给它，再把 `ntn_…` / `secret_…` 粘贴到 App 的设置页。secret 从不进 App；能否访问哪个库由作者在 Notion 侧决定，这比 App 里存一个全网可用的 token 更好。
- token 存在 `flutter_secure_storage`（键 `notion_connection_v1`），**没有明文回退**；`NotionConnectionManager` 拒绝形状不对的 token（`looksLikeNotionToken`：只接受 `ntn_` / `secret_` 前缀）。
- 撤销 / 重新授权：`disconnect()` 只清 Notion 这一个槽位；收到 401 时标记 `rejected` 而**不删 token**（作者还能看到是哪个工作区失效了），其它源完全不受影响（验收场景 D/F）。

### 6.2 API

`lib/features/blog/data/notion/notion_api_client.dart`：

- 固定 `Notion-Version: 2026-03-11`（缺这个头服务端直接 400）。
- 走 2025-09-03 之后的数据源模型：schema 读 `GET /v1/data_sources/{id}`，查询 `POST /v1/data_sources/{id}/query`，建页 `POST /v1/pages` 且 `parent: {data_source_id}`，搜索过滤 `object = data_source`。写「数据库」的地方都是「数据源」。
- 限流：`NotionRateLimiter` 是本地令牌桶（180/分钟、查询 3/秒），发送**之前**等待；`429` 按 `Retry-After` 记罚并重试，最多 3 次后退避；`529` 视为过载重试。
- 分页：`page_size` ≤ 100 + `start_cursor`，`block_children` 最多 1000 块后标记 `complete: false`（`ContentLoss` 会说「正文被截断」）。
- 错误分类：401 → `notion.unauthorized`（`FailureKind.auth`），404 → `notion.not_found`，409 → `notion.conflict`，400 → `notion.invalid_request`，网络/超时/离线各有一码。传输层永远不抛裸异常。

### 6.3 动态 schema 与字段映射

`lib/features/blog/domain/notion/notion_schema.dart`：

- 标题属性按**类型**找（每个库恰好有一个 `title` 属性，名字可能是 `Name` / `标题` / `Title`），绝不按名字猜。
- `NotionFieldMapping.suggest` 只按类型给出建议：摘要、标签等可选字段必须类型能装下才建议，`Status` 不会被当成标签。
- `remap(schema)` 在每次读取都重新对齐现有 schema：属性改名保留角色，改类型则丢掉该角色并报告，标题属性消失则回退到唯一的 `title` 属性。`signature` 变了界面提示「字段变了，请检查映射」而不是静默重映射。
- 写入永不发明 select/status 选项：目标库没有的选项就不写，宁可少一个字段也不改作者的表结构。

### 6.4 正文

`lib/features/blog/domain/notion/notion_blocks.dart`：

- 读：段落、标题 1–3、项目符号/编号列表、to-do、引用、代码（保留语言）、分割线、图片（含过期检测）、书签/嵌入/文件（转成链接并计数）、表格（读取子块后压平并计数）。不认识的块**计数并报告**，不静默丢弃。布局容器（column / toggle / callout / synced_block）的**子块**会被读出来当同级内容——Markdown 没有这些容器，丢掉内容才是错的。
- 写（`toBlocks(markdown, strict: true)`）：表格、原始 HTML、嵌套列表**拒绝**并给理由，而不是压平后说成功。超出 2000 字符的文本项按 Notion 的限制拆分；一次请求 ≤ 1000 块 / 500 KB。

## 7. 跨源复制、发布与冲突

`lib/features/blog/domain/sources/article_publisher.dart`（本机 → no-wave / Notion）与 `lib/features/blog/domain/sources/article_sync_service.dart`（三方比较与冲突解决）。

### 7.1 规则

1. **先写目标，再写本机。** 目标写入失败时，本机文章的内容与 `updatedAt` 都不变，也不记发布链接（验收场景 F）。
2. **重复发布是更新，不是新文章。** `publishLinked` 模式先查 `local_article_links`；有链接就连同上次记录的 `revision` 走 `update`，目标端返回新 revision 后才更新链接（验收场景 G / 幂等）。
3. **复制是复制。** `PublishMode.copy` 故意不记链接，所以下一次「复制」还是复制。语义在界面上写明。
4. **远端被改必须确认。** 发布前对比目标文章当前 revision 与记录的 revision；不一致就以 `publish.conflict` 停下，界面弹确认，作者选「覆盖」才带 `confirmedOverwrite: true` 重发。
5. **远端文章被删不是冲突。** 404 时重新创建并替换失效链接。
6. **Notion → 本机 / no-wave → 本机** 之前先重新 `get` 一次：列表行不带正文，复制一份空正文比失败更糟。已经复制过的（`findByRemote` 命中）直接返回原有本机文章，不产生第二份（`replaceExisting` 可强制再造一份）。

### 7.2 同步状态

本机文章的 `ArticleSyncState` 只描述**它与远端副本的关系**：`localOnly`（没有链接）、`pending`（本机改过、还没推）、`synced`（与记录的 revision 一致）、`remoteChanged`、`failed`、`conflict`。没有任何后台轮询或推送——Notion 的 webhook 需要一个服务端，这个 App 没有；假装「实时同步」是明确禁止的。

### 7.3 冲突解决（验收场景 H）

`ArticleSyncService.inspect(local)` 做三方比较（远端 revision 是否动了 × 本机 `updatedAt` 是否晚于上次发布时间），返回 `upToDate` / `remoteOnly` / `localOnly` / `conflict` 与远端正文。`resolve(report, resolution)`：

- `keepLocal`：本机正文不动，只把链接标成 `pending`，下次发布不再需要确认；
- `keepRemote`：用远端正文覆盖本机，时间戳取远端自己的，链接回写为 `synced`；
- `keepBoth`：远端正文成为**第二篇**本机文章（草稿），原文章保留链接并标 `pending`。界面会说明从此是两篇独立文章。

三个分支都是「文本 + 链接」一起写，不会出现正文和链接指向两个版本的状态。

## 8. 认证隔离

| 要求 | 做法 | 位置 |
| --- | --- | --- |
| 启动不强制 no-wave 登录 | 内容源入口在搜索标签页，不需要会话 | `lib/router/route_paths.dart`、`lib/router/app_router.dart` |
| 进入本机不刷新 no-wave token | 切换只写偏好；本机源 `status()` 是常量 | `article_source_manager.dart`、`local_article_source.dart` |
| Notion 模式不要求有效 no-wave token | Notion 只读自己的 token 槽位 | `notion_connection_manager.dart` |
| 一个源 401 不退出 App | 401 → 该源的 `rejected` 状态 + `FailureKind.auth` | `notion_connection_manager.dart`、`nowave_article_source.dart`（`isAuthorizationFailure`） |
| 不共享账号缓存 | 本机文章是**设备级**的，刻意不带 account id；no-wave 侧沿用既有 `backend_key` 分区 | `app_database.dart`、[SQLite 存储](sqlite-storage.md) |

本机文章刻意不属于任何账号：它们是「这台设备上的文稿」，删账号不该删文稿，切账号也不该看到别人的缓存。按账号分区的仍然是 no-wave 的缓存与草稿（既有行为，未改动）。用别人的手机登录自己的 no-wave 账号，也看不到对方的本机文章——那是设备的，不是账号的。这一点在 [README](../../README.md) 的已知限制里也写了。

## 9. 验证状态（必须按这个读）

本次改动**没有**在真实环境跑过：这个沙箱没有 Flutter SDK（`pub.dev` / `storage.googleapis.com` / `download.flutter.io` 均不可达），所以：

- `flutter pub get`、`flutter analyze --fatal-infos`、`dart format --set-exit-if-changed`、`flutter test --coverage`、CI **未运行**，不能声称通过。
- 实际做过的检查：所有新增/改动 Dart 文件都过了一个基于 tree-sitter 的语法检查（0 错误），`tool/ci/check_core_dependencies.py`、`tool/ci/check_doc_claims.sh`、`tool/ci/test_check_localizations.py`（ARB 键集与占位符）通过。
- 新增测试是按仓库既有测试风格写的（`drift/native.dart` 内存库、`MockClient`、`mocktail`），**但从未执行过**；它们证明的是意图与结构，不是通过。本轮新增的
  `test/unit/boot/boot_mode_test.dart`、`test/unit/di/local_only_boot_test.dart`、
  `test/widget/local_only_router_test.dart` 同样只是写下来，未运行。
- 没有对真实 Notion 工作区、真实 no-wave 后端或真机做过任何请求。

## 10. 需要的凭据（明确列出，不是「已具备」）

1. **Notion Integration token**：由使用者本人在 notion.so/my-integrations 创建，并把目标数据库「Add connections」给这个集成。App 不内置任何 token，仓库里也不该出现。
2. **notion 公共 OAuth 的 `client_id` / `client_secret` + 可公开回调的 HTTPS 端点**：本次**没有**实现 OAuth。若要实现「点一下就连上 Notion」，需要先有一个能保管 secret 的服务端，那是后端改动，不在本仓库。
3. **no-wave 后端地址 + 一个可用账号**：既有功能，未改动。

## 11. 已知限制

- Notion 正文写入不支持嵌套列表与表格；遇到即拒绝并说明，不做有损写入。
- Notion 图片是 1 小时签名 URL：本机保存的是链接，过期后需要重新拉取；`ContentLoss.imageUrlsExpired` 会提示。
- 没有后台同步、没有推送、没有定时轮询：冲突只在作者主动查看/发布时被发现。
- DOCX 只覆盖常见结构；复杂域、批注、页眉页脚、脚注不在范围内，导入时丢弃并计数。
- 本机文章不跨设备同步；唯一的迁移手段是 JSON 备份 + 恢复（`localBackupJson`），恢复按 `source:id` 幂等。
- 只有一个「发布目标已连接」的检查；如果作者在 Notion 侧把数据库取消共享，下一次写入会得到 404，界面会报「目标文章不见了」而不是自动重建（重建需要作者确认，避免在错误的库里造页面）。

## 12. 后续建议

1. 在 CI 里跑起这些测试，并按 `tool/ci/coverage_threshold.json` 检查覆盖率（新增代码目前没有实测覆盖率）。
2. 用一个真实的 Notion 测试工作区跑一遍场景 C / D / F / H，把 `docs/notion-content-source-assessment.md` 的状态从评估稿推进一格。
3. 把编辑器接上 `ArticlePublisher`（当前发布入口在文章列表行菜单里），让「写一篇 → 发到 Notion」在同一个屏里完成。
4. 如果要「点一下连 Notion」，先在后端加 OAuth 换 token 的端点，再回来改 `NotionConnectionManager.connect`。
5. 已知技术债：`NotionArticleSource._readBody` 对每个容器层多一次请求，深度上限 3；大文档的读取成本需要按真实限流再评估。
