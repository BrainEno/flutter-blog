# 多来源、本地优先：程序评估与分期计划

> 状态：draft ｜ 类别：draft ｜ 最后核对：2026-12-17 @ 87253cc0

本页回答一个问题：**「把本 App 升级成支持 no-wave / Notion / 本地三种独立内容源的统一
写作客户端」这件事，在当前代码里到底缺什么、什么已经在了、什么必须 owner 先决定**。
它不是愿望清单，也不宣告任何功能完成：文中每条「已有」都指向仓库里存在的文件，每条
「未验证」都写明白为什么没验。

配套决策记录：[ADR-0002 本地存储按来源命名空间](adr/0002-source-namespaced-local-storage.md)、
[ADR-0003 内容源用能力声明而非分支](adr/0003-capability-declared-content-sources.md)。
更早的可行性评估（Notion 侧的硬约束、限流、签名 URL、三种形态的成本）在
[notion-content-source-assessment.md](notion-content-source-assessment.md)，本页不重复它，
只更新它已被代码改变的那部分结论。

## 一、当前事实（逐条核对过）

| 需求点 | 现状 | 证据 |
| --- | --- | --- |
| 没有 no-wave **账户**也能启动并使用 | 已成立 | `lib/boot/boot_sequence.dart` 的会话恢复有超时兜底，超时只写一行 debug 日志；`article (guest)` 是 persona sweep 的常规一屏 |
| 没有配置 no-wave **后端**也能启动 | **已成立** | 缺 `API_BASE_URL` 是 `localOnly` 模式而不是故障（ADR 0004）：`initDependencies()` 走 `registerLocalOnlyModules`，只装设备侧的模块（`lib/di/local_only_modules.dart`），Local 库照常可用；**配了但地址格式坏**才抛错，由 `lib/boot/startup_failure_app.dart` 渲染成整屏失败 |
| 本地数据不依赖 no-wave token | 已成立 | 草稿/发布队列/离线库/缓存/阅读历史全部落在 SQLite（`lib/core/storage/app_database.dart`，`schemaVersion` 25；v22 删除了结构化草稿表，v23 建本机库，v25 建跨源记录），读写不经过 token |
| 本地行不会被另一个后端串读 | 已成立，且比旧评估更完整；命名空间也成了「源」的数据 | `blog_cache` 与 `reading_history` 的主键已含 `backend`；每个写入方在构造时 `_backend = nowaveNamespaceFor(apiBaseUrl)`，而 `backendKeyOf` 对非 HTTP(S) 直接抛错，所以没有 `''` 命名空间可漏；2026-12-01 起这条推导**只有 `lib/core/content_source/` 一个入口**（守卫：`test/unit/core/content_source_guard_test.dart`） |
| 离线可写、可恢复、可续写 | 已成立 | `docs/publish-queue.md`、`docs/unclaimed-drafts.md`、`docs/offline-library.md` 与各自测试 |
| Markdown 原生编辑 | 已成立 | `lib/features/blog/domain/authoring/article_markdown.dart` 与自研渲染器（`pubspec.yaml` 注释说明了为什么不用第三方 markdown widget） |
| 正文的无损转换边界 | 已成立，且方向正确 | `lib/features/blog/domain/entities/article_document.dart` + `Blog.editableBody`：**只有**「解析回去得到完全相同的 block 列表」才允许旧编辑器改；否则明确「不可编辑」而不是猜 |
| 「内容源」这个概念 | **地基已有**（12-01），**第二个远端源的读路径已落地**（12-09），**能力位开始真的在读**（12-11） | `lib/core/content_source/`：`ContentSourceId`（稳定 wire name）、`ContentSourceCapabilities`、`ContentSource.namespace`，以及由组合根派生的 `ContentSourceRegistry`（ADR 0009）。12-11 起能力位不再是摆设：路由按能力注册（不支持的路径注册成「这个源没有这一页」而不是 404）、viewer 按文章所属源的能力决定**要不要建** like/comment 的 provider、Profile 与底栏按能力隐藏条目、阅读标记跟着活动源走。仍**不完整**：能力位只覆盖共享入口点，源自己的入口点还没有自己的位 |
| Notion 作为运行时内容源 | **装配已落地**（12-10，issue #458） | 读路径（源模型、客户端、令牌安全存储、属性映射、blocks→Markdown、只读仓储）在 12-09 落地；12-10 补上装配：目标由「来源 + 身份」组成（`ContentSourceTarget`）、多来源注册表与活动目标、`notion` 作用域（`lib/di/notion_scope.dart`）、令牌校验与 data source 设置页（`lib/features/user/presentation/pages/notion_source_page.dart`）、换源服务与启动恢复。**还没有**：让写入可达的界面（写侧的传输、发送端与确认界面在 12-14 已落地，但没有一条路由打开它，能力位仍 `notionReadOnly`）、OAuth 授权流程、真实工作区的写入实测 |
| Notion OAuth / token 存储 | **存储已有，授权流程没有** | `NotionCredentialStore` 用 `flutter_secure_storage`（key `notion_token_v1`）；OAuth 授权流程需要 owner 提供 integration 的 client id 与 redirect URI，仍不存在 |
| DOCX 导出 / 导入 | **写侧已落地，读侧按内容拒绝**（12-06，ADR 0015） | `domain/local_docx_package.dart` 手写 OPC 容器、`domain/local_docx_document.dart` 做 Markdown→WordprocessingML 映射，**`pubspec.yaml` 未增依赖**（deflate 来自 `dart:io`）；四个导出形状 `backup`/`markdown`/`text`/`docx`，`LocalExportFile.contents` 因此是 `Uint8List`。导入选到 Word 文件时给的是「这是 Word 文件，还读不回来」（`looksLikeLocalDocx` 看内容不看扩展名）。**未在真实 Word/LibreOffice 里打开过**，见下面 §三 C.16 |
| 读别人写的归档 | **已泛化出 Notion 语义**（12-12） | `lib/core/archive/zip_archive.dart` 是不可信归档的唯一读取入口（目录闭合、条目上限由调用方给、长度与 CRC-32 都要兑现、解压边解边截断），`lib/core/archive/zip_format.dart` 是被写侧与读侧共用的一份格式数字；`notion_zip.dart` 只剩 Notion 自己的选择（哪些扩展名算内容、`__MACOSX`、分片包嵌套深度、页数与字节预算、错误词表）。**这不是 `.docx` 的读支持**，只是它的前提 |
| 跨源迁移/发布（Local→no-wave 等） | 不存在 | 发布队列只做「本地草稿 → 当前 no-wave 后端」，且带幂等键（`docs/publish-queue.md`） |
| 同步冲突（远端也改了） | 半成立，且形状可复用 | 服务端修订号已被建模成不透明值：`ArticleRevision`（`Blog.authoringRevision`）+ 写前校验；「冲突」目前只到「拒绝写并提示」，没有合并 |

一句话总结（12-11 复核）：**「源」这一层抽象已经在了，Local 是一等数据源，Notion 的读路径与
运行时切换也通了**。剩下的按源分开说：Notion 缺写入、OAuth 与真实工作区实测；Local 缺一个
**有名字的** `local` 构建产物与跨源流转；no-wave 缺的是真机与真服务端的验证。读侧与安全边界
仍然远比「再加一个 API」成熟——这句话没变，变的是它现在描述的是三条源而不是一条。

## 二、旧评估里那 8 个前置（本次复核后的状态）

| 编号 | 内容 | 复核结果 |
| --- | --- | --- |
| B1 | 领域契约里带 no-wave 类型（`NowaveSessionFence`） | **仍在**，但旧评估写「风险：低」**低估了**：实测 `NowaveSessionFence` 在 `lib/` 出现 175 次、涉及 65 个文件，另有 40 个测试文件引用它。它不是机械替换，需要按层拆成若干 PR |
| B2 | 启动只允许一个后端 | 仍在（见上表）；`CONTENT_SOURCE` 类配置不存在 |
| B3 | 本地缓存身份里没有「源」 | **已做**（`backend` 进主键，v17 原子重建；现为 v25，v24 把阅读历史改成按来源分行）。要做的只是把「backend = API origin」泛化成「namespace = 每个源自己给」 |
| B4 | 文章 id 同时是三样东西 | **已做**：`ArticleRef`（`lib/core/content_source/article_ref.dart`）把「哪篇文章」回答成「来源 + id」一对，另带写侧要用的 `serverId` 与 `revision`（明说不进身份）；`Blog.source` 默认 `nowave`，缓存、阅读历史与阅读标记都按这对值分行。仍只有 no-wave 一种**公开形状**（自定义 scheme 与 `WEB_BASE_URL`），因为别的源此刻还没有可分享的公开页 |
| B5 | 正文模型是 no-wave 的 block 版本 | 仍成立，但性质是**好消息**：`document == null` 时回退 Markdown 渲染，所以「Notion → Markdown」这条路本来就有落点 |
| B6 | UI 假设所有能力都存在 | **大部分已落地**（12-11）：`ContentSourceCapabilities` 现在有 `comments/likes/search/share/upload/publish/profile/authors/tags/categories/notifications/messages/readingHistory/guestReadingHistory` 这些位，路由、viewer、Profile、底栏都按它决定「有没有这一项」。仍**没有**的位：关注、媒体上传的独立入口、服务端搜索自己的页面 |
| B7 | 探针/诊断/分享写死 no-wave 形状 | **已收口**：探针目标是源声明的 `probePath`（no-wave `/api/v1/health`，Notion `/v1/users/me`），`lib/di/remote_scope.dart` 把它交给 `ApiConnectionChecker`——后者只认「把这个路径接到配好的 base 上」，不再认识任何源的路径；分享形状是源的 `publicLink`（`lib/core/content_source/public_article_link.dart`），深链解析也从它取形状（`lib/core/utils/article_deep_link.dart`）。Notion 的 `publicLink` 是 null：没有公开页就说没有，不拿 data source id 造一个 |
| B8 | token 绝不能进 bundle | 方向已有一半：`AppSecrets` 是编译期常量，所以 Notion token **不能**走这条路；`config-contract / no bundled secrets` 这道 CI 关在，但没有专门针对 `ntn_`/`secret_` 形态的扫描 |

## 二·附 Notion 侧硬约束的再核对（2026-11-29）

旧评估是按文档推导的，本次重新查证，结论一致，并补两条它没写的：

- `Notion-Version` 仍是每次请求必填，最新仍是 `2026-03-11`；
- 限流按**连接**算：非 Business/Enterprise 是 180 请求/分钟（平均 3/s），Business/Enterprise
  600/分钟；数据源查询另有约 3 请求/秒；超限 429 + `Retry-After`。旧评估说的「额度可能被
  别人用完」有正式名字：还有一个**按工作区共享**的额度，Notion 未公布具体数字，
  `Retry-After` 可超过 60 秒；
- 单次请求上限 1000 个 block 元素 / 500 KB，列表单页最多 100 条（`page_size`），
  富文本单条 2000 字符——这三条直接决定了转换器与分页的实现边界；
- 查询走 `POST /v1/data_sources/{id}/query`，database id 不能当 data source id 用，
  需先 `GET /v1/databases/{id}` 取 `data_sources[]`（与旧评估一致）；
- **新增**：Free 工作区若成员超过 1 人，有 1,000 block 的**终身**上限——个人自用够用，
  但它意味着「把 Notion 当主写作台」在免费档位上有硬天花板。

出处：Notion 官方 reference（`developers.notion.com/reference/query-a-data-source`）与
2026-10/11 三份限流汇总（we.inc、ivgraph.com、lilachbullock.com、autonoly.com）。这些是
**文档级**核对，不是对真实工作区的实测；实测需要 §六 的凭据。

## 三、需求里的 23 条验收，按「谁能做」分堆

**A. 现在就能在仓库里做完并让 CI 判定**（不需要任何外部凭据）

1. 本地数据不依赖 token、离线可编辑可保存、重启仍在、迁移与备份恢复 —— 大多已有，缺的是
   **把它们对「三源并存」也成立地钉住**（命名空间泛化 + 守卫测试）。
2. 「Local 是一等数据源」的读侧：本地文章列表、搜索、分类/标签、删除前确认、编辑恢复。
3. JSON 备份/恢复（结构化、含版本与校验和）与 TXT 导入导出——纯本地，可完整实现并测试。
   **导出一半已完成**（第 13 轮：整库导出成 JSON 备份 / Markdown / TXT，有损转换附带说明，见
   `docs/local-library-export.md` 与 ADR 0008）；**导入一半仍缺**，缺的不是解码器（`decodeBackup`
   已在 codec 里并带测试），是撞库策略与冲突 UI。校验和这一项也没做：备份文件里没有 checksum，
   损坏由 JSON 解析失败与 `format`/`version` 检查兜。
4. 能力声明 + 路由/入口按能力渲染；「当前源不支持」必须有说法而不是一个会失败的按钮。
   **两端都做了**（2026-12-11）：声明这半边早就有（且守卫要求每位都有读者，防止先建矩阵），
   入口渲染这半边也落地了——路由按能力注册，当前源没有的路径注册成「这个源没有这一页」
   （`lib/router/source_unsupported_page.dart`）而不是 404，Profile 与底栏按能力隐藏条目，
   viewer 按文章所属源的能力决定**要不要建** like/comment 的 provider。仍**没做**的：
   源自己的入口点（本地库的文件夹树之类）还没有自己的能力位。
5. `source` 维度的身份（`ArticleRef {source, id}`）与缓存/阅读历史命名空间打通。
   **已做**：`ArticleRef` 是领域、数据与展示都能命名的值；`Blog.source` 默认 `nowave`；
   `blog_cache` / `reading_history` 的行与列表上的阅读标记都带来源，标记在装载时逐行筛掉
   别的源写的行（12-11）。
6. 认证隔离的可测部分：一个源的 401/离线不影响另一个源与本地；切源不清另一个源的数据。
   **已做**（`test/integration/multi_source_matrix_test.dart`：启动、登出、切换、离线恢复四组，
   真 SQLite），且换到工作区再换回来不动后端会话（ADR 0013）。**未验证**的是真机与真服务端。
7. 回归网：§9 列的场景中不依赖真机的部分（A、B、E、J 及「401 不变成写」一类）。
   **已做**：上面那份矩阵、`test/integration/local_first_scenarios_test.dart`（K 场景）与
   `test/unit/messages/message_scope_guard_test.dart`（「外来票在请求发出前就被拒」）。

**B. 需要先由 owner 决定形态，代码才有正确形状**

8. 运行时三源切换 vs 构建期选一源发布（影响 env 契约、诊断、发布流程）。
   **2026-12-05 已决定**（[ADR 0012](adr/0012-runtime-backend-switch-within-compiled-origin-allowlist.md)）：运行时切换，但只能在编译期 `API_ORIGINS` 白名单内切；切换前缓冲落盘、先登出；会话记录自带 origin。实施顺序见 ADR。
9. 「不配置远端 origin 也能启动」以什么形式成立：放宽启动门禁，还是产出一个 `local` 构建
   （后者不削弱「release 包不能悄悄连错后端」这条既有安全性质）。
   **2026-12-03 更新**：第一半事实上已经成立并被测试钉住（`startupModeFor` 把缺失判成
   `localOnly`，`parseApiBaseUrlSetting` 只管格式，`StartupFailureApp` 不再对任何
   「没配」说话）。还缺的是第二半——一个**有名字的 `local` 构建产物**，让「这台机器上跑的
   是离线包」成为打包时的显式选择而不是缺失定义时的副产品。在那之前，`scripts/` 仍拒绝
   空 origin，所以离线只存在于开发者的 `flutter run`，进不了 release。
10. Notion 写入（方案 C）做不做：做 = 成本翻倍，且要重设计发布流程、封面链路、块级冲突。
11. 同步语义的边界：`Copy / Publish / Sync` 三种跨源操作里，`Sync`（持续关联）是否在本期。
12. 冲突策略：目前只有「拒绝写 + 提示」。要不要「保留双方 + 让用户选」，以及把什么当基准。
    Local 来源当前的形状是这条问题的最小可行版本，可作为讨论起点：拒绝写时**两份文本都留下**
    （行里是别人的、`local_article_autosaves` 里是自己的），既不自动合并也不自动丢弃；提示文案
    让作者重新打开取最新版本；重开后若缓冲区仍是基于旧 revision 写的，就显示为待处理的冲突而不
    覆写行（ADR 0005）。缺的是「让用户选」那一步的界面。

**C. 需要外部凭据或环境，仓库内只能做到 Mock 一层**

13. Notion OAuth 授权流程与 token 生命周期（需要 Notion 侧注册 integration、redirect URI、
    `Notion-owner-id`）。**我不会伪造任何真实调用成功的记录**。
14. 「动态读取 Database Schema / 字段映射」要对着真实库才能验收集（旧评估 §7 Q4 至今未答）。
15. Notion 图片签名 URL 1 小时过期、180 req/min 限流的真实表现。
16. DOCX 的排版保真：只能对样本文件比对，样本需要 owner 提供。写侧的**支持子集已定**
    （ADR 0015 的映射清单：标题/列表/引用/代码/表格/链接/分隔线，其余按损失上报），但「在真实
    Word 与 LibreOffice 里打开长什么样」在仓库内无从判定——没有桌面 Word，也没有样本，
    这一格仍是 **未验证**；`test/unit/local_library/local_docx_test.dart` 只证明容器与 XML
    自洽（自己写的字节自己回读），不证明与 Microsoft 的实现对齐。读侧同理，见 P4。
17. 真机、TalkBack/VoiceOver、系统最大字号（#365）。

## 四、分期（每格都能单独合并、单独验收）

**P0 地基（4 个 PR，无行为变化）**

