# 0012 运行时切换后端：只在编译期白名单内切，切换必须显式、先清会话

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-09 @ d85f68ba

本决策：accepted ｜ 日期：2026-12-05 ｜ 相关：[0002 本地存储按「来源」命名空间隔离](0002-source-namespaced-local-storage.md)、
[0003 内容源用能力声明，不在 UI 里分叉](0003-capability-declared-content-sources.md)、
[0009 「源」是一等对象](0009-derive-content-sources-once-and-read-capabilities.md)、
[0011 新稿槽](0011-new-draft-slot-a-buffer-without-a-row.md)、[多来源程序评估](../multi-source-program.md)（B.8）、
[会话生命周期](../session-lifecycle.md)

## 背景

多来源程序的 B.8 问题是「运行时三源切换，还是构建期选一源」。产品负责人选择了**运行时切换**，
不接受「必须重启并重新构建」这条路。

现状的三个事实决定了切换不能只是把一个字符串换掉：

1. **origin 是编译期常量。** `AppSecrets.apiBaseUrl` 由 `String.fromEnvironment` 注入，
   `initDependencies()` 只跑一次（ADR 0009）。今天没有任何地方能在运行时改变后端。
2. **会话不按 origin 隔离。** `NowaveSessionData` 没有 origin 字段，安全存储与 SQLite 回落的键都是
   全局的 `nowave_session_v1`（见 `secure_nowave_session_store.dart`、`sqlite_nowave_session_store.dart`）。
   这不是假设的风险：凡是换过 `API_BASE_URL` 再安装的构建，下一次启动都会恢复上一个后端的令牌，
   并把它发给新后端。ADR 0002 的「来源隔离」对缓存、草稿、阅读历史成立，对会话不成立。
3. **本地数据已按 origin 命名空间化。** 缓存、草稿、发布队列、阅读历史都以 `namespace`
   为主键的一部分（ADR 0002）。所以切换后端本身不需要搬运数据，只需要保证切换后看不到别人的数据、
   切回来时原有草稿仍在。

同时，AGENTS.md 要求「release 包不能悄悄连错后端」，且 `API_BASE_URL` 是公开配置而不是秘密。
运行时切换必须在这条约束之内成立。

## 决定

1. **编译期白名单。** 新增一个 dart-define（暂名 `API_ORIGINS`，逗号分隔的 origin 列表）。
   列表中每一项都用与 `API_BASE_URL` 相同的规则校验（http(s)、无凭据、无路径/查询、release 构建禁止明文 http）。
   `API_BASE_URL` 仍是启动时的默认 origin，并且必须包含在列表中（或列表为空时等于它自己）。
   列表只有一项的构建不显示切换入口。
2. **运行时只能在白名单里选，不接受自由输入。** 理由见下文「否决的方案」第 1 条。
3. **切换是显式操作，并有两道前置条件。**
   - 先把编辑器里未落盘的缓冲区写入本地槽（ADR 0011）。写入失败则阻止切换，而不是丢弃文本。
   - 先登出当前 origin 的会话（本地清除为硬性要求，服务端撤销尽力而为）。令牌不会跨 origin 移动。
4. **会话记录自带 origin，恢复时失败即关闭。** `NowaveSessionData` 增加 origin 字段；读取到
   origin 与当前构建不一致的记录时，视为无会话并清除它，同时记一条诊断。
   没有 origin 字段的旧记录（升级前写入）在第一次读取时归属当前构建的 origin；此后不再可以被其他 origin 恢复。
5. **只重建 no-wave 那一层。** 本地源的模块（`local_articles`、偏好、发布队列所依赖的存储）留在根容器；
   no-wave 的模块、会话、HTTP 客户端、连接检查器放进一个可丢弃的子作用域（GetIt 的 scope），
   切换时整体释放并按新 origin 重建。`ContentSourceRegistry` 的 `nowave` 条目随之替换，
   能力声明与命名空间由同一个函数派生（ADR 0009 不变）。
6. **界面必须说出当前源。** 复用 P1-3 已有的「来源」行：切换后显示新的 origin 的 namespace，
   不显示账户名与网络可达性（沿用 `ContentSourceStatus` 的既有理由）。

## 否决的方案

