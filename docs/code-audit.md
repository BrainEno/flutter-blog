# 代码健壮性与分层审查（2026-10）

> 状态：active ｜ 类别：snapshot ｜ 最后核对：2026-11-19 @ f4d9ccf

## 范围与结论

本次基于 main 的 `8d87d05` 和本分支变更审查了认证/会话、文章缓存与删除、
草稿、导出、依赖注入和本地构建路径；并非逐行安全审计或生产后端验证。
项目已有 entity/use case/repository 分层与测试，但**尚不完全符合 Clean Architecture**。
未合并的 [#66](https://github.com/BrainEno/flutter-blog/pull/66) 不在 main，
不能将其 outbox 当作当前功能；本轮审查未改数据库 schema 或清除数据。
#23 当前已关闭，但草稿 PR #66 的相关验收仍有未完成项。

> 2026-11 更新：普通本地草稿按后端和账号隔离，并保留无法归属的旧草稿；
> 这是独立于 #66 outbox 的修复。旧版应用降级、设备数据提取及服务器授权仍有
> 各自的限制，见 [旧草稿说明](unclaimed-drafts.md)。
>
> 2026-11-04 更新（#107）：Isar 依赖及其一次性导入器已彻底删除（见
> [SQLite 存储](sqlite-storage.md)），`lib/core` 不再依赖 feature 或 Flutter UI
> 类型；死代码清理删除了无调用方的 `ApiConnectionChecker.servesPrivateOrigin`、
> `AppLogger.connectivityOffline`、`DiagnosticsBuffer.recordOffline`、未使用的
> `markdownImageAlt` 文案与 data 层兼容导出。本文其余条目仍然有效，但「旧 Isar
> 导入」相关的正面评价不再适用。
>
> 2026-11-04 更新（#107 第三步）：会话时序从 `NowaveSessionManager` 拆成独立单元
> ——`SessionGeneration`（账号 fence）、`SerialQueue`（持久化排序）、
> `KeyedSingleFlight`（每会话一次刷新）、`decideSessionExpiry`（纯决策表），
> 各自带时序/映射测试；`docs/session-lifecycle.md` 是这些规则与改动守则的入口。
> `nowave_session.dart` 由 570 行降到约 390 行，公开 API 与行为不变。
>
> 2026-11-04 更新（#107 第四步）：`NowaveApiClient` 传输细节拆成
> `lib/core/nowave/transport/`：`ApiBaseUrl`（URL 组合与 `/api/v1` 拒绝）、
> `decodeEnvelope`（响应信封映射与 `EnvelopeFault`）、
> `decideUnauthorizedReplay`（401 唯一反应）、`NowaveApiException`、
> `NowaveMediaAsset`，各自带单测；`nowave_api_client.dart` 由 682 行降到约 555
> 行并保留两个 `export` 兼容层，公开 API 与行为不变。规则与改动守则见
> [no-wave transport](nowave-transport.md)。
>
> 2026-11-04 更新（#107 第五步）：编辑器页 `blog_editor_page.dart` 由 853 行降到
> 487 行，视图拆到 `features/blog/presentation/editor/`——`EditorAppBar`
> （发布/存草稿/取消，菜单项改为 `EditorMenuAction` 枚举而非字符串比较）、
> `EditorForm`（无状态表单，只报告意图）、`EditorCoverField`（新选文件 / 已发布
> 封面 / 虚线占位，三个分支改为显式 return）、`EditorTagSelector`（固定 canonical
> 标签 + `localizedTag` 显示）、`EditorBodyField`（Markdown 预览开关，状态与控件
> 放在一起）、`AutoSaveBanner`（`AutoSaveStatus`）。页面仍保留控制器、账号 fence
> 与草稿持久化流程，公开 API、行为与 l10n 键不变。
>
> 2026-11-04 更新（#107 第六步）：详情页 `blog_viewer_page.dart` 由 514 行降到 165
> 行，按职责拆到 `features/blog/presentation/viewer/`——`ViewerScaffold`（已加载
> 文章的朗读生命周期、follow-scroll、路由/生命周期停止）、`ReaderAppBar`（分享与
> 收藏，从 context 读 route 作用域的 bloc）、`ViewerArticleBody`（header / 不支持
> 文档提示 / 朗读控件 / 正文 / 相关文章 / 评论，并在内部按当前 location 计算跳转）。
> 这次是搬运而非重写：控件树、朗读逻辑与滚动数学原样保留，私有状态类仍私有。

> 2026-11-05 更新（死代码清理与重复收敛）：删除了三处没有生产调用方的代码——
> `articleDeepLink()`（深链只保留“解析”方向：分享用 web URL，`nowave://` 只被
> 解析）、`coverUrlOf()`（返回参数自身字段的恒等函数）连同
> `presentation/utils/cover_url.dart` 整个文件、以及 `dev_dependencies` 里的
> `build_runner`（本仓库的 Drift 表结构是手写的，没有 `part '*.g.dart'`，也没有
> 任何 builder 可跑）。重复逻辑收敛了两处：作者/评论作者的“空名字兜底”原先在
> 9 个控件里各写一遍且写法不一（评论回复框只判 `isNotEmpty`、没有 `trim`，
> 纯空白名字会渲染成空标签），现在统一走 `lib/core/l10n/display_name_l10n.dart`；
> 4 个源码扫描测试各带一份完全相同的 `_dartFiles()`，现在统一走
> `test/support/source_files.dart` 的 `dartFilesUnder()`。`blog_remote_data_source.dart`
> 里“每个方法各自 `try`/`catch` 一次 `mapToServerException`”的 12 份模板收成私有
> `_guard()`：异常到 `ServerException` 的边界只写一次；`getOnlineFeed`、
> `getArticlesByTag`、`getAllBlogsAfter`、`getMyArticles` 因为要在首个请求之前
> 决定路径、额外处理 404 或兼容旧部署，仍保留各自的 handler。
>
> 依赖没有升级：本环境无法访问 pub.dev（`curl https://pub.dev/api/packages/http`
> → `SSL_ERROR_SYSCALL`），也没有 Flutter/Dart SDK，因此既不能确定各包的当前
> 最新版本，也不能验证“升级后仍与固定的 Flutter 3.47.8 兼容”。在不猜版本号的
> 前提下，本轮只做了一件可自证的事——移除没有 builder 的 `build_runner`；
> `pubspec.lock` 仍是旧的解析结果（`flutter pub get` 会就地修剪，无需手工改）。
> 需要升级时，请在一台能联网、装有 Flutter 3.47.8 的机器上执行
> `flutter pub outdated` 后按提示改 `pubspec.yaml`，再用
> `python3 -m unittest discover -s scripts/tests` 与 CI 一并验证。

> 2026-11-19 更新（死代码清理）：按 `lib/main.dart` 的导入可达性与标识符引用扫描了
> `lib/`。所有文件都被导入；唯一从入口不可达的是
> `structured_inline_replacement.dart`，当时作为有意隔离的替换原语保留（后来随
> 本地块编辑原型一起删除，见下）。删除了无调用方的
> `OfflineLibraryState.hasSnapshot` / `hasClearFailure`、`NoWaveTypeScale.emptyState` /
> `authTitle`、只给测试用的 `buildConnectionChecker` 包装（生产与测试都直接构造
> `ApiConnectionChecker`），以及 5 条无引用文案（`notionImportPreview`、
> `publishQueueLoadFailed`、`messagesSendEmpty`、`structuredTextPreparing`、
> `structuredHistoryShortNote`）。原本闲置的两条邮箱验证文案接上了实际路径：
> 空输入提示「请粘贴链接」而不是「链接无效」；发送被限流时说明稍后再请求。
> 私信页的「是否本人」判断改用实体上已有的 `ConversationMessage.sentBy`。
> 依赖全部有用，`lib/` 中没有 TODO/FIXME。

> 2026-11-19 更新（大文件拆分）：按职责拆开超过 700 行的文件，公开 API 不变。
> Notion 导入面板 1160 → 约 680 行：页面配对与图片归属算成 domain 的
> `NotionPageSelection`，逐张上传、按内容去重、不重试的规则收进
> `NotionImageUploader`（结果是密封类：完成 / 中止 / 不再需要），两者都有单元
> 测试；文案映射移到 `notion_import_messages.dart`，选择列表与报告移到
> `notion_import_report_view.dart`；面板里多处手写的「清空来源/预览」合并为
> `_resetSource` / `_resetPreview`。编辑器会话协调器 936 → 约 400 行，草稿、封面、
> 发布各自成 part 文件中的私有 mixin（见 [编辑器路线图](editor-architecture-roadmap.md)）。
> `LocalStructuredSession` 的纯文本与富文本交接原本各写一遍「保存 → 关闭 → 校验」，
> 现在共用 `_flushAndCloseForHandoff`，状态类型移到 `local_structured_state.dart`
> （原库重新导出）。`notion_markdown.dart` 拆出警告类型与属性值解析
> （`notion_markdown_warning.dart`、`notion_values.dart`，同样重新导出）；
> 结构化编辑器的块卡片、通知页与行内格式页的私有组件也各自移出。

> 2026-11-24 更新（#291，本地块编辑原型退役）：界面已在 #351 删除后，再按
> `lib/main.dart` 的导入可达性扫描：领域层 editing 整个目录、结构化恢复存储与
> 目录、`NowaveStructuredEditionReader`、打开恢复的三个用例和
> `well_formed_utf16.dart` 要么从入口不可达，要么只被 DI 注册而没有调用方，连同
> 测试约 7000 行一并删除。上文提到的 `LocalStructuredSession` 交接拆分因此不再
> 存在。数据库 v22 删除 `structured_body_drafts`（见 [SQLite 存储](sqlite-storage.md)）。

## 本轮修复

- 文章编辑页通过 domain 的 `BlogDraftStore` 接口访问草稿，个人中心通过
  `ExportUserData` 端口调用导出；具体 SQLite/分享实现由组合根注入。
  data 层的 `blog_draft_store.dart` 兼容导出已无调用方，在 2026-11 的死代码
  清理中删除；草稿读写和迁移逻辑没有变化。
- 文章详情/搜索的 SQLite 读写、删除前缓存读取和连接探测异常统一返回
  `Failure`；服务端已删除但本地清理失败时明确警告可能出现离线旧副本，并刷新
  在线的个人文章列表。返回 `false` 的删除不再显示成功。账号仓库和个人资料
  编辑的异常也不再逃出其 `Either` 契约。
- 会话刷新/恢复/持久化以代际和串行写入约束旧结果；401 重放不会跨会话，
  迟到的 sign-out 不会清除已切换的会话，账号变化时提示**请求可能已提交**，
  不假装所有写入都失败。新增针对刷新、存储和 API 时序的回归测试。
- 调试脚本、配置验证及 debug-only HTTP 例外见 README；生产/发布安全策略未放宽。
- 作者主页的网站链接原先只检查 `hasScheme` 就把服务端返回的地址交给外部
  应用，`javascript:`、`intent:`、`data:` 等等都能通过；现在与正文链接共用
  `core/utils/article_resource_url.dart` 的白名单，过不了判定的地址显示为文字
  但没有可点按钮。`test/widget/author_page_test.dart` 为六种恶意形状与一个
  站点相对路径钉住了「不可点」，并保留一个 `https` 正例防止整体误封。
- 上一轮的修法留下一个结构缺口：判定与交付分散在三个调用点，各自围着同一个
  插件调用写了不同策略（`markdown_renderer.dart` 吞异常记日志、`author_page.dart`
  弹提示且不捕获、`about_page.dart` 先 `canLaunchUrl` 再启动）。现在前两者收进
  `core/utils/article_resource_opener.dart` 这一个门：白名单先判、启动模式由门统一
  选定、结果区分「被拒绝」与「平台没打开」。门带 `webBaseUrl` 与 `launch` 两个可
  注入的旋钮，因此 widget 测试第一次能数出「到底把哪个地址交给了系统」，而站点
  相对路径的正例也只有靠注入才成立（`AppSecrets` 是编译期常量）。`launchUrl(` 在
  `lib/` 只剩门这一处，关于页的编译期 `mailto:`/仓库链接是记录在案的例外。

## 后续隐私修复

- 离线资料缓存按后端与账号隔离；账号变更期间的旧资料恢复不会覆盖新账号。
  登录/注册的身份解析、注册资料写入和 UI 发布增加会话校验；多个未认证登录
  请求的意图乱序已由 `AuthIntentGate` 收敛（#99）。旧的 `cached_profile_v1`
  缺少归属，保留在本地但不读取或自动分配；更新后首次离线可能暂时没有昵称和
  头像，联网成功后按账号重建缓存。
- 登录/注册改为「全有或全无」（#100）：令牌先落盘再认领会话，落盘失败即报
  `auth.sessionNotPersisted` 而不是假成功；认领之后的任何失败（身份解析、
  资料读取、注册资料写入）只在 generation 与 intent 仍属于本次尝试时尽力
  撤销服务端会话并清除本地会话，因此「显示登录失败、重启却已登录」的幽灵
  会话不再出现，迟到的失败也不会清掉新账号。`GET /me` 失败属于可恢复情况，
  改用 profile 里的同一 userId 补齐；两者都读不到才放弃。令牌为空或过期时间
  无法解析时在认领前直接拒绝（`auth.parse.invalidTokens`）。注册在账号已创建
  但未完成登录时给出单独文案（`auth.signedUpButSignedOut`）。
- 实际接入了退出登录时的阅读历史清理；只清理退出账号。阅读历史页切换账号
  时立即隐藏旧列表，并拒绝迟到查询或旧账号确认操作。退出清理仍是尽力而为，
  存储故障、已在途写入、系统备份或回退旧版均不保证物理擦除。

## 需要后续处理的风险

| 优先级 | 发现 | 建议与限制 |
| --- | --- | --- |
| 已缓解 | 原普通草稿只按文章/新文章隔离，共享设备切号可能看到旧账号草稿。 | 新记录按后端和账号隔离；旧记录无法证明归属，保留但不自动显示。退出不等于物理擦除，降级旧版仍可能泄露；#66 outbox 仍是独立工作。 |
| 高 | ~~本次保护会话刷新、请求重放和迟到的退出，但未实现整个登录/注册/退出流程的用户意图串行化~~ —— #99 已补：`AuthIntentGate` 为每次登录/注册/退出分配单调 intent，数据层在 adopt 前和每个 await 后校验，bloc 用同一 id 决定是否改写 UI/缓存。仍未覆盖的是**其余跨步骤业务写入**（资料保存、收藏、删除）与退出时的服务端撤销时序（#104）。账号安全的写（改密码、改邮箱）已接上同一个闸门：它只观察、不领取，观察到更新的 intent 就拒绝这次写入。 | 继续把 intent 传给其余业务写路径（#104），并把「旧响应结果不明」的文案与重放策略单独收敛。 |
| 已缓解 | ~~刷新结果未知（超时、断流、5xx）后旧 refresh token 仍可重试~~ —— #101 已收敛：未知结果会把该 refresh token 标记为 spent 并随会话持久化，重启后也不会重发；会话只靠仍有效的 access token 维持，access 过期或再次请求刷新时本地登出。刷新成功但新 token 落盘失败时清除磁盘旧副本。401 撤销与网络失败的诊断文案、用户状态和重新登录路径彼此区分。 | 真正「重试而不撤销」需要服务端为 refresh 提供幂等/replay 契约（相同请求取回首次结果），当前没有对应 no-wave 能力与联调证据，未验证。 |
| 已缓解 | ~~安全存储迁移失败会回退 SQLite；清除失败只记录日志，重启可能重新读到旧会话~~ —— #102 已收敛：`ResilientNowaveSessionStore` 用 SQLite `metadata` 里**不含令牌的标记**（`nowave_session_authority_v1`）记录哪一份副本有效。安全存储启动探针（写/读/删，独立 key）失败即写 SQLite；迁移先写入再读回校验，校验不过就保留 SQLite 副本；退出**先写「无会话」标记**再清两处副本，因此删除失败也不会在重启后复活账号，并把 `cleared / disowned / failed` 作为退出结果向上传播（`AuthLogoutFailure` + `auth.localSignOutIncomplete`）。 | 仍未验证真实平台的 Keychain/Keystore 故障注入、系统备份恢复与越狱/root 场景；标记本身写在 SQLite，若 SQLite 整体不可用，退出会明确报 `failed`，此时不能承诺重启后不复活。字段置空不等于物理擦除。 |
| 中 | 阅读历史只按用户 ID 而非后端隔离；退出清理与在途写入或同账号重新登录尚未完全串行。 | 后续设计后端归属、迁移和写入/清理协调，不能承诺所有旧记录或副本都已擦除。 |
| 高 | 文章/媒体写入超时后的结果可能未知。线上服务的文章幂等能力、媒体去重/孤儿清理尚未验证；当前分支没有持久 outbox。 | #23 虽已关闭，#66 尚未合并且验收有缺口；需要服务端部署能力证据、持久账号隔离、状态/退避及媒体补偿，不能盲重试或凭客户端代码宣称端到端幂等。 |
| 已缓解（部分） | ~~`lib/core/storage/app_database.dart` 和 `sqlite_blog_cache.dart` 仍依赖 feature data 模型，`core/storage` 中也有带 Flutter 类型/具体存储的实现~~ —— #107 第一步已收敛：`lib/core` 不再导入 `lib/features`（`SqliteBlogCache`、`SqliteBlogDraftStore`、阅读历史实现移入 `features/blog`），`AppDatabase` 只接受原始类型（`setTheme(String)`、`upsertBlogRow(...)`），主题偏好实现移到 `core/theme`；`tool/ci/check_core_dependencies.py` 加上 `flutter test` 之外的 unittest 守护这两条规则。domain 的图片入参已改为平台无关的 `ImageUpload`（domain 层不再自己解压：`dart:io` 的 `ZLibDecoder` 只出现在 `lib/core/archive/zip_archive.dart` 里，`notion_zip.dart` 从 12-12 起只调 `ZipArchive`，两处都不碰文件）；`markdown_body.dart`（117 行）、`comments_section.dart`（301 行）已拆小。2026-11-19 大文件拆分见上方更新；目前最大的是 `local_structured_session.dart`（约 870 行，单一状态机，刻意不再拆）。`blog_remote_data_source.dart` 已收敛为兼容 façade，公开/账号读路由和认证写路由分别移至 `blog_remote_article_reads.dart`、`blog_remote_article_writes.dart`；编辑器发布快照也移至 `editor_publish_intent.dart`，具体的结构化编辑收敛边界见 [编辑器路线图](editor-architecture-roadmap.md)（`nowave_session.dart`、`nowave_api_client.dart`、`blog_viewer_page.dart` 亦已在早期步骤拆分）。 | 后续继续保持规则零违规，并按「认证拆分 session 状态机 / refresh 单飞 / 账号 fence」逐步拆单元；保留现有 SQLite 表与数据/迁移测试，不宜为分层一次性迁移数据库；Isar 依赖已按「不维护即移除」原则在 #107 第二步彻底删除（见 docs/sqlite-storage.md）。 |
| 中 | 部分 repository 将未分类异常转为 feature-specific 的通用失败，可能丢失网络/超时分类。 | 按操作逐项梳理可重试性、结果未知、日志脱敏和本地化，而不是对所有异常一律重试或返回成功。 |

本次新增自动化测试覆盖上述**已修复**路径；mock 测试不能代替真实 Android/iOS
设备、后端联调、平台 secure storage 故障注入、签名与无障碍验收。