- P0-1 存储命名空间泛化：`backendKeyOf` → 每个源自己提供 namespace；`blog_cache`、
  `reading_history`、草稿、发布队列的构造参数改名为语义正确的名字；schema 不需要新列
  （值域变化 + 迁移仅在未来引入第二个远端源时才需要）。**前半已做**：`ContentSource.namespace`
  是这件事的真相来源，`content_source_registry_test.dart` 钉死了它对四种 origin 与
  `backendKeyOf` 逐字节相同。**推导已收口**：六个 store 现在都问 `nowaveNamespaceFor`，
  `lib/` 里再没有别的 `backendKeyOf` 调用者（守卫钉住）。**下半段也已落地**（2026-12-02）：
  七个 namespaced store 的构造参数现在是 `String namespace`，值只由组合根
  `DependencyContext.storageNamespace` 给出（7 处 DI 装配点、15 个测试文件 78 个构造点，
  键值对普通写法逐字未变 ⇒ 无迁移）。落地时抓到 `SqliteProfileCache` 自己抄了一份规则（它不调用
  `backendKeyOf`，所以只数调用者的守卫看不见），守卫因此扩成两条形状检查：谁能推导、
  装配点递的是不是同一个表达式。**P0-1 到此完成**；只有「引入第二个远端源时需要一次值域
  迁移」仍按原计划留到那时再做。
  **第二个远端源已经出现，但迁移仍然不急**（2026-12-09，issue #458）：`ContentSourceId`
  多了 `notion`，而 `Blog` 也有了 `source` 字段（默认 `nowave`）——但 Notion 这一片**不往
  缓存里写任何行**（它的仓储只读，不碰 SQLite），所以磁盘上的 `backend` 值域没有变，
  一次迁移都还用不上。等它真的开始写缓存时再做，那时才知道该加列还是该加表。
- P0-2 **整条已合并**（ADR 0009）：`ContentSourceId` + `ContentSourceCapabilities` +
  `ContentSourceRegistry`，两个源（`nowave`、`local`）经 `registerContentSources` 在组合根
  注册；`boot_sequence` 与 `no_wave_boot_app` 改成问能力而不是比模式。**后半「按激活源装配每个
  领域仓储」也落地了**（2026-12-06，ADR 0009 补记）：`lib/di/content_source_modules.dart` 一张
  12 行的表把「源 → 模块」写成数据，设备半边与远端半边都是它的投影，
  `registerContentSources` 把注册表交回组合根去装配。当时「排在 P0-4 之后」的理由（领域签名里带着
  `NowaveSessionFence`）不再是前提——投影的单位是模块而不是签名，而 P0-4 已把那个依赖清零。
  守卫是 `test/unit/di/content_source_modules_test.dart`：一行 Local 模块没有设备形状，测试就红，
  不必等到有人离线打开 app 才发现那个按钮不见了。
- P0-2 的表在 ADR 0012 落地后多出**第二个维度**（2026-12-06，ADR 0012 实施）：每行现在说明自己
  属于哪个容器。Local 行是设备半边，登记在根容器里（换后端不动它们）；no-wave 行是远端半边，
  登记在一个**可丢弃的子作用域**里（GetIt 的 scope），切换时整体释放并按新 origin 重建。
  这条边界不是为了整洁：远端那一半里的每个带命名空间的 store（ADR 0002）都是按 origin 分行的，
  不跟着重建就会在新后端名下读到旧后端的行；会话、客户端与登录用户也必须跟着走，否则切换之后
  屏幕上还留着已经失效的账号。注册表多了一个显式的远端条目替换口
  （`ContentSourceRegistry.replaceRemoteOrigin`），它与启动时走的是同一个派生函数，所以「来源行
  印出来的 namespace」与「新 store 写下去的 namespace」不会各说各话。
  这条边界后来逼出一次归属修正（2026-12-06）：阅读历史与列表上的阅读标记原本登记在远端子作用域里，
  但它们是设备本地的（从不同步到任何地方），而且按账号归档——账号属于 origin，设备半边不能持有
  那个换后端时会被释放的 `AppUserCubit`。所以它们搬回根容器，跨过这条线的桥是 `DeviceIdentity`
  （`lib/core/common/identity/device_identity.dart`）与 `lib/di/device_identity_bridge.dart`：
  origin 那边发布账号，设备半边读自己那份副本，origin 被释放时账号随之清空。命名空间仍然是
  origin 级的，只是它不再在构造时拍死成一个值，而是每次读写都问注册表要当前 origin 的那一个——
  于是切换之后新后端名下看不到旧后端写的行，而历史本身仍然是设备的。
- P0-3 启动门禁按源**已落地**（2026-12-03，ADR 0004 补记）：未配 `API_BASE_URL` 是
  `localOnly` 模式而不是故障；配了就必须校验，`describeApiOrigin` 那行诊断只在有 origin
  时打。收尾的一半是把**失败面**改成与这句话一致：`StartupFailureApp` 现在按
  `StartupFailureCause`（存储繁忙 / 地址格式坏 / 其他）给三种不同回答，而
  `parseApiBaseUrlSetting(String)` 的非空签名保证「缺失算不算错」只在
  `startupModeFor` 一处决定。**B.9 仍未答的是另一半**：要不要有一个可安装的 `local`
  构建产物——本轮没替 owner 决定（没加新的编译期开关），`scripts/validate_config.py`
  与启动脚本仍要求非空 origin，这条不一致现在写进 `docs/local-development.md`。
  `tool/ci/check_env_asset_contract.sh` 核对过不必改：它管的是「`.env` 不许进包/进版本库」，
  与门禁按不按源无关。
- P0-4 B1 的第一段**已落地**（ADR 0010）：4 个 blog 仓储接口现在收不透明的 `WriteScope`
  （`lib/core/content_source/write_scope.dart`，故意零成员：领域只传递、不读取），no-wave 实现体
  在自己的边界上用 `NowaveSessionFence.from` / `fromOrNull` 认回票，外来票抛 `StateError`。
  调用侧一行未改（向上转型），mock 侧也一行未改——mocktail 的 `_getFallbackValue<T>()` 用
  `element is T` 匹配，注册过的 concrete fence 满足任何父类型（这条实测结论写进 ADR 0010，是给
  后续分片省一次「先猜框架行为」的循环）。第一次推送时剩下 15 个领域文件由
  `content_source_guard_test.dart` 的**双向棘轮**名单管着：领域新增文件 import 那个类型会失败，
  名单里的文件改完不删也会失败。
  「presentation 层与 40 个测试文件跟着改」这个预估方向错了：真正的分片边界是「谁在领域里**读**
  这个类型」（`notion_import_plan.dart` 要先决定 scope 的等价），不是文件数。
- P0-4 第二片**已落地**（同一 ADR）：`message`、`notification`、`account_session`、`user`、
  `account_editorial` 五个仓储接口与六个透传 usecase 换成 `WriteScope`，五个 no-wave 实现体各自
  在第一行用 `NowaveSessionFence.from` 认回票（`message_repository_impl` 里「不能把自己加进/踢出
  会话」这类**业务规则读值**留在实现体，不冒充领域规则；`test/unit/messages/message_scope_guard_test.dart`
  钉住「外来票在请求发出前就被拒」与「规则跟着票走、不跟着当前会话走」）；7 个手写 fake 跟着改签名，
  mock 侧仍然零改动。棘轮从「不看 fence」扩成「不看 `core/nowave/` 的任何东西」，扩完立刻逮到一处
  **文档没记**的洞：`comment.dart` 的 `CreateComment` 持有 `NowaveSessionIdentity`，让 comment bloc
  能订 `identityChanges` 并在每个 await 后比 `activeUserId`/`sessionGeneration`。它被记进第二条名单
  而不是就地抽象——给「身份变了没有」取一个跨源名字，正是 ADR 0009 否决过的预支；出路是接线
  （DI 直接把 identity 交给 bloc，让 usecase 忘掉它），不是加抽象。
- P0-4 第三片**已落地**（同一 ADR 补记 3）：Notion 那 4 个领域文件收成 `WriteScope`，代价是先把
  「scope 的等价是什么」答出来——`NowaveSessionFence` 改成 `final class` 并自己定义值相等
  （`userId` + `generation` 两个字段都比），`NotionImportPlan` 于是只比较 scope（`this.scope == scope`）
  而不读字段；`NotionImageUploader` 的字段改名 `scope`。plan 里原来那句
  `fence.userId.isEmpty` **没有搬进领域**，而是确认它早被 no-wave 的边界覆盖
  （`postJsonForViewerOnce` 的 `matches()` 与 `_requireSessionFence` 都在建请求之前拒空 `userId`），
  并新增一条测试钉住那个 refusal code。fence 名单清空后转成**硬规则**（domain 里出现即失败），
  并补一条反向断言：同一个 pattern 在 `/data/` 层仍必须数得出文件，免得「扫不到」被当成「通过」；
  再加一条形状规则：`lib/` 里每个 `implements WriteScope` 的类必须写 `operator ==` 与 `hashCode`。
  规则 8 当时只剩 `comment.dart` 一个文件。
- P0-4 **第四片已落地，整条 P0-4 关闭**（ADR 0010 补记 4）：`CreateComment` 那个
  `NowaveSessionIdentity` 字段删掉——它只是给 `CommentBloc` 当邮差。改由 `core_module` 注册
  `NowaveSessionIdentity`（同一个 manager 对象的别名，`app_modules_test` 用 `identical` 钉住），
  viewer 路由硬取并交给 bloc；local-only 侧由 `local_only_modules_test` 新增的第四行
  `isRegistered → isFalse` 保证「这里不该有它」。两条棘轮合成一条硬规则（`domain/` 不许出现任何
  `core/nowave/` import），活性控制与三条匹配指纹留下。至此
  `lib/features/**/domain/**` 对 no-wave 的依赖是 **0**：新源只要发自己的 `WriteScope`，
  领域层不需要新签名。

**P1 Local 成为一等数据源（3 个 PR）**

- P1-1 本地文章表（或复用 `blog_cache` + 显式 `origin='local'`）：列表、搜索、分类/标签、
  删除（带确认）、编辑恢复；全部离线可用。
- P1-2 JSON 备份/恢复（带 `version` 与校验和；导入前 diff 预览，拒绝静默覆盖）与 TXT 导入导出。
  第 13 轮交付了其中的**导出**部分（三格式、整库、单文件、损失说明）。2026-12-06 交付
  **校验和 + 导入的策略**这一半：备份文件 `version` 升到 2 并带 `checksum`（v1 只报「未经核对」，
  v2 对不上就整份拒绝），`buildLocalArticleImportPlan` 按 id 把每一行分成新增/改动/没变，
  `applyLocalArticleImport` 只写计划点名的行、改动以预览时的 `revision` 为写条件、被拒的行列进
  报告（不重试）。也就是「导入前 diff 预览，拒绝静默覆盖」这句话现在有了数据形状与测试
  （`test/unit/local_library/local_article_import_test.dart`）。**界面也落地了**（2026-12-07）：
  库页右上角多一个 `file_download`，选文件 → 预览（三类数量 + 会被替换的那几篇标题 + v1 的保留句）
  → 确认 → 结果；被拒的行留在库页上方那条 `NoWaveNotice` 里而不是 snackbar，拒绝的 code 进日志。
  端口 `LocalArticleImporter` 的三个缝（`pick`/`size`/`read`）与只假充选择器的测试替身
  （codec、计划、仓储、SQLite 全用真的）写在 `docs/local-library-export.md` 的「导入这一侧」。
  **P1-2 剩下的**：`markdown`/`text` 的读侧仍只有 codec——导出不保证可逆的格式，不该接进一个会
  写库的入口；以及逐条挑选，那要先决定「只导入一半」时的顺序语义。
- P1-3 统一文章列表 UI：显示「当前源 / 账户或工作区 / 来源 / 保存状态 / 网络状态」，
  切源不丢正在编辑的内容（这条要在 P1 就测，别等 Notion）。**第一行已落地**：本机库列表顶部
  由 `ContentSourceStatus` 说出「来源：这台设备」+（若有）后端 namespace，保存状态仍由既有的
  `localLibraryAccountNote` 承担，两个分支都有文案测试
  （`test/unit/local_library/local_library_source_line_test.dart`）。
  同一行现在也出现在**编辑器**里（紧挨 `_SaveStatus`，因为「这条会不会被上传」是在光标所在处
  被问的）与**诊断报告首段**（`sources nowave -> … , local -> local (device)`，由
  `tool/ci/` 之外的 `about_page` 从容器读取；容器未就绪时明确写 `unknown (boot did not
  complete)` 而不是抛异常——半份报告胜过硬邦邦的空白）。
  三个 builder 都显式传 `sourceStatus()`（`localNew` 一度漏掉，被这条测试逮住：`deviceOnly`
  是**默认值**，而默认值在一个有后端的 build 里不是「少一句话」，是「多一句假话」）。
  装配点那个 thunk 本身也必须**全函数**：`createAppRouter` 里直接 `serviceLocator<…>()` 会让
  「容器还没注册源层」变成整片本机库空白（CI 里先炸的是既有的 `/local/new` 保活测试，它只注册
  repository）。所以那条路读不到注册表时回 `deviceOnly`——那正是「这个容器没接任何远端源」的
  真话，而不是把异常咽掉。
  渲染层由 `test/widget/local_library_source_row_test.dart` 钉住，文案层由上面那份单测钉住。
  「网络状态」**故意不做**：可达性是实时值，写在「内容存在哪」那一行旁边会被读成承诺。
  「切源不丢正在编辑的内容」的第二句**已落地草稿那一半**（2026-12-04，
  ADR 0002 补记）：换 `API_BASE_URL` 重启后，前一个后端里自动保存的草稿不再只是「在磁盘上但
  永远读不到」——编辑器打开时问一句，愿意就 `saveIfAbsent` 复制进当前 namespace（原行不动），
  不愿意就什么都不发生，且**不叠加**在既有「发现草稿」那题之上、作者一开始打字就整题不出现。
  **本机库这一半也落地了**（2026-12-04，[ADR 0011](adr/0011-new-draft-slot-a-buffer-without-a-row.md)）：
  它问的不是「另一个 namespace 里的草稿读得到吗」，而是更前面的一格——一篇从没写进行的新文章，
  它的未保存文本本来就无处可挂（`local_article_autosaves` 拒绝没有行的缓冲区，那是 ADR 0005
  的兜底）。编辑器补一行（第一个按键）缩小了窗口却没关掉：create 在队列里、也可能被拒。现在
  `LocalArticleIds.newDraftSlot` 是那张表承认的唯一例外，create 落地时按「文本相同且不比行旧」
  交接，读回来不建行、不算 dirty，空文本等于放弃这份新稿。跑法：`test/integration/local_first_scenarios_test.dart`
  的 K 场景（local-only 容器写、下一个 launch 读、再下一个 launch 只剩行）与
  `test/widget/local_library_pages_test.dart` 的两条走查；「窗口里已经落盘」那一格由一扇挡住
  create 的门钉住（`test/unit/local_library/local_editor_cubit_test.dart`）。
  **同日按「数据安全专项审查」把这一半重做了一遍**（ADR 0011 文末补记）：槽的
  「有则恢复，读不到当没有」被推翻——`getAutosave` 的 `left` 与 `right(null)` 是两种答案，
  前者进 `LocalDraftSlotAccess.unknown`（槽与行都不写，只有作者按的 `retrySlotRead()` 能解），
  `putAutosave` 的 `Either` 必须检查（`blocked` 就不许建行），而写槽与建行改用同一份快照，
  交接条件才是构造出来的而不是巧合。新增的两句文案（`localEditorSlotUnreadable` /
  `localEditorSlotElsewhere`）就是为了让「读不到」在屏幕上是一句话而不是一行日志。
  两条边界写清楚：`ContentSourceRegistry` 的**远端条目**仍是 per-launch 派生的，但 ADR 0012 的
  运行时切源入口已经落地（只能在编译期 `API_ORIGINS` 白名单内切），所以切源前「尚未落盘的
  当前缓冲」会被写进本地槽（`PendingBufferWriters`）；杀进程仍然会丢，这一格不在本轮范围；
  本机库自己的 `local_articles` 也不需要这套机制（namespace 是常量 `local`，换后端不会把它
  藏起来）。
  未验证：没有真机跑过这条提示（本地无 Dart SDK，测试只在 CI 执行）。

**P2 Notion 只读源（旧评估 §4 的 P1，5 个 PR）**：`NotionClient`（钉 `Notion-Version`、
429/529 按 `Retry-After` 有上限退避、游标原样回传、错误映射成稳定 code）→ 可配置 property
映射 → blocks→Markdown（未知 block 显式占位，不静默丢）→ `NotionBlogRepository`（只读，
其余返回 `source.unsupported`）→ 设置页与安全存储 + token 撤销说明。

**P2 的第一片已落地**（2026-12-09，issue #458）。这片的边界是「**内容源这一层**」，
不是「App 里能切过去」：

- *源模型*：`ContentSourceId.notion`、`ContentSourceCapabilities.notionReadOnly`（无评论、
  无点赞、无发布、无个人中心、无上传），以及 `notionNamespaceFor`——命名空间按
  **data source** 派生（`notion:<id>`）而不是按 origin，因为所有 Notion 工作区共用
  `api.notion.com`，按 origin 分会把两个工作区混成一份数据。`contentSourceNamespaceFor`
  对 Notion **明确抛错**，不给「按 origin 派生」留后门。
- *客户端*（`lib/core/notion/notion_client.dart`）：`Notion-Version: 2026-03-11` 钉死；
  401/403/404/406/429/529/5xx 各有各的稳定 code（`notion.unauthorized` /
  `notion.forbidden` / `notion.not_found` / `notion.incomplete` / `notion.rate_limited` /
  `notion.server_error`）；429/529 按 `Retry-After` 退避且**有上限**（超过 5 秒就不等，
  直接说额度用尽）；游标**原样**回传；单页不超过 100（`AppLimits.notionPageSize`）；
  `request_status.incomplete_reason` 与 406 会说「这一页可能不全」。
- *令牌*：`NotionCredentialStore` 存平台安全存储（key `notion_token_v1`），不进包、
  不进 `--dart-define`、不进日志。
- *属性映射*（`NotionPropertyMap`）：标题、日期、标签、摘要、状态、slug、作者各自由一个
  **属性名**决定，默认是 Notion 自带的列名，可改。**配了而工作区没有那一列 → 记成
  「未映射」并报出来**，不用别的列去补，更不用标题去造一个 slug。（这一句当时只覆盖了
  「没有那一列」；名字命中而类型不对的静默，由下面 P2 的第三片处理。）标题另有 Notion 自己的
  类型标记兜底，所以工作区改了标题列的名字也不会读不到文章。
- *blocks→Markdown*（`notionBlocksToMarkdown`）：段落、标题 1–3、两种列表、待办、引用、
  代码、分割线、图片、书签、公式、toggle、子页面都转成 Markdown；**不认识的块写出
  「不支持的块类型：xxx」**而不是静默丢掉。Notion 托管的图片链接一小时过期，所以正文里
  是占位而不是链接；工作区自己外链的图片保留地址。
- *只读仓储*（`NotionBlogRepository`）：列表、详情、搜索三件事做得到，其余读写方法一律
  返回 `source.unsupported` 的失败。**列表不读正文**——工作区的额度是共用的（约 3 次/秒），
  正文只在打开文章时读，且嵌套深度有上限。