1. **运行时自由输入 origin。** 一个已经发布的 release 包会被指向任意服务器，用户在登录框里输入的
   邮箱与密码会被发送到未经审核的地址。这把「不能悄悄连错后端」从编译期保证变成了用户输入的运气，
   也无法在 CI 中验证。白名单把同一个灵活性限定在发布者已经审核过的集合里。
2. **只在启动时选择（需要重启）。** 这是 owner 在 B.8 中提出的降级路径，不再是主线。
   它的安全性质与白名单完全相同，因此保留为故障时的回退：若运行时切换在某个平台上不可靠，
   可以只开启重启版本，而不改变白名单格式。
3. **同时连接多个后端。** 每个源各自一套会话、队列、刷新与撤销，复杂度与测试成本远超本程序的当前需要。
   本决策明确只允许同一时刻一个 no-wave 源处于活动状态。
4. **只在切换时清会话，不改存储结构。** 切换界面的前置清除能覆盖「应用内切换」，却覆盖不了
   「换一个构建再安装」这条已经存在的路径：那时没有切换动作，只有旧记录。令牌必须自己说明它属于哪个 origin。
5. **为每个 origin 建一套会话键（后缀法）。** 能隔离，但保留了多套并行会话的状态机，
   而切换的前置条件本来就只允许一套。旧的无后缀记录仍然需要迁移规则，问题没有减少。

## 后果

- **安全：** 白名单之外的地址在 release 中不可达；令牌不会跨 origin 发送，包括跨构建安装的情况。
- **数据：** 切换不搬运数据。切回原来的 origin 时，草稿与缓存仍在。旧记录在第一次读取时归属当前构建，
  这是一条不可逆的迁移，需要在迁移说明中写明。
- **代码：** `NowaveSessionData` 增加字段，需要编码与解码的兼容测试；容器需要可丢弃的子作用域，
  并保证 `initDependencies` 的组合根仍在 150 行以内（AGENTS.md）。
- **测试：** 需要覆盖白名单解析（含非法项）、origin 不一致的会话被拒并清除、旧记录的一次性归属、
  切换前缓冲写入失败时阻止切换、切换后不泄露上一个 origin 的数据。
- **未覆盖：** 服务端撤销在离线时无法完成，本地清除仍然生效，但服务端会话会保留到过期。
  这一点需要在界面和文档中如实说明。

## 实施顺序

这是本决策的执行计划，每一步都可以单独合并：

1. **PR-A（前置，可立即做）：会话记录带 origin，恢复时失败即关闭。** 修复上面第 2 点的现存隐患，
   与切换功能无关，单独有价值。
2. **PR-B：`API_ORIGINS` 解析与校验。** 扩展 `scripts/validate_config.py` 与 `docs/local-development.md`；
   本地与 CI 的配置契约测试同步更新。
3. **PR-C：可丢弃的 no-wave 子作用域与切换用例。** 包含缓冲刷新与登出前置条件，以及设置页入口。
4. **Notion 只读源**（与 PR-B 之后并行，不依赖切换功能）。**它不是「另一个 origin」。**
   本决策管的是「同一个后端的多个地址」，而 Notion 是**另一种源**：所有工作区共用同一个
   `api.notion.com`，身份在 data source 里，命名空间因此按 data source 派生而不是按 origin
   派生（`notionNamespaceFor`）。这条线一旦混淆，两个工作区的文章就会混成一份。
   它的读路径（客户端、属性映射、blocks→Markdown、只读仓储）已作为独立一片落地，
   装配（DI、切换目标、设置页）是下一片。

## 状态说明

本 ADR 记录的是已确认的决定。四步的落地情况：

1. **PR-A（会话记录带 origin）已落地。** `NowaveSessionData` 带 origin 字段；恢复时 origin 与当前
   构建不一致即视为无会话并清除，旧记录在第一次读取时归属当前构建的 origin。
2. **PR-B（`API_ORIGINS` 解析与校验）已落地。** `ApiOriginAllowlist.parse` 用与 `API_BASE_URL`
   相同的规则校验每一项，release 构建拒绝明文 http，且启动 origin 必须在列表内。