- *测试*：客户端、映射、转换器、仓储各有用例，全部走**本地 mock transport**，不伪造任何
  真实 Notion 调用成功的记录。

**P2 的第二片已落地**（2026-12-11）。这片的边界是「**活动源说了算**」：能力位不再只是
声明，路由、provider、阅读历史与运行时切换都按活动源走。

- *能力位真的在读*：`ContentSourceCapabilities` 多了 `comments/likes/search/share/
  upload/publish/profile/authors/tags/categories/notifications/messages/readingHistory/
  guestReadingHistory`。读取点在四处：`lib/router/app_router.dart`（按能力注册路由）、
  `lib/features/blog/presentation/viewer/viewer_article_body.dart` 与
  `reader_app_bar.dart`（按能力隐藏入口）、`lib/features/user/presentation/pages/
  profile_page.dart`（按能力隐藏账号类条目）、`lib/router/home_shell.dart`（底栏：
  不能搜的源没有搜索页，不能收藏的源没有收藏页）。
- *不支持的路由仍然注册*：路径在当前源没有对应能力时注册成
  `lib/router/source_unsupported_page.dart`——它说「作者主页——当前来源不提供」，
  而不是 404。404 会把责任推给链接，而链接在它自己的源里是对的（ADR 0003）。
  搜索与收藏两条路径也按能力走：不能搜的源不提供搜索页，不能收藏的源不提供收藏页——
  否则它们会**穿过**工作区作用域去问底下的后端，列出另一个服务器的行。
- *provider 也不建*：viewer 路由按**文章所属源**（不是活动源）的能力决定要不要建
  `BlogLikedBloc` 与 `CommentBloc`。这是 Notion 隔离的关键：GetIt 的作用域是向外解析的，
  工作区作用域底下压着 no-wave 作用域，只隐藏按钮不够——provider 会被解析到**底下那个
  源**的注册上，读者会看到另一个服务器的评论。
- *阅读历史分两份*：`ReadingAudience` 把「谁的行」分成账号与设备两半
  （`lib/features/blog/domain/entities/reading_audience.dart`）。签到的人读的行属于
  账号，没签到的人读的行属于设备；`guestReadingHistory` 这一位由源决定「没签到的人
  算不算有历史」。Notion 没有账号，所以它只有设备这一半。
- *阅读标记跟着活动源*：`ReadingMarks` 现在持有 `ContentSourceRegistry`，订阅
  `activeSourceChanges`；活动源一变就清空标记并按新源重读，而**重读时逐行筛来源**——历史表里
  存的是这个人所有源的行，写在别的源上的位置既不显示，也不会因为 id 撞了就标到这边来；保存
  位置同理，只有落在活动源上的那一次才更新列表。内存里那份表的键也带来源（形状同
  `ArticleRef`，写作 `<source>:<id>`），所以两个源共用一个 id 也不会互相顶掉。注册表还多了一条
  规则：`activate` 同一个目标**不**再报一次变化（一次切换只播一次）。
- *切换的顺序*：`lib/di/source_switch.dart` 在重建 generation 之前**点名**目标，
  所以重建出来的 router 拿到的是**新**源的能力。点名的**只有接线一处**：
  `SourceSwitchService` 不再自己激活，只**检查**接线有没有点名——没点名就报失败，
  因为那时的应用读的还是原来那个源。注册表在「活动目标真的动了」时才广播，
  所以一次切换只广播一次，阅读标记不会清两遍。
- *摘树那一格是有承重作用的*：底栏四个 tab 的 navigator 各持一个顶层
  `GlobalKey<NavigatorState>`（`lib/router/app_router.dart`），而一个 GlobalKey 同一时刻只能
  属于一棵树。所以「先把树摘掉、再建新 router、然后放回」不是整洁问题而是硬前提——把新 router
  直接盖在旧树上，旧壳层还攥着那些键，Flutter 会在收树时报 Duplicate GlobalKey。这条是在测试里
  被撞出来的（`test/widget/source_capability_routes_test.dart` 换源那一条），写在这里是为了让
  下一个人不用第二次发现它。

**P2 的第三片已落地**（2026-12-06）。这片的边界是「**列名要能核对，核对不了就要说**」。
触发它的是第一次读到真实工作区的表结构（只读，见 §六 那一格）：那张表里有一列**名叫
`Published` 的 checkbox**，而 `Published` 正是默认映射用来取发布日期的列名——名字命中、类型
不对，于是文章的日期静默落到 `last_edited_time` 上，而 `unmappedProperties` 是空的，第一片
那句「配了而工作区没有那一列 → 报出来」在这种情形下什么都不会报。

- *两个通道分开*：`NotionMappedArticle.unmappedProperties` 只说「这个名字在表里不存在」，
  新增的 `propertyIssues` 说「名字存在，但它不是这个字段读得动的类型」（带实际类型）。
  不能并成一个：改名治得了 absent，治不了 wrongType，混在一起读者会去改一个本来对的列名。
- *一张类型表两边共用*（`notionPropertyTypesFor`）：映射读某一列时按它验，设置页核对表结构时
  也按它验，两边不可能各执一套标准。表里每个字段就是那个字段的读取器**真的会读**的那些类型——
  写这张表时抓到一处不一致：`summary` 允许 title 列，而 `_summaryOf` 只读 `rich_text`，
  于是核对通过、文章里什么都没有；现在读取器两种都读。未知的字段名返回**空集合**而不是 null，
  所以调用方打错字段名会得到一串报告，而不是一路放行。
- *checkbox 不当发布位*：`status` 只接受 select / status。一个布尔值必须有极性，而唯一的
  线索是列名——照着 `Published` 猜「勾了就是发布」，那么哪天有人把同一列命名为 `Draft`，
  整本没写完的书就全公开了。那是暴露内容，不是显示不准，所以宁可报 wrongType 也不猜。
- *列名存在设备元数据里*（`NotionSourceSettings` 的 `notion_property_map`）：列名是关于一张表
  的事实，不是凭据，不进安全存储；**没写过 = 用默认名，写了空串 = 关掉这个字段**，这两件事必须
  分得开，否则读者清掉 Summary 之后下一次启动它自己回来了。键排序后写入，所以重复保存是同一串
  字节；读不懂的 JSON 一律退回默认值——这一行会活过一次数据库还原。
  界面那条规则要与这个拆分同构：**空白的输入框保留设备已保存的那个决定**——原本有名字而现在空白
  才是「关掉」，一直空着的是「从没配置」。否则读者只改日期，就会顺手把另外四个字段关成没有。
- *设置页能核对表结构*（`notion_source_page.dart` 的 `checkColumns` 注入点）：读者按下
  「核对」时，用**输入框里当前那一串**（不是已保存的那一份）去 `readPropertyColumns` 拿列名、类型，以及选择列的选项，
  逐条说「找不到 X 这一列」或「X 是一列 checkbox，这个字段读不了它」。核对**不写任何东西**——
  问一个配置对不对，不该顺手把它变成生效的配置。标题列不给输入框，因为 Notion 自己标了哪一列
  是标题，而真实工作区的标题列叫 `Page`，靠标记而不是靠名字才读得到。
- *当时没做*：读文章时那一页的 `propertyIssues` 还没送到界面上（仓储照旧丢掉逐页的 issue）。
  列表页一次几十篇，同一个错配置会报几十遍，要的是聚合后的一个提醒——那一片已随下面的第四片
  落地；这一片留下的诊断入口是设置页那一次主动核对，它在任何一篇文章被读之前就能说出问题。


**P2 的第四片已落地**（2026-12-13）。这片的边界是「**逐页的抱怨变成一条读得下去的提醒**」。
第三片把问题说清楚了，但只有设置页那一次主动核对说得出声：读者真正看到空日期的地方是列表，
而那里什么都没有。

- *聚合在领域，不在界面*（`notion_mapping_rollup.dart`）：一页页的 `propertyIssues` 与
  `unmappedProperties` 数成 `NotionMappingFinding`——同一个问题一行，旁边是它出现过的行数。
  把名字还原成字段靠 `NotionPropertyMap.nameFor`，那是新加的、也是唯一回答「这份工作区为这个槽
  挑了哪个名字」的地方（`checkNotionPropertyMap` 现在也走它，于是少了一份抄七遍字段名的清单）。
  页级报告只知道**名字**，而「表里没有 `Status` 这一列」这句话在没有「它是状态槽要的」之前
  是不可行动的——这正是 ADR 0016 把通道分开的原因。
- *行数而不是篇数*：草稿不进列表，但那一行的列是什么类型不会因为不进列表而变。数字若随过滤器
  漂移，读者就学不会把它当成证据。
- *顺序由字段表决定，不由行到达的顺序决定*；`mergeNotionMappingFindings` 让第二页**加到同一行**
  上，而不是每滚一屏多出一段。刷新是一次新的第一页，计数因此重算——改了配置之后不需要重启应用。
- *界面上只说三条*，其余计数（`notionMappingFeedMore`），动作把读者带去设置页逐条看全。一份
  盖在列表上的诊断墙，读者的应对方式是绕着走，不是照着改。
- *一句话只有一处措辞*（`presentation/notion/mapping_words.dart`）：设置页与列表页共用同一句
  「哪一列、是什么类型」。两处各写一遍，读者就要学两句话，然后怀疑它们是两件事。
- 顺带把 `incompleteReason` 说了。这个字段从第一片起就挂在 `BlogFeedPage` 上，实体注释写着
  「app 也会说」，而界面上从来没有过——现在有一条 info 提示。文档写而代码不做，是比没写更坏的
  状态，因为下一个人会照着它相信已经做了。
- *仍然没做*：搜索页没有承载诊断的通道（`searchBlogs` 返回 `List<Blog>`，改成带报告的结构会
  动到 `BlogRepository` 的契约，那是另一片）；标题缺失而整页没读成的行不贡献任何计数（映射器在
  报告之前就返回 null），所以「N 行」说的是**读成的那些行**；一个来源一次只显示一份报告，
  不区分是哪一本数据库的表——多数据库的区分属于 Notion 写入那一片。

**P2 的第五片已落地**（2026-12-13，写侧的形状）。边界收在一句话上：**说清这篇文章写回这张表会落在哪些列、
哪些列写不进去**——不发请求、不要 token、不开能力位。

- 落在领域（`domain/notion/notion_write_plan.dart`）：`planNotionArticleWrite` 吃 `NotionWriteContent`
  ＋表的 schema（`readPropertyColumns` 给的 name→type）＋列的选项表，吐出一份 `NotionWritePlan`：
  `targets` 是能写的槽，`blocked` 是不能写的槽**各带一个原因**。原因分红是因为办法分红：
  改列名治 `columnAbsent`，什么都治不了 `columnReadOnly`，`optionMissing` 要换的是**词**不是列。
- **写侧比读侧窄，而且四处窄得各有理由**（`notionWritableTypesFor` 与 `notionPropertyTypesFor` 是两张表，
  不是一张）：`tags` 只有在**恰好一个标签**时才接受 `select` 列（多选列装得下一个列表，单选列装不下）；
  `summary` 不接受 `title` 列——读的时候接受（有人把导语存在标题里，读它是诚实的），写回去会盖掉标题，
  所以它有自己的原因 `wouldOverwriteTitle`；`slug` 不接受 `formula`／`select`；`author` 不接受 `people`
  （那一列要的是 Notion 身份，app 手里只有一个显示名）。
- **计算列的名单只有一份**（`notionReadOnlyPropertyTypes`）：读侧要能读 `formula` 里的 slug，写侧必须拒绝
  写它——同一条事实的两个方向。分开放就会在有人修其中一边时互相打脸，这是 ADR 0016 反对的东西。
- **标题按 Notion 的标记找，不按名字**：一张表恰有一列被标为 title，schema 里认得出它（`titleColumn`）。
  配置里写的标题名如果**不是**那一列，这一片选择拒绝写而不是"那就写到你指的那列"——把一个标题塞进
  非标题列，Notion 会整页退回。
- `NotionWriteContent` 不带三样东西，各有一句理由：`Blog.summary` 可能是 app 从开头截的（把机器截的句子
  写回作者名下，是 app 冒充了作者），`blog.id` 在 no-wave 是 slug、在 Notion 是 page id（两个事实，
  不是一个东西的两个名字），而**发布与否根本不是这个类型的字段**——`isDraft` 来自一张属于工作区的
  status 选项，而 status 的选项无法通过 API 新增，编一个词正是 ADR 0016 拒绝的猜测。
- 选项这道闸门是**真实的**：2026-12-13 又用只读 connector 核了一次这本表（`01331af0-…`，"Bottom Think"），
  `Tags` 是 multi_select，只有 其他／诗歌／小说 三个选项，`Published` 是 checkbox，`Excerpt` 才是那段导语，
  标题列叫 `Page`。所以按默认映射写回这张表，只有**标题与已在表里的标签词**落得下去，日期与摘要都落不下去；
  把 `Date`／`Excerpt`／`Slug` 指对之后，五个槽才通。测试里就把这本表当夹具用（列名、类型、选项，不含内容）。
- **哪些是 CI 说过的，哪些是本地说过的**：`analyze / flutter-analyze` 抓到三处 `String?` 传给
  `String`（我把「是不是标题」和「有没有列名」挤在同一个变量上，流程分析证明不出来），`test / flutter-test`
  把这 22 条断言跑绿（PR #469，run 49074984589，2026-12-13，13/13）。这一句记在这里是因为本地那道
  静态闸（imports / symbols / package types）**不会**告诉你这件事：它们查的是文件看得见什么，
  不是类型推不推得出来。沙箱里没有 SDK，凡是「测试跑过了」的断言只能来自 CI。
- **仍然没做，而且刻意不做**：不新增任何 `NotionClient` 写方法、不开 `notionReadOnly` 之外的能力位、
  界面上没有一句"能不能写"——app 目前根本不写 Notion，先说"写回去会怎样"是把没走的路说得像走通了。
  正文（blocks）不在这份计划里，那是另一张映射表（`hydrateFromNotion` 的镜像，属于写入那片的第二半）。
  当时 `readPropertyTypes` **丢掉了选项**，所以任何 select/status 写回在它之上只能被拒绝、不能被承诺——
  这一条由第六片改掉。

**P2 的第六片已落地**（2026-12-13，一次请求把整本表说清：列的类型**与它自己的选项**）。
第五片留的那个洞是诚实的、也是致命的：`optionMissing` 这道闸门在当时的 client 上**永远**只会拒绝，
因为没人能把选项递进来——一个只能说不的闸门，与没有闸门，对写的人而言是同一件事。

- `NotionClient.readPropertyTypes` → **`readPropertyColumns`**，回 `NotionPropertySchema`：
  每列的 `type`，加上**该列如果被问到就给出过的选项**。名字跟着内容改，不是因为好看：
  一个叫 `types` 的方法带回一份词表，就是下一处要有人去猜的 drift。
- **不额外花一次请求**。Notion 把一种类型的设置放在与类型同名的键里
  （`"Tags": {"type": "multi_select", "multi_select": {"options": [{"name": "诗歌"}, …]}}`），
  所以「这一列是什么」与「这一列有哪些词」本来就是同一个回答的两半。分两次问，等于给表留出
  一个可以在中间变身的机会。
- **选项是按 payload 的形状读的，不是按类型名单**：client 不持有一份「哪些类型会 select」的清单。
  那条清单会在 Notion 新增一个类型的那天变成过期意见，而它反对的正是它自己读到的东西。
  领域里那份 `_selectingTypes`（写侧的闸门）问的是**另一个问题**：「这个槽的值能不能只用一个已有词承诺」。
  两份清单各说各的事，这才是 ADR 0016 要的「同一件事只住一个地方」的另一半。
- **`null` 与 `[]` 是两个事实**：`options == null` 是「回答里没带选项这一项」，`[]` 是「表说它一个词都不给」。
  只有后者会出现在 `optionWords` 里（空的集合）；前者不进那张表，于是写侧照旧拒绝——
  而不是把「没读过」读成「读到了空」。这是这片里唯一一处一眼看不出的设计。
- 界面对这次改动**没有意见**：设置页的核对本来就只要 `schema.types`，注入点签名没动，
  所以那三条 widget 测试说的是同一句话。改的是它底下那次请求带回了什么。
- **真实形状第三次核对**（2026-12-13，只读 connector 读同一本 `01331af0-…`，这次拿到的是**原始 JSON**）：
  `Tags` 的选项确实是 `其他／诗歌／小说`（带 id、color、description，顺序如此），`relation` 列的嵌套里
  另有一个 `type: "single_property"`——所以列级类型不能被内层那个顶掉。测试就按这个形状钉住它。
  **仍未验证**：这段 JSON 是 connector 读到的，不是本项目 client 的 HTTP 栈读到的；我们的解析器只跑过
  fixture，而 connector 用的 Notion-Version 可能与 `kNotionApiVersion`（`2026-03-11`）不同。
- **这片之后仍然没有写入**：不开能力位、不发请求。下一步是序列化（把 `NotionWritePlan` 变成 payload）
  与 blocks 那张映射表；`optionWords` 现在有两个消费点（写侧闸门、以及一个能把「这本表只有这三个标签」
  说给读者听的界面），界面上那一格还没做。

**P2 的第七片已落地**（2026-12-13，写侧的序列化：一份计划 → 一个 `properties`）。
这片只回答一件事——**计划允许的那些槽，Notion 的 JSON 长什么样**——仍然不发请求、不要 token。

- 落在 `data/notion/notion_write_payload.dart`（`notionWriteProperties(plan:, content:)`）。
  为什么不是 `NotionClient`：`check_core_dependencies` 把 `lib/core/` 放在 feature 之下，
  client 不能引用领域类型；把序列化塞进去就得让 client 重新收一份「哪个槽是什么」的参数，
  那条规则就搬了家。为什么不是领域：领域的产物是**决定**（能不能写、为什么不能），
  而 payload 是**词汇**（`{"multi_select": [{"name": …}]}`）——它是 Notion 的话，不是 app 的话。
- **payload 的键就是列的类型**：`{"Tags": {"multi_select": [...]}}`，而写侧类型表 admits 的每一个类型
  本来就与它自己的键同名。所以 `NotionWriteTarget.type` 不是调用方要记住的细节，**它就是那个键**。
  序列化器若改成按字段名硬编码，就等于把类型表抄了第二份——正是 ADR 0016 反对的那种 drift。
- **计划没批准的槽，body 里不许出现**：默认映射下 `Published` 与 `Summary` 都被拒，
  于是它们连键都没有。一个会绕过计划自己塞列的序列化器，等于告诉读者「那道闸门是装饰」。
- **rich_text 按 Notion 的上限切，不截断**：一个 rich text 对象最多 2000 个 UTF-16 单位
  （emoji 算 2 —— 与 Dart 的 `String.length` 同一种数法），超了就切第二项，
  且**绝不把一对 surrogate 劈成两半**（半个字符不是字符，Notion 会整条退回）。
  切分是无损的：数组本身就是文本，按顺序读回来一样。这个数字住在 `AppLimits.notionRichTextMaxUnits`
  而不是这个文件里——#425 那条「服务器 enforced 的长度上限只有一个家」的守卫（`app_limits_guard_test.dart`）
  正是这么抓我的：第一版把 `const int kNotionRichTextLimit = 2000;` 写在了 feature 里。
- **标签按列自己的形状写**：`multi_select` → `[{"name": …}]`；`select` → `{"name": …}`
  （只有恰好一个标签时才走得到，多选会被计划挡住）；`rich_text` → 逗号加空格连起来，
  因为 `NotionArticleMapper._tagsOf` 读这一列时就是 `split(',')` 再 trim——**写回的形状必须能被同一个读者读回来**，
  这条由测试直接钉住（见下）。
- **日期写「哪一天」，不写「哪一刻」**：`{"date": {"start": "YYYY-MM-DD"}}`，取本地日历日——
  因为 `Blog.updatedAt` 是一个顶替文章日期列的时间戳，写回一个时刻是给了表一份它从没提供过的精度；
  而本地那一天，正是读者在屏幕上看到的那一天。
- **一个会丢字的 body 宁可抛错**：计划给了标题列而内容没有标题 → `ArgumentError`（Notion 会安静地建一个
  无名页，那比一次失败更糟）；计划批准了某槽而内容没有值 → 也抛错，因为这两者本该由同一个
  `carries` 决定，走到这一步说明它们已经分家，安静地少写一列会把这件事藏起来。
- **写形状与读形状是同一件事的两面——这条现在有一条测试证明**：把序列化器产出的 payload
  补上 Notion 回答时才会加的 `type` 与 `plain_text`，喂给 `NotionArticleMapper().map(page:)`，
  标题／标签／摘要／slug 原样读回，且 `propertyIssues` 为空（我们自己写的 body 不会是类型抱怨的来源）。
  那个补形状的小工具是**fixture**，不是对 API 的断言——它镜像的是 2026-12-13 从真工作区读到的读形状。
- **仍然没有写入**：`NotionClient` 一个写方法都没加，能力位仍是 `notionReadOnly`，界面上没有一处
  暗示 app 会写。剩下的两步是**正文 blocks 的映射表**（`notionBlocksToMarkdown` 的镜像，已落在
  下一片）与**真正发请求那一片**（它才需要写作用域、冲突处理与「改哪一列」的确认）。
  还有一件小的没解决：**`create` 与 `update` 是不同的动词**——同一个 payload 在前者会创建无名页、
  在后者只是不改；这片只写 properties，动词留给下一片决定。

**P2 的第八片已落地**（2026-12-13，正文：一段本地 Markdown → Notion 的 `children`）。
第七片写的是**列**，这片写的是**正文**；两者都仍然不发请求。

- 落在 `data/notion/notion_write_blocks.dart`（`notionBlockChildren(blocks:)` 与
  `notionBlockChildrenFromMarkdown(markdown:)`），返回 `NotionBlocksWrite{children, losses}`。
- **解析用 app 自己那个解析器**（`parseArticleMarkdown`）。这片要处理的是**编辑器的方言**：
  反斜杠转遍所有 ASCII 标点、`#` 被 clamp 成 level 2、列表靠 `_parseList` 的续行规则成组、
  `- [ ] x` 这种 checkbox 在本地 dialect 里根本不是 checkbox。在这片里再写一个 Markdown 解析器，
  就是把这套规则抄第二份——ADR 0016 反对的正是这个。
- **入口是 `List<ArticleBlock>`，Markdown 只是便利层**：这条是被测试逼出来的。`renderArticleMarkdown`
  不写 attribution（`editableBodyOf` 因此对带出处的引用**直接拒绝打开**），所以从 Markdown 进来的正文
  永远不会有 attribution 这一格——第一版我把「引用出处写不进 Notion」这条报告写成了一条**永远走不到**的
  分支。改成接住 typed blocks 之后，它是版本化文档带进来的真事实，而 `…FromMarkdown` 那个入口在 doc 里
  就把这件事说清楚。
- **标题等级表由读侧决定，不由排版口味决定**：`notionBlocksToMarkdown` 把 `heading_1/2/3` 写成
  `#/##/###`，而 `parseArticleMarkdown` 把它们读回 **2/2/3**（它自己的范围是 2..4）。
  所以只有 `heading_2` 与 `heading_3` 是「写出去什么级、读回来什么级」；app 的 level 4 在 Notion 没有对应块，
  写为 `heading_3` 并**报告**。用 `_headingType(level) = heading_level` 那张看似最自然的表，会把 level 3
  读回成 level 2——这条是 round-trip 测试抓出来的，不是推出来的。
- **三种形状 Notion 没有栏位，全部进 `losses`**：引用的出处（`attributionNotWritten`）、图片的 alt
  （`imageAltNotWritten`，Notion 的 image 只有 caption）、以及第四级标题（`headingLevelClamped`）。
  出处不折进引文里：**把字塞进别人的引号**比少一行字更糟，而 `editableBodyOf` 早就用同一条理由拒绝打开。
- **站内相对地址的图片不会被写出去**：`isValidArticleResourceUrl` 允许以斜杠开头的站内路径
  （网站自己会拿 origin 去补，所以那些字不是这个仓库里的文件，docs 的引用闸也不该把它们当成文件），
  Notion 不行。`resolveArticleResourceUrl(src, webBaseUrl:)` 补成绝对地址就写；补不到就**跳过该块并报告**，
  因为 author 自己工作区里那张坏图比少一张图更气人。`webBaseUrl` 由调用方给（测试里传 `''` 才是
  「没配站点」这个确定状态——不传就会落到 `AppSecrets`，那条断言会变成环境的函数）。
- **Notion 的两个数组上限在这片里够不到，所以不写代码**：一个 `rich_text` 数组最多 100 项
  （每项 2000 单位），而 app 自己留住的正文块最长 `AppLimits.articleBlockMaxTextLength` = 20000 单位 =
  **10 项**。所以没有「跨块拆文本」这条规则，也没有它的测试。这两个数字来自本轮读到的 Notion connector
  工具 schema（`maxItems: 100`、`maxLength: 2000`），**未**向真 API 核对。
- **标记是单向的**：本地五种 mark（bold/italic/underline/strikethrough/code）与 Notion 的
  `annotations` 一一同名，所以不需要翻译表；但 `notionRichTextToMarkdown` 只读 `plain_text`——
  从这个 app 写过去的粗体在工作区里是粗体，在 app 里读回来是白字。这不是 bug，是本机阅读器一直以来的
  选择，测试把它钉住，免得日后被当成新的发现。
- **两面性再证明一次**：正文的那条 round-trip 测试把 `children` 交给**真的读侧**——`NotionBlock` +
  `notionBlocksToMarkdown` → `parseArticleMarkdown` → `sameArticleBlocks` 与原文一致（段落、两种标题、
  两种列表、代码、引用、图片）。fixture 只补 Notion 回答时才有的 `plain_text`/`href`（写入 shape 不能自己
  发明读侧字段——这条与上一片同一条规矩）。
- **仍未验证 / 仍未做**：`code` 的 `language` 是 Notion 的约 90 个值之一（connector 给的例子是
  `abap, abc, agda, arduino, ascii art, assembly`），**本 repo 没有那份清单**，所以这片把围栏标签**原样传出**；
  app 的默认标签是 `text`，它很可能不在那份词表里——发送那一片必须准备把这个 400 说成「哪一块、哪个标签」。
  同理，`children` 每次请求最多 100 个块也是分批的事，这片只产出完整数组。**没有新增任何写方法**，
  能力位仍是 `notionReadOnly`，界面上仍然没有任何一处暗示 app 会写。

**P2 的第九片已落地**（2026-12-14，写侧的账：这次写入带什么、缺什么、要请 Notion 做几次）。
第八片产出 `children`，这片**第一次把计划、正文、序列化三层合到一起**；仍然一个请求都不发。

- 落在 `domain/notion/notion_write_account.dart`：`NotionWriteAccount.from(content:, plan:, blocks:,
  body:, imageFileName:, intent:)`，给出一批 `NotionAccountItem`（written / blocked / degraded 三态）
  与一份 `NotionRequestPlan` 清单（properties 一次，正文每 ≤`AppLimits.notionBlockChildrenPerRequest`
  个块一次 append，按发送顺序）。配 `presentation/notion/write_account_words.dart` 说人话
  （26 个 ARB 键，两语目录同步，`test_check_localizations.py` 绿）。
- **域的账本不能引用 data：这道闸把我拦下了一次**（`scripts/tests/test_platform_configs.py` 的
  `test_presentation_and_domain_do_not_import_feature_data`）。第一版的 account 直接 import 了
  `data/notion/notion_write_blocks.dart` 与 `notion_write_payload.dart`——「合三层」听起来天经地义，
  而本地那 12 个 `tool/ci/` 闸全绿，是 CI 的这条架构测试把它判回去的。改法不是放宽闸，而是把**报告**
  搬到域里：`NotionBlocksWrite` / `NotionBlockLoss` / `NotionBlockLossKind` 移到
  `domain/notion/notion_write_outcome.dart`，data 那个 builder 反过来 import 它（允许的方向）。
  读侧早就这么分了——`domain/notion/notion_block.dart` 建模的就是 Notion 的 block JSON——因为
  「这个块是什么、还剩没剩 children」是决定，不是线缆格式。顺带把标签连句的分隔符从 payload 的私有常量
  移成域里的 `notionTextTagSeparator`：account 要按它数字数，而域不能为了一个常量去 import data。
- **计数跟着报告走，不再自己算**：`NotionBlocksWrite.lossCounts`（按种类合计）与
  `NotionBlocksWrite.richTextUnits`（读自己 payload 里的 `text.content`）都由报告自己提供。
  这两件事原先写在 account 里，等于把「怎么算丢失、怎么算字数」抄了第二份——搬完之后再抄就是第三个真相。
- **为什么「要几次请求」是这一片的核心而不是脚注**：工作区的配额是全工作区共享的（本文 P2 的读侧
  因此一直按约 3 req/s 自律）。200 个块分 2 次追加，与「一个块一次请求」的 200 次，是同一篇文章的两种
  写法——而**读者只能批准他被显示的那个数字**。所以 `canWrite` 直接读 `requests.isNotEmpty`：确认界面
  显示的成本与发送端要走的那份清单是同一个列表，两者不可能各说各话。写这片的过程中我自己先违反了这条
  （注释里写着「两个视图必须一致，测试会钉住」，而代码在无标题列时仍留着请求清单），是那句注释把它抓出来的。
- **断点只能是整批**：`remainingAfter(sent)` 给出剩下的请求，续送点永远是批边界而不是块号——Notion 的
  append 没有幂等键，重发半个批次就是作者页面里多出一批重复块。这条决定下一片（发送）只能按请求计数续，
  不能按块计数续，所以它先落在预览这一层，而不是等发送端来补。
- **`AppLimits.notionBlockChildrenPerRequest` = 100 是新键**，与既有的 `notionPageSize` 同数不同义：
  一个是列表回答多少行，一个是单次追加能吃多少块。合用一个常数的话，哪天其中一个动了，分批就悄悄错了
  ——这条写在键自己的 doc 里。数字来源仍是本轮读到的 Notion connector 工具 schema，**未**向真 API 核对。
- **`optionMissing` 在计划里拆成两个值**（`optionMissing` / `optionsNeverRead`）。第五片的 enum 注释原本
  写着「这两格对读者也是一个答案」——前半对（app 都是拒绝写），**后半错**：一个改标签能治，另一个要让 app
  把表重读一遍才能治，合成一句就把读者送去改一个从来没错的标签。这次是被确认界面的文案逼出来的，
  所以类型与措辞两处一起改，第五片那段注释同时改掉（本 ADR 0016 也补了一条：**同一种拒绝若有两种治法，
  就得有两种名字**）。
- **图片这一格不许含糊**：app 手上只有 URL 或只有本地文件，两种都**填不进 `files` 列**——今天没有上传通路。
  于是账上是一行 `imageNotWritable`：正文里带出去了图（degraded，`count` 是几张）与正文里也没图（blocked）
  是两句话；有本地文件时 blocked，detail 带那个文件名。**报价里不含 file_upload 请求**，因为那是一段
  没有代码能发的请求——把发不到的东西算成成本给读者看，比不报更坏。
- **正文的丢失按种类合计数**，不是每块一行：五处引用出处是**一件**要知道的事，不是五行。块号仍在
  `NotionBlocksWrite.losses` 里，界面上要指到那一段时取得到。
- **`notionFieldLabel` 补了 title/author/image/body 四个标签**：读侧那几屏从来不会报这四格（作者没有映射
  槽，标题靠 Notion 的标记而不是靠名字），所以第五片那句「没有设置框就不该编名字」当时没有代价；写侧的
  确认会报这四格，漏一个键就在中文界面上留一个 `author`。标签说的是文章里的字段，不是设置页上的控件——
  那句注释照此改了。
- **与序列化层对齐的那个数**：`propertyUnits` 是从 `NotionWriteContent` 算的，而测试拿**真的**
  `notionWriteProperties` 递归加和每个 `text.content` 去对；标签连成一句用的分隔符因此改成公开的
  `notionTextTagSeparator` —— 抄一份字面量就是把「显示的数」与「发出去的数」养成两个真相。
- **仍未做 / 仍未验证**：**这片也没有生产调用者**——`write_account_words.dart` 目前只被测试调用，确认界面
  是下一片（`NotionWriteAccount.asksToConfirm` 已经替它把「什么时候必须问」定死，免得界面自己放宽）。
  `NotionClient` 仍然只有读方法，能力位仍是 `notionReadOnly`，`blog_notion` 仍默认关闭，真工作区
  **一次也没有写过**，所以这一片所有关于成本的数字都是**按 API 文档算出来的**，不是量出来的。

**P2 的第十片已落地**（2026-12-14，真正发请求那一片 + 它的确认界面）。这片第一次让 app **具备**写
Notion 的能力；同时**没有任何一处界面打得开它**，能力位仍是 `notionReadOnly`，真工作区一次也没有被写过。

- **传输层只加两个动词**：`NotionClient.updatePageProperties({pageId, properties})` 走
  `PATCH /v1/pages/{id}`，`appendBlockChildren({blockId, children, afterBlockId})` 走
  `PATCH /v1/blocks/{id}/children`。三个决定钉在线缆上而不是留给调用者：body 里**只出现 `properties`**
  （多一个键 Notion 就 400）、100 块的上限**在发请求之前**用 `AppLimits` 切掉（不指望服务端替我们守规矩）、
  写请求**只重试 429**——`_isRetryable` 现在收 `writing:`，500 一律不重试，因为 append 没有幂等键，
  重试一个可能已经落地的批次就是在作者页面里多出一批重复块。`writing` 只换措辞不换错误码：403 在写的时候
  要说「这个共享可能是只读的」，但它仍然是 `permission`，别处的分支不该因为动词不同而分裂。
- **发送端走的就是第九片那份清单**：`NotionWriteRepositoryImpl` 只读 `account.requests`，续送点取
  `receipt.requestsSent`，永远停在批边界；收据里的列数与块数从清单自身推导，界面显示的数与走掉的数
  是同一个列表。一次请求失败用 record `(cause, failure)` 返回而不是抛异常——`finally` 会忘记一次请求，
  `return` 不会。
- **六个「一个请求都不发」的拒绝**：没有行、不是 update、无可写栏、没被确认、续送点不在清单里、清单要的
  正文块与手上带的对不上。写完界面后**这片自己抓到两处说谎**，都是先有代码再有界面才看得见的：
  1. 拒绝被画成「停在第 1 个请求，共 2 个」——可它一次都没有出发，屏幕上等于凭空造了一个可以怪的请求。
     现在 `cause == null` 就不画那一行，也不给「续送」按钮：能让它变得不一样的是编辑文章或改映射，不是再按一次。
  2. **`http.Request.body` 按 content type 的字符集编码**，而这个客户端故意不带 `charset`，于是默认
     latin-1，而 `latin1.encode('关于春天')` 直接抛异常。也就是说**任何中文标题都发不出去**，读侧一个带
     中文值的过滤器同样会炸。改成 `request.bodyBytes = utf8.encode(jsonEncode(body))`，与 `_decode` 那句
     「不管响应头怎么写都按 UTF-8 读」对称。这条是写传输测试时顺手断言请求体才暴露的：**前九片没有这条
     断言**，因为读侧从来不发 body——一个只被测过一半的客户端，另一半的错等了九片才被发现。
- **确认界面 `presentation/notion/notion_write_back_sheet.dart` 不带任何自己的数字**：press 之前的文案全部
  来自第九片的 `write_account_words.dart`，press 之后来自 `write_back_words.dart`（20 个新键 × 2 语）。
  停止之后**第一个按钮**由 `NotionWriteCause.requestWasDefinitelyRejected` 决定：确定被拒（401/403/404/400/429、
  以及本地拒绝）→「续送」是主按钮；没听见回答（5xx、断线、看不懂的应答）→「重读这一行」才是主按钮，
  续送降为次按钮，因为重发一个可能已经落地的批次就是让一段话出现两次。`PopScope(canPop: true)`：请求已经在
  线上，扣着人不让走是把界面当成事务。
- **装配**：`registerNotionModule` 注册了 `NotionWriteRepository`——同一个 client、同一个令牌，不该有第二个
  持有者。**注册不等于可用**：没有一条路由打开这片界面，`blog_notion` 的 `publish` 仍是 false，所以真机
  上今天仍然写不出任何东西。把界面接到文章页、以及把能力位翻过来，是下一片的事（而它必须先于任何
  「app 能写」的说法）。
- **这一片按要求只做只读核对**：本轮用 connector 读了真工作区（列名与类型、行数、正文块的形状），
  **没有创建或修改任何页面**。所以 100（单次 children）与 2000（单个 rich_text）两个数字仍然来自
  connector 的工具 schema 与 API 文档，**不是量出来的**。