3. **PR-C（可丢弃的 no-wave 子作用域与切换用例）已落地。** 设备半边留在根容器，远端半边（会话、
   HTTP 客户端、连接检查器与所有 no-wave 模块）在一个可丢弃的子作用域里
   （`lib/di/remote_scope.dart`）；切换时释放该作用域并按新 origin 重建。
4. **Notion 只读源** 与本决策无先后依赖，已作为独立一片落地：**源模型**（`ContentSourceId.notion`、
   `notionNamespaceFor`、`ContentSourceCapabilities.notionReadOnly`）、**客户端**
   （`lib/core/notion/notion_client.dart`：钉住 `Notion-Version`、稳定错误码、`Retry-After`
   有上限退避、游标原样回传、单页不超过 100）、**令牌**（`NotionCredentialStore`，平台安全
   存储）、**属性映射**（`NotionPropertyMap`，缺映射写「未映射」）、**blocks→Markdown**
   （未知块显式占位）、**只读仓储**（`NotionBlogRepository`，不支持的读写方法返回
   `source.unsupported`）。**尚未装配进 App**：DI、切换目标与设置页是下一片，所以读者现在
   在 App 里还看不到这个源。这一片**没有动本决策的任何一条**：Notion 不是 origin，
   不进 `API_ORIGINS` 白名单，也不参与换后端的会话清理。

第 5 条决定现在的形状，逐句对照：

- *「本地源的模块留在根容器」* —— 主题、语言、本机库、阅读器自己的选择与编辑器未落盘缓冲的
  登记表都在根容器里，换后端不动它们；本机库自己的 `local_articles` 也不受 namespace 影响。
- *「no-wave 的模块、会话、HTTP 客户端、连接检查器放进一个可丢弃的子作用域」* —— 这正是
  `kRemoteScopeName` 那个作用域的内容。它必须整体释放：远端半边里的带命名空间 store
  （ADR 0002）按 origin 分行，不跟着重建就会在新后端名下读到旧后端的行；会话与登录用户也必须
  跟着走，否则切换之后屏幕上还留着已经失效的账号。
- *「阅读历史与阅读标记是设备半边的」* —— 阅读历史（以及列表上那个「已读 42%」的标记）已经搬回
  根容器（`lib/di/core_module.dart`）：它从不同步到任何地方。但它按账号归档，而账号属于 origin，
  所以设备半边不能持有 origin 的 `AppUserCubit`——换后端时那个 cubit 会被释放。跨过这条线的
  是 `DeviceIdentity`（`lib/core/common/identity/device_identity.dart`）与它的桥
  （`lib/di/device_identity_bridge.dart`）：origin 那边发布账号，设备半边读自己那份副本；origin
  被释放时账号随之清空，设备半边不会替一个已经不存在的会话作答。
- *「阅读历史仍然按 origin 命名空间」* —— 设备半边的 store 不再在构造时把 namespace 拍死成一个
  值：它每次读写都问注册表要当前 origin 的命名空间，而 `ContentSourceRegistry.replaceRemoteOrigin`
  是唯一改它的地方。所以切换之后新后端名下看不到旧后端写的行，历史本身却仍然是设备的，
  切回原后端仍在。守卫是 `test/unit/di/remote_scope_test.dart` 里「阅读历史跟着 origin 走」那一条。
- *「`ContentSourceRegistry` 的 `nowave` 条目随之替换，能力声明与命名空间由同一个函数派生」* ——
  `ContentSourceRegistry.replaceRemoteOrigin` 与启动时走的是同一个派生函数
  （`nowaveContentSource`），所以「来源行印出来的 namespace」与「新 store 写下去的 namespace」
  不会各说各话；设备条目不动。
- *「切换时整体释放并按新 origin 重建」* —— `rebuildContainerFor` 的顺序是：先释放作用域，再按新
  origin 建一个新的；建失败则把旧 origin 再建回来，所以「切换没有发生」与「app 仍在原来的
  后端上」是同一件事。

## 加固：一次切换、一次释放、一个诚实的结果

PR-C 落地之后，三件事还是开口的：切换没有互斥、作用域释放失败会连累其余资源、失败的重建会
谎报旧容器还在。这三条都写进了下面这份契约，代码与守卫测试一一对应。