- **测试里的错是自己写的断言，不是被代码抓住的**：这片新增三个文件（传输、发送端、界面），改代码之前先
  改了五条断言——拒绝的先后顺序（`not_update` 在 `needs_confirmation` 之前答）、失败后 `requestsSent`
  差一格、`stopped` 与 `refused` 用混、一个没有依据的 `bodyBytes.length > body.length`、以及
  `accountOf()` 默认没有日期所以那一栏根本不在清单里。写这片的过程又一次确认：**这片程序里最贵的错误
  一直是测试自己错**，因为绿的测试会让人以为代码被读过。
- **本地闸**：`tool/ci/` 那 12 个全绿（含 278 条 Python 断言，其中 `test_check_localizations.py` 是 ARB 契约）。
  **这个沙箱没有 Dart/Flutter SDK**：`flutter test`、goldens 与两端编译只能等 CI。
- **本地那个 wasm 版 `dart format` 不能顶替 `flutter analyze`，第一次推送就被证明了**：11 个文件报「无改动」，
  CI 的 format 作业仍然判出一处——`expect(a, [ … ], reason: …)` 这种「集合字面量当末位实参」的换行方式，
  wasm 版与真版的取向**相反**（真版把 `expect(` 拆成 `expect(client.calls, [` 并把 `reason` 挪到收拢行）。
  analyze 作业另外判出 7 条 info：五个新文件开头的 `///` 块缺 `library;`（dangling library doc comment，
  本 repo 已有 5 个文件用 `library;` 立着这个写法）、界面里 `if (rebrowse != null) rebrowse` 该写成
  `?rebrowse`（null-aware element）、以及测试里一个**局部函数**用了 `_` 前缀（`no_leading_underscores_for_local_identifiers`）。
  analyze 那条教训留着：**只要 analyzer 不在本地跑，「格式化已过」就只能说成「本地格式化器没有意见」——
  它是那台机器的一个方言，不是 Dart 的**（第一版改完的格式化结果，下一轮又被本地格式化器改了回去，
  同一个错在 CI 上犯了两次）。
- **`flutter test` 判红 14 例，其中 11 例是同一个界面 bug 的回声**：`_accountLines` 给同级的几个 `Text`
  用了**同一个 `ValueKey`**，`Element.updateChildren` 见到重复键就抛，整屏被换成错误部件——于是每个用例
  都报「找到 0 个部件」，看起来像十个错，其实是一个。**本地那 12 个闸对此全瞎**：`check_dart_symbols`
  只看名字在不在作用域里，看不见兄弟之间键是否重复。修法不是给每行造一个键，而是**键只留在唯一的那个部件上**
  （两个标题、成本行、进度行、四个按钮），正文行用文本本身找。这条写进下一轮的开工次序：**新 widget 里
  任何 `for (...)` 生成的兄弟都不许带 key**。
- **注册一个新类型会连着撞上 `app_modules_test.dart` 的三条断言**，第一次只想到第一条：表里少一行
  →「双向都要对」红；补上那一行之后 →「每个登记的类型都能从真模块解析出来」又红，因为那张表是在**根容器**
  上解析的，而这片注册在 Notion 作用域里（开作用域要凭据，那个测试不该凭空造一份）。给 `_Row` 加了
  `scopeOnly` 让 `resolveAll` 跳过，**并同时补一条正向断言**（`test/unit/di/notion_scope_test.dart`：
  开作用域后 writer 解析得到、是 factory、丢掉作用域就不再注册）——`scopeOnly` 一旦可以随手填，
  那张表就变成免检通道，而它今天的价值恰恰来自「每条都必须被某个容器解析成功」。
- **CI 的最终结果**：5 次推送，最后一次 **13/13 全绿**（4115 个用例、goldens、Android/iOS/macOS/Windows
  编译）。前四次分别红在：格式化 1 处、analyzer 7 条、测试 14 例、测试 2 例。**这片没有任何一处是
  「本地跑过所以应该没问题」——上面四条错全是 CI 判出来的**，所以 P2 的下一轮别把本地闸的绿当成代码的绿。
- **ARB 的一个坑（本轮第一次犯）**：往 `app_zh.arb` 插入文案的脚本喂进去的是**英文**字符串，文件仍然是
  合法 JSON、键集与占位符仍然全对、`test_check_localizations.py` 仍然绿——只有打开文件读的人才看得见
  「中文界面里躺着一句英文」。修完之后这次加了一条 widget 断言顶住它：中文 locale 下渲染出的每一个 `Text`
  都必须含汉字。**一句关于本地化的闸只查键与占位符，就等于没查内容**。

**P2 的第十一片已落地**（2026-12-14，把写回接进真实文章页）。这片的目标不是再加一层能力，而是让第十片那个界面**有一个入口**：一个读者真的能按到的按钮，以及它按下去之后必须先答完的那三个问题——哪一行、这是谁的副本、约定还成立吗。

- **页面 ID 只有三个来源，而三个来源都不是 slug**。`presentation/notion/notion_write_back_flow.dart` 里：  ①文章自带 `source == notion` → `blog.id` 就是页面 ID（读侧 `NotionArticleMapper` 用 page 对象的 `id` 建 `Blog`，  这里是原样取用，不推导、不重编码）；②文章是本机副本 → 页面 ID 只准来自 `ArticleProvenance.origin.id`，  而为了拿到它，`ArticleProvenanceStore` 补了**反查**方法 `copyRecordOfLocalArticle(localArticleId)`  （原来的 `copyRecordOf` 是「这一页我复制过吗」，写回要问的是「这一行是从哪一页来的」——  前者需要一个调用方手里没有的页面 ID）；③其他一切 → 直接拒。  判定用的是**文章的来源**而不是 id 的形状：no-wave 的 slug 与 Notion 的页面 ID 都是任意字符串，  一个恰好长得像 uuid 的 slug 是最危险的那一个，`ArticleRef.serverId` 也不是页面 ID。  测试里钉的就是这一条：拿一个真 uuid 形状的 no-wave slug 走 `prepare()`，答案仍是 `originNotNotion`。
- **副本不许盲覆盖，靠的是已经存着的那两个时间戳**。`ArticleProvenance.originUpdatedAt` 是复制那一刻页面自己的  `last_edited_time`；入口再 `GET /v1/pages/{id}` 读一次现在的值，两者一比就是「你复制之后这一页又被人改过」  ——这条判断有数据依据，而不是许愿。它翻进 `NotionWriteAsk.asksToConfirm`，于是确认按钮必须被人按第二次。  同一个请求还带回 `parent.data_source_id`：页面已经挪到别的表时，手上的列名就是另一张表的，  Notion 会拒——而且可能是**送掉第一个请求之后**才拒，所以这一次读值得花。读不到页面/表 → `remoteUnreadable`，  一个请求都不发。
- **`NotionWriteAsk` 是那份约定的对象形态**，不是再算一遍账：它装着第九片的 content/plan/account，  加上页面 ID、表 ID、副本记录、本机 revision、远端时间戳，以及 `readerConfirmed`/`alreadySent`。  界面唯一被允许做的修改是 `confirmed(sent:)`——**复制**出一份新约定而不是就地改动，  这样「屏幕上那些数」与「发送端走的那串」在任何时刻都是同一个列表。  `stillAgreesAboutThisPage` 一次比三样（origin、namespace、localArticleId）再比 revision：  两个工作区共用一个 API origin，少比任何一样都会把另一张表的副本当成自己的（ADR 0013）。
- **发送端不重写第二遍**。`NotionArticleWriterImpl` 把第十片的 `NotionWriteRepository` 包起来，  只补两件事：发送前的目标拒绝（没页面、没表、页面已挪走、清单为空——这四种**一次都不碰 ledger**，测试直接断言  `ledger.calls` 为空），以及把一次性回答摊成**事件流**（每个 `onProgress` 变成一个 `NotionWriteBackProgress`，  终止事件带收据）。第十片那六个机器码回读成本片的拒绝种类，认不出的码**不编一句自信的文案**，  原样带着 sender 自己的句子交给界面（`ledgerRefused`）。
- **界面因此改了构造函数**：不再收 `pageId/content/plan/account/blocks` 五件套，只收一份 `NotionWriteAsk`  与一个 `NotionArticleWriter`。五件套的界面可以显示一个价、送出另一个价；一份约定不行。  新增第五个阶段 `refused`（什么都没发出去时**只有「离开」可按**：重复按只会得到同一次拒绝，  重读则读到的是这个 app 从未碰过的一行），以及三行 caveat：正文这次不动、没有拿回改动时间所以无从比较、  复制之后页面被改过。另加「先改这份稿子」——它是报价还没被同意之前唯一还能改变价格的入口，  只在存在本机行时才出现。ARB 两个语言各加 18 个键。
- **能力位 `writeBackToSource`**：`notionReadOnly` 翻成 true，no-wave 与 `unrestricted` 仍是 false  （后者的契约是「和 capability 出现之前一样」，开新位会把它塞给半成品启动，包括结构 goldens）。  阅读栏那个按钮只是**第一道**闸：来源、副本记录、表格列名、读者的确认都还有否决权，各自有各自的句子。
- **这一片没有把正文写回去，这是边界而不是遗漏**：算正文块清单要用 `notionBlockChildren`，它在 data 层，  而账目必须由**同一份映射**算出来（屏幕显示的数与发送端走的数不许是两个来源）。  presentation 去 import data 是能跑通的，但那正好拆掉「映射可审」这条规矩。  所以下一片的正确形状是在 data 层建一份约定、由 domain 端口递给界面。  本机副本的写回入口（`prepareCopy`）已经写好并测过，缺的是把它接到本地编辑器那条路由上。
- **这一片把按钮真的接上了**：能力位一翻，读者在 Notion 文章页就能按到它，所以**第一次真写的门槛已经不存在**——
  拦住它的只剩确认界面（没按第二次就一个请求都不发）、只写栏不写正文、以及发送前那两次预读。
  上一片那句「先手工对真工作区跑一次再接界面」被本片**越过了**，越过的理由只有「本轮任务要求接进真实页面」；
  这条越界写在这里，而不是写成已完成的前提。
- **本轮没有碰真工作区**：一次写也没有，一次读也没有（上一轮那些只读核对是本片设计的依据，不是本片的验证）。`GET /v1/pages/{id}` 与 `readPropertyColumns` 这两次预检  **没有在真表上跑过**，`parent` 里 `database_id` 那条备用读法同样只有测试里的假应答。

**P2 的第十一片返工（2026-12-14，三处安全性修正）**：#475 的 CI 12 绿 1 红（红的是 macos 编译作业**跑到 45 分钟上限被砍**，不是代码判错），评审同时指出三处会让写回说谎的地方，都改了。

- **异常路径的收据以前是硬写零**。`NotionArticleWriterImpl` 捕获 ledger 抛出的异常时，自己 `new` 了一个 `requestsSent: 0, columnsWritten: 0, blocksAppended: 0` 的终止事件——可是 ledger 在被砍之前**已经通过 `onProgress` 确认过请求落地了**。结果是屏幕上写着「什么都没送出去」，而那一行其实已经改了三个栏，而下面的「续送」按钮会把那三个栏再送一次。现在发送端把**最后一个真实确认过的 progress 收据**存下来，异常终止事件从它推导（`requestsSent`／列数／块数照抄，`stoppedOn` 取清单里**在飞的那一个** `requests[sent]`，越界则为 null），一次都没落地时才回零。测试补三条：先落一批再抛（断言 `requestsSent: 1, columnsWritten: 3`、`isComplete` false、`stoppedOn` 是第二个请求）、落地前就抛（仍为 0，且指向第一个请求）、以及**从这份收据续送时 `alreadySent` 必须等于已落地数**（清单里已经落地的请求不许再发一次；「发了但不重发」这件事本身是第十片发送端的断言，在 `notion_write_repository_impl_test.dart`）。
- **`LocalArticle.updatedAt` 不是创作日期**，这片以前把它当创作日期用。查了模型（字段**连注释都没有**）、`app_database.dart` 的 `local_articles` 表（`updated_at INTEGER NOT NULL`，就是个写入时间戳）、以及**每一个**写这行的地方：编辑器每次保存 `updatedAt: now`、复制那一刻 `updatedAt: now`、导入 codec `now.toUtc()`。它是「本机什么时候动过这行」，与作者何时无关。于是：`prepareCopy` 不再传 `date`；`prepare` 也不再走 `NotionWriteContent.fromBlog`（那个构造把 `Blog.updatedAt` 塞进日期槽，而读侧的 `updatedAt` 是**日期栏的值或页面的 `last_edited_time`**，mapper 在前者缺失时自动取后者，而 `Blog` 不带任何一句「这次取的是哪个」——把编辑时间写回发布日期，就是替作者发明一个他从未填过的日期）。日期栏确实存在且可写时，`NotionWriteAsk.dateColumnSkipped` 为 true，界面多一行明说「日期栏保持不变，这个应用没有创作日期，只有本机保存时间」；表里根本没有日期栏时这行不出现（不许描述一个读者找不到的问题）。**（这句话在 v26 之后就不成立了，见下面第十五片：应用有了 `authoredAt`，界面那句改口成「这一篇没有记下的
创作日期」，而有日期时那一栏是被写的。）**模型字段补了 doc，把这条结论留在**下一个想用的人必经的地方**，而不是只留在 PR 里。
- **parent 校验以前是「没 contradicted 就算过」**。`_parentTableOf` 对缺失、形状不认识、`type` 是 `workspace`/`block_id` 的父级一律返回 null，而调用方写的条件是 `if (remoteParentId != null && != tableId)`——**沉默被当成了同意**，页面属于哪张表都不知道，就带着另一张表的列名去打 `PATCH /v1/pages/{id}`。现在：只有解析出 `type == 'data_source_id'` 或（本 app 读侧支持的旧式）`type == 'database_id'` 且 id 非空，才算**确认**；其余全部拒绝，新增一个拒绝种类 `parentUnknown`（与 `pageInAnotherTable` 分开，因为读者的下一步不同：一个是「这一页搬走了」，一个是「工作区没说这一页在哪」）。规则同时落在两处：入口在建约定之前就拒（`NotionWriteBackBlocked`），发送端在碰 ledger 之前再拒一次（`NotionWriteAsk.parentConfirmed` 进了 `canWrite`，`_refusalOf` 先查 unknown 再查 disagrees）——**界面收到一份没有确认过 parent 的约定时，一个请求都不许发**。测试覆盖 data_source_id 通过、database_id 通过、workspace/block_id/未知 type/有 type 无 id/id 全空白/整个 parent 缺失六种形状全部拒绝。
- **一片一次也没写正文，界面也这么写**：`dateColumnSkipped` 之外，`notionWriteCaveatBodyUntouched`（「正文保持 Notion 上的样子，这次只改上面列出的栏位」）在 `!ask.hasBlockChanges` 时总会出现，而这片建出来的约定永远不带 blocks——所以那句话是**恒真**的界面文案，不是可选的安慰。（下一片让正文能走之后，这句从恒真降级为三种情况之一，见第十二片。）

**P2 的第十二片已落地**（2026-12-15，副本的正文写回 + 编辑器入口 + 带上 #478 的依赖）。这片**没有**新建一条正文通路，而是把已经铺好的那条**接上**——这一点本身就是本片的第一个纠正。

- **上一片的说法有一处是错的**：#475 的正文说「block 映射器留给下一片」「发送端从不填 blocks」。核对之后：`NotionWriteAsk.blocks` 一直是 `List<ArticleBlock>`（应用自己的正文模型，不是 Notion 的 JSON），`NotionArticleWriterImpl` 一直是把它连同 `webBaseUrl` 交给 ledger 的，而 `notion_write_repository_impl.dart` 早就调 `notionBlockChildren` 映射、按 `AppLimits.notionBlockChildrenPerRequest` 分块、发 `PATCH /v1/blocks/{id}/children`。**缺的只有一件事**：入口建约定时没把正文解析成 blocks。于是一片「新做正文写回」会变成把同一套映射写第二遍——正是 ADR 0016 拦的事。这条写在这里，因为「上一片说还差 X」是下一片读代码之前的地图，地图错了人就照着画第二条路。
- **正文只在页面本来没有正文时才写**。Notion 的 children 接口是**追加**，本应用还没有删块的能力，所以往一篇已有正文的页面上写等于把文章放两遍，而读者唯一的出路是去 Notion 里一块一块手删。`prepareCopy` 因此多发一次 `GET /v1/blocks/{pageId}/children`，三种结果三种说法，界面上**不合并成一句**：`pageHasBody`（页面已有 N 个正文块，正文不动，栏位照写）、`unknown`（读不到，正文不动——「看不见」不等于「没有」）、null（空页，正文照写）。第一页为空但 `has_more` 为真时**算 1**，因为那是 Notion 说「还有我没给你看的」，保守的那一侧才不会重复。三种情况都令 `asksToConfirm` 为真：读者本来要批准的是「正文也走」，实际发生的是「正文不走」，这个落差必须他同意。
- **降级由账户报，不由界面数**。`NotionWriteAccount.from(body: notionBlockChildren(...))` 已经把 `headingLevelClamped`／`attributionNotWritten`／`imageAltNotWritten`／`imageUrlNotAbsolute` 四类按种类数好放进 `items`（`write_account_words.dart` 早就有这四句文案），本片只补了一条**空正文不许产生正文请求**的断言：屏幕上的请求数是读者批准的那个数，一个「追加 0 块」的幽灵请求就让它对不上。
- **入口从阅读页挪到本地编辑器**。阅读页那个按钮对着的是**工作区那一行**（`prepare(blog)`），而编辑正文的是本地编辑器（`prepareCopy(article)`）：只有这一屏手里有作者刚刚改过的那一行。`LocalEditorPage.writeBack` 是一个**返回 thunk 的 thunk**——`serviceLocator` 在页面建立时没有 Notion 作用域就返回 null，null 就没有按钮（ADR 0003：一个只会失败的邀请比沉默更坏）。按下去的顺序是**先落盘、再回读、再建约定**：交给写回的是 repository 里那一行，不是输入框里当前那串字符；落盘失败就地停下并给一条 snackbar，而不是把上一版当成最新版送出去。`_writeBackBusy` 挡住连按，`NoWaveButton` 在忙碌时 `onPressed: null`——**这一条是本来就有的**（`_send()` 开头已有 `_inFlight` 守卫），本片核对后没有再叠第二层。
- **顺带带上 #478**（dependabot 的 `sqlite3` 3.9.2 → 3.9.3）。#478 没被合（那是它的分支），它的改动在本分支上被完整验证，因为 `pubspec.yaml` 那句注释写的是「这条 bump 的评审场是 Android/iOS 作业」，而那两个作业只在这里跑。`docs/local-development.md` 与 `docs/troubleshooting.md` 的下限文案同批改到 `^3.9.3`——`check_doc_claims.sh` 会**因为版本 prose 落后而红**（这次是它第一次在我自己手里变红：改了约束没改文档），修法与它给的例子一致。

**仍未验证的**：一次真工作区写也没有（上一轮 owner 要的是只读核对，本轮也没有再动那个决定）；`children` 那一次预检的形状只来自 connector schema 与文档；本沙箱没有 Dart/Flutter，所以 `analyze`／`flutter test`／`format`／结构金样**只能由 CI 出示**。

**这片被 CI 判回来的五处（三轮才绿，全部记录）**：本地 12 道形状 gate 与 314 项 python 自测**一次都没红**，五条都是到了 CI 才现形——这正是「形状 gate 不能替代 analyzer 与测试」的现场证据。

- **第一轮（analyze 56 秒红，2 error + 1 info）**：① `_LocalEditorView` 没有 `repository` 字段——我把 `widget.repository` 写进了视图，而 store 只在页面上（补一个显式字段传下去，不去容器里查，因为这个视图的既有规则是「什么都不从容器读」）；② `loaded.fold<LocalArticle?>((failure) {…})` 的左支被推成 `dynamic`，传给 `localizedFailure(l10n, Failure)` 就是 `argument_type_not_assignable`；③ `openNotionWriteBackForCopy` 把 `await prepareCopy(...)` 写在实参列表里，`context` 跨了 async 间隙（`use_build_context_synchronously`）。①同时解释为什么金样与四个平台的编译作业一起红：它们都编译 `app_router.dart`。
- **第二轮（`flutter test` 红 2 项，两条都是实现与我自己的说明相反）**：④ 说明写的是「没有 Notion 作用域就**没有按钮**」，代码写的是「按钮在、但是灰的」——ADR 0003 要的是不出现，纯本机构建里一个永久灰着的控件比沉默更坏，改成整个条目从 `actions` 里省掉；⑤ 期望 `blockCount == 3` 是错的：账户数的是 `notionBlockChildren` 产出的 **Notion 孩子**（一条两目的列表是两个 `bulleted_list_item`），屏幕上的块数与编辑器的块数**本来不同单位**。改法是断言对着同一个映射器取值（`account.blocksSent == notionBlockChildren(blocks: ask.blocks).children.length`），形状断言改为按类型找——真正要钉的失败模式（正文被拍平成段落）仍然会红，而无关重排不会误报。
- **本轮新增的、CI 抓不到的洞（写下来而不是盖过去）**：本地编辑器 app bar 多了一个图标按钮，而 `test/support/structural_golden_screens.dart` 里**没有任何一屏渲染本地编辑器**，所以这个新按钮**没有金样覆盖**，`docs/visual-acceptance.md` 的「最后核对」因此**没有 bump**——那行章的意思是「视觉契约与代码对过」，而本片没有对过它。补覆盖的前提是先决定该屏要不要进契约。
- **绿的是哪一轮**：#481 头 `34e202ed`，17 项 pass、2 项 skip（owner 签名键，条件跳过）。`sqlite3 3.9.3` 的求解由 Android 三条作业 + iOS + Windows/macOS 编译作业共同判定，全部通过——这就是 `pubspec.yaml` 那句注释要的评审场。

**P2 的第十三片已落地**（2026-12-06，新建一行：`NotionWriteIntent.create` 从「明确不做」变成一条走得通的写）。前十一、十二片每一处都写着「这片只发 update」，那片留的正是这一片。

- **两个动词的差别只在****第一次请求是什么**，之后的清单、分块、续送、收据全共用一条 `_run`。改行是 `PATCH /v1/pages/{id}`，建行是 `POST /v1/pages`（`parent: {type: data_source_id, ...}`），**行的编号是回答带回来的**，所以 `target` 从参数变成变量：建行之后的正文块追加到那个新编号上，而不是追加到调用方手里那个空串。之所以抽成一个 `_run({pageId, createsRow, dataSourceId, ...})` 而不是抄两条循环——续送怎么计数、progress 何时发、停在半路时收据长什么样，这三条规矩各写两遍就是两个会慢慢走样的真相。
- **新建没有续送这一说，这是这条路径唯一不能被按第二次的地方**。`createArticle` 的参数表里**故意没有** `alreadySent`：Notion 没有幂等键，第二次 `POST` 就是表里第二行。于是「半路停下」在新建这里分成两种截然不同的结局——POST 自己没成（什么都没发生，可以重来）与 POST 成了但正文没写完（**行已经在了**）。前者照旧给「把剩下的 N 次送出去」，后者**不给那个按钮**，并单独有一种拒绝 `createdRowUnnamed`：Notion 说建好了却没给编号时，这个 app 连「哪一行」都答不出，只能叫读者去表里找、且不许再按。
- **编号必须活着离开这条流**：`NotionWriteReceipt.createdPageId`（进 `==`/`hashCode`/`toString`），发送端在 ledger 抛异常时构造的那份兜底收据也带上它。理由与第十一片返工那一条相同——一次失败的报告如果丢掉已经落地的事实，读者就会把已经落地的东西再送一遍。
- **出处由「屏幕与发送端之间那层」记，而不是由屏幕记**。`_ProvenanceRecordingWriter` 包住 `NotionArticleWriter`，第一次看见带编号的事件就把 `ArticleProvenance` 写下去（`origin = ArticleRef.notion(新编号)`、`originNamespace = notion:<表>`、`localArticleId`/`localRevision` 取自那份约定），**在终止事件之前**、也在读者可能已经把底部抽屉关掉的时候。屏幕的 `onFinished` 是接不住这一条的：本应用的正文写是「关掉了流照样跑完」，而**没有记录的行下一次按就是第二行**——这条比「界面少说一句话」严重得多，所以记不下来时走 `AppLogger.error` 而不是静默。`originUpdatedAt` 是**回读那一页拿回来的**，不是设备此刻的钟：那个字段日后是刷新要比的数，就地编一个等于替 Notion 说话。
- **标题列从「诊断」升成「硬要求」，而且这里踩到一个看不见的坑**。改行时表里没有标题列只是少一栏可写；建行时它是那一行的**名字**——`POST` 照样成功，回来的是表里一条「Untitled」，而这个 app 只能按自己写过的栏位去找文章。第一版只查 `account.titleColumn`，看着是对的，**其实漏了一半**：`NotionWriteContent.carries('title')` 是**恒真**的（标题是那个「每张表都收得下」的槽位），所以**空标题照样进计划**，一路走到 `notion_write_payload.dart` 的 `_valueFor` 才 `throw ArgumentError`——而抛异常在发送端等于「停在第 0 个请求，原因 `unexpectedAnswer`」，一句把「这篇没标题」说成「Notion 答得不明白」的谎。于是判定改成 `NotionWriteAsk.canNameNewRow`（表有标题列**且**这篇有标题），三处一起夹：入口在建约定之后就拒（`createNeedsTitle`）、发送端在碰 ledger 之前再拒一次、ledger 在真的开始发包之前还有 `notion.create.no_title`。ARB 那句也因此改成同时点名两个原因：**「这张表没标出标题列，或是这篇稿子没有标题」**——只写前一种的文案会让读者去改列映射，而该改的是稿子。
- **而 `flutter test` 红的那两条，红的是我对自己代码的想象，不是代码错了**。① 我新写的 ledger 断言期望「表没有标题列 → `notion.create.no_title`」，实际拿到 `notion.write.nothing_asked`：在它前面还有一层，而我把第十片自己写下的规矩忘了——`NotionWriteAccount.from` 在表没有标题列时**一条请求都不建**（它自己的注释：标题列「both names a row and identifies one」），于是 `canWrite` 就是 false，ledger 用的是那个平常的回答。新建因此**继承**这条规矩而不是另立一条更松的，这是对的；错的是我的断言描述了「我以为的形状」。改成两条：一条钉「没标题列的表连清单都没有」，一条钉 `notion.create.no_title` 真正对应的那一种——表**有**标题列、而 map 把标题槽指到别的列（清单建得出来、properties 里偏偏没有那一栏，POST 会建出一条没有名字的索引）。② 另一条是第十片写下的旧断言：create 意图的码从 `notion.write.not_update` 换成了 `notion.write.wants_create`，**改了代码没改测试**。两条合起来还是那句老教训：**测试要写代码实际做的事**；而这一次仍是 CI 而不是本地的形状 gate 出示的。
- **两个动词互相拒绝**：`notion.create.wrong_intent`（拿一份 update 的约定去新建）、`notion.write.wants_create`（拿一份新建的约定去改行）。后者**新起一个码**而不是复用 `notion.write.not_update`——回读成 `pageUnknown` 会让界面告诉读者「没说是哪一页」，可他从来没关心过哪一页；这是路由错了，句子就得说路由错了。`NotionWriteAsk.isCreate` 读 `account.intent`，不另设第二个旗标：那份约定是读者批准的东西，批准完了被换成另一种写，比少一个字段糟糕。
- **入口按稿子自己的记录挑写法**：`prepareSaved(article)` 有记录 → `prepareCopy`（改行），没有 → `prepareCreate`（建行）。`openNotionWriteBackForCopy` 因此**改名**为 `openNotionWriteBackForLocalArticle`，并且**不留别名**：没有调用方读它，而一个承诺着界面已经不再给的答案的名字正是那种活得比理由长的别名。`localEditorWriteBackTooltip` 两个语言同批改字——原来那句「把这份副本写回它在 Notion 的那一行」从一个按钮按下去**可能新建一行**的那一刻起就是假的。
- **建约定时新建不去读页**：`_assemble(creating: true)` 跳过 `readPage('')`（那只会拿回一个 400，然后界面报「写回之前读不到那一页」——一句关于从未存在的那一页的谎），父表那两次拒绝也不适用（`_refusalOf(createsRow: true)` 绕开 `parentUnknown`/`pageInAnotherTable`：那一行的归属正是这次请求要产出的东西）。
- **界面少两句假话、多两句真话**：`notionWriteBackCaveatLines(creating: true)` 不再说「这一页没有带回改动时间」「复制之后页面被改过」——没有一页可说；换成「这不是改动一行，而是在表里新建一行」与「新建的那一行用你的标题作名字，之后这个应用认得它」。标题与按钮同批改：`notionWriteTitle`/`notionWriteConfirmLabel` 按 `account.intent` 分支——**「把这篇写回那一行」这个标题在一个正在新建行的界面上，就是这片自己在拒绝的那种假话**，而标题是读者一定会读的那一行，按钮是他按下同意的那一句。ARB 两个语言各加 8 个键，另改 `localEditorWriteBackTooltip` 一句（原来那句「把这份副本写回它在 Notion 的那一行」从这一刻起是假的）。
- **顺手挖出来的一条假账，没有修，写在这里**：`NotionWriteAsk.stillAgreesAboutThisPage` 与 `NotionWriteBackRefusal.copyMoved` 从第十一片起**在 `lib/` 里一个调用方都没有**（只有本文件那五条测试在读它）。第十一片的说明写的是「这一条由拿着设备存储的那一方检查」，而实际上拿着 `LocalArticleRepository` 的是本地编辑器，`NotionWriteBackFlow` 没有它，抽屉里也没有第二次读。为什么这次不顺手补：那条判断要的是**按下发送那一刻**那一行的 revision，而 `record.localRevision`（复制那一刻）与 `article.revision`（现在）本来就不该相等——编辑器每存一次就 +1，直接比会把所有合法的写回都拒掉。要补就得把一次 `repository.get` 放进发送路径，那是下一片的形状，不是这一片能顺手带的。后果说清楚：**抽屉开着的时候作者又改了稿子，那一次发送送的是报价时那一份**——屏幕上写的请求数是那份的，落进表里的也是那份的，两者一致，但作者刚打的那几个字没进去，而他以为进去了。（**第十四片补上了**：入口注入一个 `currentArticle` 读函数，发送前按报价里那个 revision 现读一次比一遍；比不过就拒，界面上给一条「重新按这一份算」的出路。见下。）
- **本片没有做的事**：**没有对真工作区发过一次写，也没有发过一次读**（全部断言来自假 client 与 `_FakeClient`）；封面图的 `file_upload` 通路、OAuth、把正文写进**已有正文**的页面（第十二片那条「只在页面本来没正文时才写」原样保留）都还在后面；从阅读器那一屏（`prepare(blog)`）依旧**不能**新建——那条路手里没有本机行，新建出来的行在设备上无处可记，正是要避免的那种「写了但说不出写了什么」。
- **本轮我自己写错的地方（都改了，写下来而不是盖过去）**：① 第一版发送端里我留了一段 `if (false) { landed = null; }` 的占位来「保住原来那个闭包」——那是为了让 diff 好看而写代码，改完是两个动词共用一个 `onProgress` 函数；② 三处补丁脚本在 assert 之前就改了内存里的字符串，锚点没对上的那半段根本没落盘（枚举值进去了、getter 没进），我靠 grep 而不是靠 traceback 才发现，之后每处 `assert` 都先全部验完再写；③ `_flow` 里 `POST /v1/pages` 的分支必须排在 `/v1/pages/` 之前，否则新建会掉到 data_source 那个回答上——** fixture 的错长得像代码的错**是这一片最容易误诊的一处；④ `pump(creating: true)` 我一开始往 `NotionWriteAsk` 里塞了一个并不存在的 `creating:` 参数；⑤ 屏幕那句「已新建这一行：<id>」我先放进了 `lines` 里，而 `lines` 渲染出的每个 `Text` 共用 `ValueKey('notion-write-progress')`——同一层两个同键兄弟正是这个界面不再重建的原因，改成自己带键的控件；⑥「行已建好就不给续送」那条测试我漏传 `onRebrowse`，那样它会**因为错误的原因变绿**（重读按钮根本没渲染），补上之后断言才是在说它要说的事。
- **端到端补了一条**：`_flow(realLedger: true)` 让入口与发送端共用**同一个** NotionClient，于是「先 `POST /v1/pages`，再把正文 `PATCH` 到回答里那个编号上，且绝不顺手 `PATCH /v1/pages/{id}`」这一串是真 ledger + 真 transport 跑出来的。为什么值得多写一条：本文件其余断言都用记账 ledger，`POST` 的请求形状只有 ledger 自己的单元测看过，而这片最要紧的事实恰好是**编号从回答里回来**。
- **本地闸门的全貌没变，但这次多一条要记**：12 道形状 gate（含 `check_dart_symbols`／`check_dart_imports`／`check_dart_package_types`）与 `tool/ci` 278 + `scripts/tests` 36 项自测全绿；本沙箱没有 Dart/Flutter，**`flutter analyze`／`flutter test`／结构金样仍然只能由 CI 出示**。而这次连 **`dart format` 也只能由 CI 出示**：手头那份 JS 版 dart_style 对 `expect(x, [字面量], reason: …)` 这个形状给的是「每个实参各一行」，CI 的 SDK 给的是「列表字面量贴着函数名展开」，两边都坚持己见；而 `format / changed-Dart-format` 只检查**改动过的文件**，于是 `notion_write_repository_impl_test.dart` 里一段第十片写下的旧代码，第十二片是绿的、第十三片只因为同一个文件被改了就被判红。结论钉在这里：**「本地格式化干净」不是格式合同的证据，CI 那套 dart_style 才是**；这片之后新写的断言都避开那个形状（`expect(` 的实参里不放裸列表字面量）。

**P2 的第十四片已落地**（2026-12-06，把第十三片那条写回路径改成能出事的路径）。这片不新增任何能力，做的是**已合并的那条写路径在出事时会不会说谎**：owner 复核报了三个风险，三个都在代码里，三个都成立。