### 一次只跑一次切换（`BackendSwitchCoordinator`，根容器）

切换服务注册在**可丢弃的远端作用域**里，而一次成功的切换会把那个作用域整个扔掉。所以互斥不能
放在服务实例上——它会跟着它守护的作用域一起死掉，下一次切换就能在上一次还在跑的时候开始。

协调器因此登记在**根容器**（`lib/di/core_module.dart`），规则是：

- 同一时刻只跑一次切换。第二次请求被**拒绝**（`BackendSwitchOutcome.switchInProgress`），不排队：
  读者只要求了一件事，而两次切换会登出两次，并让 app 落在最后完成的那个 origin 上。被拒绝的
  那次请求同样留下一条记录（阶段 `refused`，见下）。
- 失败的步骤只算失败，不算异常：写缓冲、清会话这两步抛出时按「这一步没成功」处理，切换停在那里，
  原因进日志，不进读者眼前。
- 回滚目标在**应用的那一刻**才从注册表读（`registry.source(ContentSourceId.nowave)?.origin`），
  不是作用域建立时拍死的那个 origin。否则一次早于前一次切换的旧请求会把 app 拖回读者已经离开的
  后端。
- 同一时刻至多一个远端作用域活着。GetIt 只用断言守重名，release 构建不跑断言，所以这条规则由
  `registerRemoteScope` 自己拒绝（抛 `StateError`），不靠断言。

### 释放失败不连累其余资源

GetIt 按注册的逆序释放作用域，遇到第一个抛错的注册就停下——后面的资源全都不释放，作用域也留在
半销毁的状态里（已经 popping，第二次 drop 会被直接忽略）。所以：

- `RemoteLayer.dispose()` 逐个资源捕获异常（探针、共享 HTTP client、会话管理器），失败记日志，
  其余照常释放；
- 作用域里我们自己登记的 dispose 回调都走 `disposeSafely()`（`lib/di/safe_dispose.dart`），同样
  不把异常抛回 GetIt。

### 重建的终态必须诚实

`rebuildContainerFor` 有三种「app 没有容器」的结局，每一种都必须说出来，不能报成「切换没发生，
app 还在原来的后端上」：

1. 旧作用域释放失败——它半活着，剩下什么没人知道，而且不能在上面再盖一个新作用域；
2. 新作用域建不起来，**并且**半建的那个也释放不掉——它可能还注册着，那样就有两个 origin 同时活着；
3. 新作用域建不起来，旧 origin 也建不回来——没有东西可渲染。

其余情况（旧 origin 回来了）`containerStatus.failure` 保持 null，`generation` 不动：失败的切换
属于读者要求的那次切换，不属于 app。

### 切换有结构化的日志

每次切换留下一条记录（`BackendSwitchRecord`）：两个 origin、起止与耗时、结果、停在哪个阶段、
有没有回滚、容器代数。**记录里没有错误原文**——错误消息可能带 token，而这条记录是给人看的。
origin 只写 scheme、host、port，路径、query、fragment 与凭据都进不来。没发生的切换还会进诊断缓冲
（`AppLogger.backendSwitch`），因为那正是读者会报上来的那种失败。

**被拒绝的那次请求也留记录。** 并发请求被拒绝时，切换根本没开始：没有步骤可以停、没有东西可以回滚、
容器代数不动、耗时为零。但它仍然是一次请求，仍然得能回答「app 把我那一下吞了」——所以它的结果是
`switchInProgress`，阶段是 `refused`（它不是流程里的任何一步，只是「这次请求被拒绝了」这句话）。
拒绝本身依然零副作用：未保存的文字、会话、容器一个都不动。

守卫：`test/unit/core/backend_switch_service_test.dart`（顺序、拒绝、拒绝也留记录、记录、脱敏）、
`test/unit/di/container_rebuild_test.dart`（三种终态与回滚）、
`test/unit/di/remote_layer_test.dart`（释放失败不连累）、
`test/unit/di/remote_scope_test.dart`（根侧协调器、拒绝第二个作用域）、
`test/integration/multi_source_matrix_test.dart`（真实容器里换一次后端）、
`test/widget/backend_switch_page_test.dart`（连点只跑一次、被拒的那次也留记录）。