- **P0：一次说不清的新建，被当成「没建」**。`createPage` 原先对「HTTP 2xx 而回答读不出页编号」抛异常，而 ledger 把「请求没被接受」当作**已证明**的事实送进 `definitelyRejected()`——于是抽屉的停止态给出一个主操作按钮「接着送」，而「接着送」在新建这里就是**再 POST 一次**：作者的表里多一份、两份、三份，取决于他按几次。这片把通道改成 `createPage → Future<String?>`：**null 不是错误，是「Notion 接了这一步、但说不出那一行叫什么」**（抛异常会把三种真不同的情况折成「失败」这一个桶，而只有第三种允许说没建）。`NotionWriteReceipt.createAsked` 把「这一份收据属于一次新建」带到屏幕上——**发送端已经丢弃 ask 与 intent，编号是唯一还能认出动词的东西**；`createOutcomeFor(creating:)` 把收据变成四值枚举（`notApplicable` / `confirmedSuccess` / `confirmedFailure` / `outcomeUnknown`）：只有 `confirmedFailure` 允许再问一次，而发送端对「2xx 而回答里没有编号」这一支交出的正是 `unexpectedAnswer`——它在 `requestWasDefinitelyRejected` 上读 false，所以落在 `outcomeUnknown` 那一侧。而「这一行已存在，别再建」是**跨会话**的判断，`mayAskCreateAgain` 在 `confirmedSuccess` 时永远为 false，收据上的编号才是那份凭据。屏幕上 `notion-write-resume` 在 `outcomeUnknown` 且无人担保时**不渲染**，只留重读那一行 + 一条「先去看表」；恢复的唯一入口是人：`notion-write-create-absent` 那个勾选框把 `unknown` 变成 `definitelyRejected`，措辞是**作者签的字**而不是 App 的发现（`_send` 里还有一道同样的守卫，因为按钮会被折叠、会被未来的改版绕过）。
- **`_ask` 是 getter，不是快照**：屏幕上那份约定是 `widget.ask`，除非作者刚按下「重新算一次」覆盖了它。第一版把它存成 `late NotionWriteAsk _ask = widget.ask`，于是同一个 widget slot 被换进一份新约定时（重新打开，以及本仓库自己那条「三种省略、三句话」的用例在一屏里连泵三次）屏幕还在引用**上一份**稿子——被自家那条老测试判红。补 `didUpdateWidget`：换了约定就作废这次尝试留下的全部事实（收据、失败、「我去看过表」、重算标记），否则那些句子说的是另一次写回。
- **守卫住在 flow 里，不住在抽屉里**。`NotionWriteBackFlow` 构造参数仍叫 `writer`，但它存进 `_sender`、**发布的 `flow.writer` 是一个包过的 sender**：`notion.write.receipt_create_uncertain` 与 `notion.write.ledger_refused(row_awaits_adoption)` 对**任何**调用方都成立。上一片这些判断写在 `_open` 里，于是「入口只暴露受保护的 sender」这条不变量是这片才真正成立的——测试也一律从 `flow.writer` 走。
- **P1：远端成了、设备没记下**。第十三片只把 provenance 挂在 `Done` 上，而 `Stopped` 的收据里可能已经带着 `createdPageId`（PATCH 失败），那条路径上一个 `record` 都不写。现在：收据**第一次**提到编号就去记（进度事件、终端事件都算，按编号去重），不再等整篇写完；至于「记」与正文那一次 PATCH 谁先落地，这段代码**不保证也不声称**——事件流是异步投递的，ledger 交出进度收据后立刻发下一个请求。真正的硬保证只在两次本地写之间（清单在前、记录在后），所以就算崩在「清单写了、记录没写」那一格里，下一次`prepareSaved` 也有东西可认；`NotionProvenanceFate`（`recorded`/`lost`/`conflicting`）是终端事件上的第四个事实——**record 抛了不能报成一次干净的成功**；provenance 写不进去时，页编号进 `NotionSourceSettings` 的待认清单（app_preferences 的 JSON 表，**上限 20、时间新的在前**，坏 JSON 读成空而不是抛），下一次 `prepareSaved` 认出它 → 把那次动词从「新建」改成「改这一行」，于是那行既不会被重复创建也不会永远没人认领。
- **暂存先写、记录后写，这个顺序是有测试的**。`writePendingCreatedRow` 在 `record` **之前**；`_FakeSettings.onPendingWrite` 与 `_FakeProvenance.onRecord` 两个观察者把顺序钉成 `expect(order, ['pending', 'record'])`。反过来的话，进程正好落在两次 await 之间就是「Notion 有行、设备一无所知」——那才是重复发布的入口。**钉的是本地两次写的先后**，与正文那一次 PATCH 谁先落地无关（事件流异步投递，代码不保证也不声称）。CI 第一次跑这条端到端时给出的真实顺序就是 `POST /v1/pages` → `PATCH children` → `GET /v1/pages/{id}`（取时间戳）→ 记账：正文先走了，账后记。那句被写进测试注释的「先记账、再送正文」因此是假的，断言已改成只钉「记之前真读了那一页」。
- **P1：报价过期**。`prepareSaved`/`prepareCreate` 把 `article.revision` 带进 `NotionWriteAsk.localRevision`，`stalenessOf(ask)` 在**按下发送那一刻**现读本机行：revision 变了 → `articleChanged`；那一行被作者删了 → `copyMoved`；**这台设备的库读不出这一行** → 新起的 `deviceUnreadable`——它与 `remoteUnreadable` 必须是两个值，因为前者那句文案会把作者支去查网络，而坏的是本机 SQLite（`_currentArticleOf` 因此不再把 `Either.left` 折成 `null`：`right(null)` 是「没有这一行」，`left` 是「说不出」，两件事）（`_guarded` 在 ledger 之前跑，所以一次请求都没花出去，「只拒不改」是断言在 `ledger.calls` 为空上）。`stillAgreesAboutThisPage` 顺手改成**任一侧 revision 缺失即 fail closed**——原来它跳过比较，而「应用说不出这是哪一版」正是最该拦的时候。拒绝之后屏幕不是死路：`notion-write-requote` 按当前那一稿重算一份约定（**只**在 `articleChanged`/`copyMoved` 两种拒绝上出现：`deviceUnreadable` 重算一次只会再抛一次，多一个按钮就是多一句假话），报价上面插一句「那份报价对应的是更旧的已保存版本，所以什么都没发出去」，`_ask` 从 `final` 变成 state（所有读取走 `_ask`，漏一处就是屏幕显示新的、发出去旧的）。
- **429 假定已落地（第十三片那条「未修」的债）**：一次 429 的退避重试若最终失败，第十三片会把它报成「Notion 明确没接这一步」，于是续送会**重发那一栏**；现在按第十三片自己定下的规矩处理——**说不清就当可能已经落地**（`outcomeUnknown`），要人先看表。这条是这片最该由真机核对的一条，因为**本地只有假 client 会说谎说 429**。
- **ARB 各加 10 个键**（en/zh 同批，`test_check_localizations.py` 绿）；`write_back_words.dart` 的 switch 是穷举的，所以两条新拒绝**编译期就要求**有句子。


**P2 的第十五片已落地**（2026-12-22，作者的那一天真的进日期栏）。触发点是 P5-3：`local_articles.authored_at`
从 schema v26 起是一个**真字段**，于是第十一至十四片把日期栏钉死为「永不写」的那个前提——「这个应用没有
创作日期，只有本机保存时间」——不再成立。这一片的四件事：

- **屏幕与载荷说的是两件事**：`NotionWriteAsk.dateColumnSkipped` 的**文档一直写对了**（「the column exists
  and would have accepted a value, **but the app is holding no authored date**」），代码只实现了前半个条件
  （列在不在）。所以有日期的那一篇照样被宣布成「日期栏保持不变」，而载荷正在写它——**注释与代码各说各话
  时，绿测试什么都拦不住**：此前的用例只喂 `dateSkipped: true/false` 这个 flag，从来没问过 flow 算得对不对。
  算法补上第三个条件（`!content.carries('date')`），并加五条 flow 用例（有日期/没日期/表里没这列/新建/
  以及**真正发出去的那段 PATCH 里有没有 `"Date":{"date":{"start":…}}`**——前三条问的是计划，只有最后这条
  看得见线上）。
- **`NotionWriteContent.fromBlog` 删掉**（唯一的调用者是一个测试）。`Blog` 只有 `updatedAt` 一个时间字段，
  而它的含义取决于读侧当天找到的是日期栏还是页面的编辑章，文章本身不带「这次取的是哪个」的注脚——
  那条构造**恒把编辑章写进发布日期**。留一个坏选项比少一个方便更贵，所以不是加注释警告，是把路拆掉。
  拆完加一条**结构闸门**（`notion_write_plan_test.dart`）：扫 `lib/features/blog` 下全部源码的 `date:` 实参，
  出现 `updatedAt` 或 `DateTime.now` 即红；同一条测试同时钉住「两个构造点确实递的是 `article.authoredAt`」——
  少了后半句，扫描会因为「什么都不再写日期」而假绿（`dartFilesUnder` 的目录若被改名也会假绿，所以先断言非空）。
- **一天不是一个时刻，而且不能跟着设备时区走**：`_dayOf` 原先取**本地字段**，而 `authoredAt` 读出来是 UTC 瞬间
  （`SqliteLocalArticleStore._readTime` 用 `isUtc: true`），front matter 的 `date: 2024-03-01` 也是 UTC 零点——
  同一行在 UTC+8 与 UTC-5 的设备上会被写成相邻两天。改成先 `toUtc()` 再取字段。两条既有 payload 用例的
  fixture 于是从 `DateTime(...)` 换成 `DateTime.utc(...)`（**原写法在 UTC runner 上什么也没测**），
  另加一条 `23:59Z` 与次日 `00:01Z` 的边界用例钉住「它们必须分属两天」。
- **导入推断出的日期照写**，这是决定而不是遗漏：Markdown 界面在作者按下之前已经把「有几篇的日期取自文件属性」
  单独计过数（P5-2），所以那一天是作者**看过并接受过**的，不是发送这一刻现造的。设备时钟仍然一个都不许进
  （上面那条闸门守的就是这条线）。
- **ARB 只改文案，不改键名**（`notionWriteCaveatDateSkipped`；不动键就不必重新生成 Dart）：旧句「这个应用
  没有这篇稿子的创作日期」现在是不真的，新句说的是**这一篇**没有记下的创作日期——主语从应用换成了文章，
  作者才因此有机会去补。
- **屏幕的 fixture 收成一个来源**：`accountOf`/`pump` 原来在「账」「ask.content」「ask.plan」三处各写一份
  字面量，而那三处不一致正是这片要修的缺陷形状，所以换成 `contentOf(authoredAt:)` 一份。两条用例分别钉
  「写了日期就不许再说保持不变」与「没日期时说出那句 omission、且清单里**不**出现发布日期」。

- **从 Notion 抄来的那一篇，抄过来的那一刻仍然没有日期**，这是刻意的、也是本片的边界：`NotionMappedArticle`
  只有 `Blog.updatedAt` 一个时间字段，读侧在它身上**折进了**日期栏的值（日期栏空时退到页面的
  `last_edited_time`），所以抄过去的那一刻应用说不出「日期栏当时填的是哪一天」。于是这类副本写回时走的正是
  「这一篇没有记下的创作日期」那一句——那一栏**保持工作区里原有的值**，不是一次覆盖。要把这条闭合，缺的是
  读侧多带一个「日期栏自己的值」，那是下一片的事（它同时会把 P3 的 `Copy` 补成真正保字段的一次抄）。

**仍未验证**：真工作区里那一栏落地后显示成什么（本沙箱没有可用凭据，全部是 MockClient 的回答），以及
「作者手填日期的入口」这件事还是没有 UI——所以那句「这一篇没有记下的创作日期」目前只能靠 front matter 或
Markdown 导入补上，编辑器里改不了（见 §五 P5-2 未含项）。

**P2 剩下的**：把正文写进**已经有正文**的那一页（要先有删块或替换块的能力，否则就是第十二片那条重复）、封面图的 `file_upload` 通路（账上那格 `imageNotWritable` 等的就是它）、OAuth 授权流程。DI 装配、切换目标泛化与设置页已随第一片
落地。**表结构这一半已经三次用只读 connector 核对真实工作区**（12-06、12-13 两次是列名与类型，
12-13 又一次拿到的是原始回答，含选择列的选项；三次都不含内容行）：
正是那一次核对暴露了上面那个 checkbox。App 自己拿 token 跑一遍真工作区仍然**未验证**——
没有可用凭据，界面那几格照旧写「未验证」。

**P3 跨源流转（2–3 个 PR）**——第一片已落地：**Notion → 本机库** 的 `Copy`（见
[ADR 0014](adr/0014-copying-across-sources-into-the-device-library.md)）。`article_provenance`（schema 25）
记「哪一行是从哪个 namespace 的哪篇文章抄来的」，`local_articles` 仍是唯一的正文；能力位
`copyToLocalLibrary` 决定阅读器顶栏给不给这个入口（`content_source.dart`），界面里没有按源分支的句子。
幂等由两个唯一约束做：一行最多一个来源（主键），一篇文章在这台设备上最多一个副本（唯一索引）——
**重复操作不产生副本**、第二次点要么不写、要么刷新、要么拒绝，都在这两个约束与 `revision` 比较上判定。

> **这一片把 `Copy` 的定义改窄了，得说明白。** 本页原来那句「幂等键、目标失败不动原始文章、成功后记
> 目标远程 id」是照 **`Copy` → no-wave** 写的，而那需要 §三 B.11 先定形态。实际落地的第一片
> **不碰 no-wave**，因此一条都不套用：目标是本机 SQLite，所以没有「远端 id」可记（记的是本机行 id），
> 没有网络写会失败（原始文章因此根本没有被弄坏的路径），冲突也不发生在「两份服务器版本」之间，而是发生在
> **读者的编辑**与**来源的新文本**之间——答案是拒绝覆盖，不是重试（ADR 0005 的最小冲突形状）。
> 服务端半边仍按 §三 B.11 关着；`Publish`（副本发回后端）与 `Sync` 都还没开。

**P4 DOCX：写侧已落地（2026-12-06），读侧没有** — ADR 0015。这一片按「能自证的那一半先做」切开：

- *写*：整库一个 `.docx`。`domain/local_docx_package.dart` 手写 OPC 容器（本地头 + 中央目录 +
  EOCD + CRC-32，deflate 来自 `dart:io`，`pubspec.yaml` 未增依赖），
  `domain/local_docx_document.dart` 用**渲染时同一套 Markdown 语法**映射到 WordprocessingML，
  样式在 `styles.xml` 里逐个定义（未定义的 `w:pStyle` 在非 Word 阅读器里会掉回正文形状）；
  `LocalExportFile.contents` 从 `String` 改为 `Uint8List`，落盘 `writeAsBytes`。
  映射按 Word 的方式而不是「看起来像」的方式写：九级编号各有各的记号（`%1.`…`%9.`，
  项目符号走 Word 自己的三级循环并写明字体），表头行加粗且带 `<w:tblHeader/>`，
  `|:---:|` 的列对齐落成该格段落的 `<w:jc>` —— 细节见 `docs/local-library-export.md`。
- *损失清单*：三类按**类别**汇总（`mediaDropped` 不取图、`formatFlattened` 无对应结构、
  `metadataDropped` 目录/标签），在写盘与分享之前显示给作者，沿用 ADR 0008 的 `ConversionNote` 形状。
- *包的守卫分两层*（2026-12-06 补齐第二层）：容器是不是合法 ZIP 由 `local_docx_test.dart` 的独立
  回读器判定，部件之间能不能互相找到由 `test/support/opc_contract.dart` 判定（内容类型覆盖每个部件、
  根关系恰好指向一个文档、`r:id` 都有声明、Target 解析得到、外部链接写了 `TargetMode`）。
  六条规则对着 Word 存的包与 14 个 pandoc 包核过，两处会误报真包的判断（`..` 弹出部件目录、
  External 的相对 Target）留在测试里。仍然**没有**桌面 Word 可验，所以这一层只自证契约，不自证排版。
- *读*：**明确拒绝**，理由按内容判定（`looksLikeLocalDocx`）而不是按扩展名，界面说「这是 Word
  文件，还读不回来」。那一半的前提已经落地（12-12）：归档策略已从 `notion_zip.dart` 泛化成
  `lib/core/archive/`，写侧与读侧共用同一份格式数字，`looksLikeLocalDocx` 也因此改成先读中央目录、
  读不动才退回开头 8 KiB 的粗判。**下一片仍然不是解析**：没有 WordprocessingML 的子集定义就不许解析
  （静默改写比拒绝更坏），而子集定义要等 §三 C.16 的真实样本。
- *仍未验证*：真实 Word/LibreOffice 的排版保真（§三 C.16）。

**功能完成度的参考数（2026-12-15）**：owner 问「按现在的仓库，一件事能做到什么程度」。下面这张表**不是进度条**，分母是 §三 里那 17 条编号线（原始需求的 23 条验收在上面被重分成 17 条，所以任何拿 23 当分母的数都是编的），每条给一个判断加一句能当场核对的判据。

| §三 编号 | 判断 | 判据（可以在仓库里查的那一件事） |
| --- | --- | --- |
| 1 本地数据 + 三源 | 要绕一步 | 离线可编辑、重启仍在、迁移与备份恢复都有测试；「对三源并存也成立」靠 `test/integration/multi_source_matrix_test.dart` 那几组，命名空间泛化后未再逐条补 |
| 2 Local 读侧 | 能用 | 列表/搜索/标签/删除前确认/编辑恢复都在 `lib/features/local_library/presentation/`，有 widget 测试 |
| 3 备份导出/导入 | 能用（只认自己的备份） | 导出四种形状（backup/markdown/text/docx + 损失说明）；导入有 `LocalArticleImportPlan`（新增/覆盖/未变 + 校验和状态）与确认面，`local_library_page.dart:229` 真的在用它。**只认本仓库写出的备份**：选到 Word 文件按内容拒绝，别人的 `.md`/vault 还没有读者（那是 P5-2） |
| 4 能力声明按能力渲染 | 能用 | `ContentSourceCapabilities.writeBackToSource` 本片又多一个按它隐藏的入口（本地编辑器的写回按钮）；仍缺源自己的入口点能力位 |
| 5 `ArticleRef` 身份 | 能用 | `{source, id}` 三层都能命名；缓存/阅读历史带来源并在装载时筛掉别源 |
| 6 认证隔离可测部分 | 能用 | 启动/登出/切换/离线四组真 SQLite；**真机与真服务端仍未验**（这条的判据本来就只到「可测部分」） |
| 7 回归网 | 能用 | 上面那份矩阵 + K 场景 + 消息作用域守卫 |
| 8 运行时切换 | 能用 | ADR 0012 已定并落地：编译期白名单内切、切前落盘、会话自带 origin |
| 9 有名字的 `local` 构建 | 还没有 | `scripts/` 仍拒绝空 origin，离线只存在于开发者的 `flutter run` |
| 10 Notion 写入 | 要绕一步 | 副本改栏位 + 空页正文已闭环（入口→账户→确认→分批发送→续送）；**页面已有正文时正文写不进去**（只能手改），新建一行还没做 |
| 11 `Copy / Publish / Sync` | 要绕一步 | `Copy` 完整可用；`Publish` 未开；`Sync` 按 §三 B.11 关着 |
| 12 冲突策略 | 要绕一步 | 拒绝写 + 两份文本都留下（ADR 0005 最小形状）；「让用户选」那一步没有界面 |
| 13 Notion OAuth | 还没有 | 需要 Notion 侧注册，仓库里只有 token 读取的一条通路 |
| 14 动态读 schema | 能用 | `readPropertyColumns` + `planNotionArticleWrite`，且**三次只读 connector 核对过真实工作区**（12-06、12-13 两次） |
| 15 签名 URL / 限流真实表现 | 还没有 | 代码里有节流与上限，但没有一次真工作区的观测；本片连一次真读也没有 |
| 16 DOCX | 要绕一步 | 写侧能用且自证（容器 + OPC 契约），读侧**明确拒绝**；排版保真在仓库内无从判定 |
| 17 真机无障碍 | 还没有 | 无真机（#365） |

数一下：**能用 8 条，要绕一步 7 条，还没有 4 条**（8+7+4=17）。折算时把「要绕一步」记 0.5，这条线的完成度是 **(8 + 7×0.5) / 17 ≈ 0.68**。这个数只说明一件事：**剩下的 4 条全部卡在仓库外面**（外部凭据、真机、owner 的决定），继续在仓库里加功能会先把分子推向 15/17，而推不动那 4 条——所以下一片值不值得开，取决于 owner 能不能给 §三 C 那五项里的任何一项（OAuth 注册、DOCX 样本、真机），而不是取决于还能写多少代码。

**P5 入口与来源观感（第一片 CI 全绿：13 项，见下）** — owner 2026-12-06 的四条决定：首屏**不弹**选择、
顶部常驻一行「当前来源」并可点开换源、第一批导入只做 Markdown 多选、发布日期**加真字段**并允许写回
Notion 的日期栏。这片只做前三条里的第一条与第二条，schema 那片排在导入之前（理由见下）。

- **一行说的是「在哪里」，不是「通不通」**：`FeedSourceLine`（`lib/features/blog/presentation/source/`）
  渲染 `ContentSourceStatus`，即活动源的 kind 名 + 它自己的 namespace。可达性一个字都不写——那是
  `content_source_status.dart:24-31` 与 ADR 0007 定下的规矩，`test/unit/core/content_source_l10n_test.dart`
  与 `test/widget/feed_source_line_test.dart` 各钉一条（把所有渲染出的文本扫一遍，出现
  connected/offline/reachable 即红）。失败面（`blog_page.dart` 的 `BlogListFailure` 与
  `feedCachedEmpty`）**原样不动**：出路是那行本身，不是新增一个中断式对话框。
- **换源面是 sheet 而不是路由**：`showModalBottomSheet` 与本仓库每个「选一个东西」同形
  （export/import/write-back/copy），加路由要多改两个 router、返回栈与金样。行是
  `registry.sources` 里 `isRemote` 的那些——「有 origin」就是「可以被指向」的判据，
  所以不需要新能力位，也不需要 `if (isNotion)`（ADR 0003）。
- **本机那一行是导航，不是换源**：`ContentSourceRegistry.localSource` 的能力是 `none`，
  本机库不是一条可激活的阅读来源（`switchTo(local)` 只会答「什么都没变」）。所以那一行
  `Navigator.pop` 之后 `push(RoutePaths.localLibrary)`，测试直接钉 `switcher` 一次也没被调用。
- **换源结果由下一棵树来说**：换源会丢弃提问界面所在的来源作用域，sheet 活不到报告答案的时候。
  沿用 ADR 0012 的安排：`lastSourceSwitchOutcome`（`source_switch_service.dart` 模块级）接住结果，
  `SourceSwitchNotice`（挂在 `MaterialApp.router` 的 builder 上，与 `BackendSwitchNotice` 并排）
  在新树里说一次并吃掉它。被拒的换源不许改动那一行的文字，测试钉住了这一点。
- **顺带去掉一处重复**：`notion_source_page.dart` 里那份 `_switchOutcomeText` 抽成
  `localizedSourceSwitchOutcome`（`lib/core/l10n/content_source_l10n.dart`），设置页与首页那个
  换源面因此不可能各自漂走一句。四个句子沿用已有的 `notionSourceSwitch*` 键——它们写的都是
  「这次切换」而不是 Notion，另建一套同义键就是本仓库一路在删的那种重复。
- **这片明确没有做的**：`localOnly` 构建仍然**不能**指向 Notion——`lib/di/source_switch.dart` 的
  `_openNotionFor` 在没有 no-wave 条目时抛 `source.unavailable`（远端那棵树是从 backend 的 shell 建起来的）。
  owner 理想里「NoWave 连不上就把它当 Notion 客户端」要的是先解掉这条前提，那是一条新的 ADR，
  不是一片 UI；**origin 在而服务挂**那一种故障走的是上面这条路，已经能用。
- **CI 判回来的（`ff0a10a6` → `35e562a9` → 基线 `8eccf4be`，13 项全绿）**：本片在无 Dart SDK 的沙箱里
  写成，那 15 条用例第一次真跑时红的是 **4 条，全在我写的断言里，没有一条是产品代码**。四条同一类错法：
  **行住在 sheet 里面，不在页面上**——三个 `testWidgets` 直接去 tap `feed-source-target-notion` /
  `feed-source-local-library`，可那张 sheet 从没被打开过；第四条断言 `find.text("a Notion workspace")`，
  而**非当前那一行**的标签是 `feedSourceSheetSwitchTo(name)`（「改读：Notion 工作区」），只有当前那行才印裸名字。
  同一个测试的另外三条断言本来就是对的——**代码的形状是对的，我把它记成了另一种**。修法是补一个
  `openSheet(tester)`，让「先打开 sheet」在这个文件里只有一种写法。`analyze` 与 `format` 一次过。
  第十四片那条教训在这里第三次成立：**「我以为界长这样」不是证据**。
- **基线由机器录的那一条顺带证明了两件事**（`goldens / update` 把 `feed.structure.txt` 重录成一个
  commit 推回本分支，我没有手写它）：那行在语义树里是**一个可聚焦控件**（`actions=tap+focus`），整句话
  就是它的 label——无障碍读到的是「正在读谁 + 点这里能换」；且金样夹具走的是 `deviceOnly` 那一支，
  录出来的 label 是 `"Reading this device only"`，**里面没有任何可达性用词**——「不写已连接」这件事
  现在连基线都在替我们看着。
- **下一片的顺序**：schema v26 的 `authored_at` 必须**先于** Markdown 导入落地。
  `LocalArticleCodec.decodeMarkdown` 把不认识的 front matter 键记成 `ConversionNoteCode.unknownKey`，
  而 `local_library_export_sheet.dart` 把那两种 note 的句子留成 `null`（「等那个读者落地时编译器会问」）——
  先导 Markdown，一次 Obsidian 导入就会把 `date:` **静静丢掉并且不道歉**。

> 顺手修掉三处文档自己说谎的地方（都是本片核对时撞上的，不是推测）：本页两处把 schema 版本写成
> 23（代码是 25，`app_database.dart:105`；`docs/sqlite-storage.md` 已记到 v7..v25），以及完成度表
> 第 3 行说「导入的撞库策略与冲突 UI 没有」——`LocalArticleImportPlan` 与
> `showLocalLibraryImportSheet` 已经在 `local_library_page.dart:229` 被真实使用。
> `check_doc_freshness.py` 与 `check_doc_claims.sh` 都没报这几条，那正是 #440/#441/#445 要收的形态。

**P5 第二、三片（作者日期 + Markdown 批量导入，两片在同一 PR 里按 commit 顺序落）** —
owner 2026-12-17 把 P5-2 悬着的两件事一次点定：**「同内容更新算一次，用内容摘要派生稳定 id」**、
**「标签默认值是本地化『其他』」**。顺序仍按第一片的结论：`schemaVersion` 26 的 `authored_at` **先落**，
Markdown 导入**后落**——否则一次 Obsidian 导入会把 `date:` 记成 `unknownKey` 静静丢掉。

- **身份是文件的内容，不是文件的名字**：`markdownImportId(text)` = `LocalArticleIds.fromDigest`
  套在 `canonicalMarkdownText` 的结果上（FNV-1a 64 + 字节长度，钉在公开向量上，16+4 位十六进制）。
  这一条同时兑现三件事，每件都在 `test/unit/local_library/markdown_import_test.dart` 里各有一条：
  同一批文件再按一次得到 `unchanged` 而不是两份库；换个路径 / 改个文件名不产生第二篇；
  只是重存（mtime 变了、字没变）也不产生第二篇。**代价同样写死**：内容改过就是另一篇，
  旧的那篇**留着不删**——这是拒绝把文件名当身份的必然结果，sheet 在作者按确认之前就把这句话印出来
  （`localMarkdownImportEditedNote`），因为写完就没有可撤回的时刻了。
- **Markdown 导入不可能替换任何一行**：id 摘要的是文本，而 `localArticleContentEquals` 比的字段
  （title/body/summary/tags/folder）全部来自同一段文本，所以同 id 必然同意图——`update` 这一支
  在 Markdown 计划里**不可达**。仍然留着 `collisions` 并**拒绝该行**而不是覆盖：等哪天有人往
  等式一边加字段而另一边没加（或真的撞了摘要），诚实的失败是「这行没写」，不是「覆盖了一篇作者
  没打算动的文章」。测试直接断言 plan 里一条 update 都没有。
- **作者日期有三态，且只有前两种能写进 Notion**：`LocalArticle.authoredAt` 的来源由
  `LocalArticleMarkdownDecode.authoredDateSource` 说出（`frontMatter` / `fileMetadata` / `none`），
  **在 codec 里判定**，因为「front matter 写的日期恰好等于文件修改时间」这种文件是真的存在的，
  屏后再拿两个时间比对一定会归错类。`now` 永远不是候选值。读键的次序是 `authored_at`（本应用自己写的，
  所以导出的 `.md` 能原样回来）→ `date`（Obsidian 模板与多数静态站的写法）→ `published` → `created`；
  读不出时刻的日期不猜、不换算，报 `dateIgnored` 并留空。
- **备份格式 2→3 是一个陷阱，不是走个过场**：校验和是对「文章数组的规范形式」取的，若直接在
  `_articleToJson` 里无条件加一个键，**用户磁盘上已有的 v2 文件会在新版本里算不出自己的校验和**，
  于是被判成「被编辑或截断」——把一个完整的旧文件指控成损坏。所以规范形式按文件自己的版本取形状
  （`canonicalBackupArticles(articles, version: 2)` 里没有 `authoredAt`），v2 文件照旧验得过、
  并且其文章如实落到「没有日期」；反向（老版本读到 v3）走的是 `newerVersion` 那句「由更新的版本写的」，
  不是「文件坏了」。两条都有测试。
- **额度按本仓库的规矩只有一个归宿**（`app_limits.dart`，#425）：`markdownImportMaxFiles` 200、
  `markdownImportMaxFileBytes` 2 MiB、`markdownImportMaxTotalBytes` 16 MiB（备份额度的另一半，
  因为备份是本应用整份写出的一个文件，批量是从任何地方来的任何文件）。批量上限**先算 size 再读**，
  所以超了的时候**本应用**一分钱内存没花（Android 例外：那里的插件已经替我们把字节读出来了，
  见下面「平台侧的日期来源」一条，这条限制在那里管的是解码与留存，不是传输）；单文件超限是
  **点名跳过**，不让一个 40 MB 的 `.md` 毁掉另外 89 篇。
  顺序因此是「文件数 → size → 单文件上限 → 汇总上限 → 才读」：**汇总只对读得到的那些文件求和**。
  第一版先把全部 size 加完再剔单文件，于是一个 30 MB 的导出会让九十篇小笔记一起被拒——
  拒的是一批本来几百 KB 就能导完的选择，而这一片自己的 sheet 承诺的正是「坏文件点名、其余照进」。
- **顺手还掉两笔注释里挂着的债**：`ConversionNoteCode.titleInferred` / `unknownKey` 的文案原本是
  `null`，挂着「等那个读者落地时编译器会问」——读者就是这一片，所以 `localLibraryExportNote`
  改名 `localArticleConversionNote` 并返回非空 `String`，`local_export_copy_test.dart` 里那条
  **「在没有读者之前必须没有文案」**的用例改成它承诺过的反面。BOM 以前会把 front matter 的第一行
  `---` 吃成正文，现在 `canonicalMarkdownText` 一起剥掉（它同时是身份函数的输入，所以留着 BOM
  会让同一篇文章变成两行）。- **身份与内容是同一个形式**（独立评审 2026-12-17 指出，CI 全绿也挡不住）：id 摘要的是 `trimRight` 之后的文本，
  而第一版 `decodeMarkdownFile` 把**未**裁剪的文本存进 `body`——于是「只是多了一个结尾空行」的文件
  会撞上自己：同一个 id、不同的正文，`localArticleContentEquals` 说不相等，plan 报 **collision**，
  作者看到的是「你这篇没改过的笔记和自己冲突了」，而且在删掉那行之前无法再导入。修法不是把比较放松，
  而是**只允许一个规范形式**：`canonicalMarkdownText`（剥 BOM、CRLF→LF、裁掉文件末尾的空白）既是 id 的输入，
  也是解码时 `body` 的形状；`localArticleContentEquals` 继续逐字段精确比较。文件末尾的两个空格不是硬换行
  （后面没有东西可断），而行内的两个空格仍然是内容——所以硬换行的改动照样同时改 id 与 body，仍然是新的一篇。
  代价写在测试里：`body` 从此不以换行结尾，所以 `encodeMarkdown` 改成 `writeln(article.body)`——
  否则导出的 .md 就是「没有结尾换行的文件」，git 与 vim 会警告，而任何 vault 编辑器一保存就自己补上
  那个换行（补上之后 id 不变，因为过的还是同一份 canonical 形式）。导出→导入的往返用例现在同时钉住
  「文件以换行结尾」与「读回的正文与导出时逐字相同」。
  两侧的用例都断言到 **plan 与真实写库**：unit 里看 `alreadyHere/collisions/entries`，widget 里看
  SQLite 的行数、`id`、`body` 与 **`revision` 没动**；另有一条正例钉住「行内硬换行 = 第二篇，且旧的那篇还在」。
  只比 id 的用例看不到这个缺陷，所以它当时是绿的。

- **这一片不含的**：Notion 日期栏的**写回**（`dateColumnSkipped` 的放宽 —— **已随 P2 第十五片落地**，
  2026-12-22：它要动刚合进去的第十四片，所以按预告单独走了一轮 CI）；编辑器里手工改作者日期的入口（没有 UI，所以现在只能靠文件或 front matter
  带进来）；目录递归与 docx 读（理由见 §六）；底部导航不动。
- **平台侧的日期来源：读到了源码，没读到设备**。`XFile.lastModified()` 的语义以前只是「未验证」，
  现在按 `pubspec.lock` 钉住的版本去 flutter/packages 的对应 tag 把实现读了一遍，结论是明确的：
  * `cross_file@0.3.5+5` 的 IO `XFile.lastModified()`——构造时给了 `lastModified` 就用它，否则
    `File(path).lastModified()`（**stat 磁盘上的那个 path**，路径不存在就抛）；
  * `file_selector_android@0.5.2+11` 的 `openFiles()` 用 `XFile.fromData(file.bytes, …)` 造结果，
    **不传 `lastModified`**，而且它把整个文件的字节**已经读进内存**才交给 Dart——所以本片的
    「先算 size 再读」保护的是**本应用**是否解码与留存，保护不了 Android 上那次平台自己的读取
    （这句之前写得过头了，改在这儿）；
  * `file_selector_ios@0.5.3+7` 用 `XFile(path)`，path 是插件产生的位置——**stat 到的是副本的时刻**，
    不是作者那篇笔记的原始 mtime；
  * 桌面实现（macOS/windows/linux）返回的是作者选中的真实路径，那里的 mtime 才是它声称的东西。
  也就是说：**「日期取自文件自身」在移动端不能按字面理解**。代码里的应对是三件事，都不是「相信它」：
  `_modifiedSafe` 把任何失败吞成 null（不是重试）；`decodeMarkdownFile` **丢掉晚于本次导入时刻的
  文件时钟**（一个未来的 mtime 只能是偏斜或复制残留，绝不可能是作者写下的日期）；
  `authoredDateSource == fileMetadata` 的篇数在 sheet 上单独计数，作者因此看得见有几篇的日期
  是应用从文件推断的、而不是从他写的东西读来的。
  **仍未验证**：真机上这两条平台路径各自会给出什么值（Android 的 path 是否可 stat、iOS 副本的
  mtime 与实际选择的先后）。这需要一次真机跑，本片不假装 CI 编译通过等于验证过语义。


## 五、明确不做 / 不在本程序里

- 不伪造真实 Notion/OAuth 集成结果；凡未跑真机的格子在文档与本表中都写成未验证。
- 不把 `if (isNotion)` 塞进 UI（见 ADR-0003）。
- 不把 Notion token 或任何 integration secret 写进代码、`env.json`、`--dart-define`、
  测试固件或 CI 日志。
- 不把双向实时同步包装成已完成：读侧是 N+1 请求（每个 block 层一次，单次上限 100 个）
  外加分钟级限流，任何「持续同步」都得先回答配额与增量策略（旧评估 §1.2、§1.3）。
- 不为了绿色 CI 关测试、降 lint、删旧功能；B1 那类改动**不得**顺手放松既有断言。
- 不假设所有源的字段一致：映射缺就写「未映射」，不用 title 兜底造一个 slug。

## 六、需要 owner 提供的东西（缺了就只能做到 Mock 层）
> P5 的两项 owner 决定已在 2026-12-17 点定并落地：**批量导入的幂等口径**（同内容算一次，
> id 由内容摘要派生，文件名与修改时间都不是身份）与**没写标签的文件的默认标签**（本地化的
> 「其他」，即 `LocalizedTag` 里那个存库值，不是字面 `else`）。还欠一项没答：**改过内容的文件
> 重导入时，旧的那篇要不要留下**——本片按「留下」实现（因为身份就是内容，删旧的那篇就等于
> 承认还有一条跨编辑的身份线，而那条线只有文件名能画），如果 owner 要的是「替换」，
> 那需要一个新的字段（前一篇的 id），不是改改摘要能得到的。


| 项 | 用途 | 备注 |
| --- | --- | --- |
| Notion integration 的 OAuth client id + redirect URI（**不要给 secret 明文**，走你自己的密钥管理） | P2 授权链路 | 需要能配进 CI 的 secret 或本地 `--dart-define` 之外的运行时输入 |
| 目标 Database 的属性名与类型清单 + 一篇样本页面的 blocks JSON（脱敏） | property 映射与转换器固定样本 | 旧评估 §7 Q4。**属性清单这一半已有**（12-06）：一个真实工作区的表结构已用只读 connector 读到并核过（列名与类型，无内容），P2 第三片照它改；**样本页面的 blocks JSON 仍未答**——blocks→Markdown 那一层因此仍只有本地 fixture |
| 形态决定（§三 B 的 8–12 五条） | 决定 P0-3、P2、P3 的形状 | P0-1/P0-2/P0-4 与 P0-3 的代码半边已按「最保守」读法落地；B.9 只剩「要不要一个 `local` 产物」这一问；P2 仍等 8–12 全定，P3 只有不碰后端的那半边（Notion → 本机库的 `Copy`）落地，服务端半边仍等 B.11 |
| DOCX 3–5 份真实样本（Word / LibreOffice / Google Docs 各打开与导出一遍） | P4 | 写侧的子集已按 ADR 0015 定下，但没有样本就**无法判断它是否与真实的读端对齐**；读侧的解析子集同样要靠这些样本来定，否则只是自说自话 |
| 一份**真实** Notion 导出 ZIP（带图片与分片包的那种） | P4 的归档读取半边 | 12-12 泛化后的读取器只用两类东西验证过：本仓库的 fixture，与 11 个第三方真实包（pandoc 生成的 `.docx`、python-docx 的模板、一个用不可寻址输出写出的 data-descriptor 包）；**没有跑过真实 Notion 导出**。两处行为变化要靠它确认：条目 CRC-32 现在会被校验（旧读取器完全不看），以及一个读不了的条目不再否决整包。同一天补包结构契约时，同一读取器又完整读过 15 个第三方包
（Word 存下的 1 个 + pandoc 写的 14 个），逐个部件解压成功且判定自洽，仍不含真实 Notion 导出 |
