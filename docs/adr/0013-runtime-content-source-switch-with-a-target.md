# 0013 运行时切换内容源：目标由「来源 + 身份」组成，换源不是登出

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-11 @ 39b510d6

本决策：accepted ｜ 日期：2026-12-10 ｜ 相关：[0002 本地存储按「来源」命名空间隔离](0002-source-namespaced-local-storage.md)、
[0003 内容源用能力声明，不在 UI 里分叉](0003-capability-declared-content-sources.md)、
[0009 「源」是一等对象](0009-derive-content-sources-once-and-read-capabilities.md)、
[0012 运行时切换后端](0012-runtime-backend-switch-within-compiled-origin-allowlist.md)、
[多来源程序评估](../multi-source-program.md)（B.8）、
[Notion 内容源评估](../notion-content-source-assessment.md)

## 背景

ADR 0012 落地的是**换后端**：同一个 no-wave 源，换一个编译期白名单里的 origin。那条路有三个
前提，每一个都在「同一个源」这个前提下成立：origin 是身份、切换必须清会话、切换落在远端作用域里。

Notion 只读源是**另一种源**。三个前提有两个不再成立：

1. **origin 不再是身份。** 全世界所有 Notion 工作区都答在 `api.notion.com` 上，origin 说不清
   「这是谁的行」。身份在 **data source id** 里：每个工作区一个，不是秘密，就是读者当初指着
   app 说「就读这个工作区」时指的那个东西。命名空间因此按 `notion:<data source id>` 派生
   （`notionNamespaceFor`），而不是按 origin 派生——按 origin 派生会把两个工作区的文章混成一份。
2. **换源不再是清会话。** no-wave 后端与 Notion 工作区是两台服务器、两份凭据。把 no-wave 的
   会话清掉，等于用「换一个服务器」的理由把读者从**另一台**服务器上登出。读者指着工作区看文章，
   回到后端时仍然应该是登录状态。
3. **来源不止一个，身份也不再只有一个。** 一个启动可以同时持有 no-wave 与 Notion 两个远端源，
   而「app 现在读的是哪一个」是第三个问题。前两个问题各有各的答案，所以目标不能只有一个字符串。

上一片（Notion 的读路径）已经把源模型、客户端、令牌存储、属性映射与只读仓储落地了，但**没有装配**：
读者在 App 里还看不到这个源。这一片补的是装配。

## 决定

1. **目标是「来源 + 身份」，不是一个字符串。** 新增 `ContentSourceTarget`：来源（`ContentSourceId`）
   加上该来源内部的身份（no-wave 是 origin 的 namespace，Notion 是 data source id）。
   `ContentSource` 由目标派生 `id` 与 `namespace`，不再自带一份身份——一个事实两个名字，
   就是「来源行说 X、行数据说 Y」的开始。
2. **注册表可以持有多个来源，其中一个活动。** `ContentSourceRegistry` 新增
   `addSource` / `activate` / `activeTarget`；来源按 id 添加或替换（重新配置的工作区是同一个源
   换了一个 data source，不是两个源），激活的目标必须在本启动持有的来源里，否则拒绝。
3. **换源不是登出。** 新的 `SourceSwitchService` 只做三件事：换目标、激活目标、把目标写进
   metadata。no-wave 的会话、缓冲与远端作用域都不动。切换结果有四种：`switched`、
   `notConfigured`（目标没配置好，附稳定的 code 而不是句子）、`switchInProgress`（已有一次在跑）、
   `failed`。
4. **Notion 有自己的作用域，压在远端作用域上面。** GetIt 的作用域是一个栈，解析从最内层往外找，
   所以「压在上面的那个赢」。工作区的注册（`BlogRepository`、三个读取用例、feed 与搜索的 bloc）
   在 `notion` 作用域里；关掉它，后端的注册原样回来，连同后端的会话。
   **顺序是契约**：工作区作用域必须在远端作用域之上，所以丢弃远端作用域时先丢工作区作用域，
   重建远端作用域之后再把工作区放回最上面。
5. **切换要重建树。** 换了源之后，已经挂载的 widget 手里还握着旧源造的 bloc。所以切换的顺序是
   ADR 0012 那一条：先摘树，再换作用域，再把树建回来；失败则把上一个目标建回去，所以
   「切换没有发生」与「app 仍在读原来的源」是同一件事。
6. **令牌是凭据，data source id 不是。** 令牌只进平台安全存储（`NotionCredentialStore`，
   键 `notion_token_v1`）；data source id 进 app 自己的 metadata（`notion_data_source_id`）；
   活动目标也进 metadata（`active_content_source`），它只带来源与身份，**不带任何凭据**。
   读者把 app 的数据库拷走，拿到的是一张表 id 和一个名字，没有钥匙。
7. **令牌要先校验再保存。** 设置页把令牌拿去做 `users/me`：答 200 说明令牌有效且属于哪个工作区，
   答 401 说明令牌不对，答 403 说明这个集成没有读这个工作区的权限。三种回答是三句不同的本地化文案。
8. **能力化路由与提示。** Notion 源的能力声明是只读（可列表、可读单篇、可搜索；不能发布、不能点赞、
   不能评论、不能上传、没有公开链接），界面按能力隐藏入口，不做 `if (isNotion)` 分叉（ADR 0003）。
9. **Notion 不进 `API_ORIGINS` 白名单，也不参与 no-wave 的会话清理。** 它不是 origin。
   这条与 ADR 0012 完全一致，本决策不改动它的任何一条。

## 否决的方案

1. **把 Notion 当成「另一个 origin」。** 那样命名空间会按 origin 派生，两个工作区的行会落在同一个键下，
   第二个工作区会读到第一个工作区的文章。这不是配置问题，是数据隔离问题，所以被否决。
2. **换源时清掉 no-wave 的会话。** 理由是「换了服务器就换凭据」，但那是**后端换 origin** 的理由。
   工作区是另一台服务器，清掉后端的会话会让读者在自己的后端上被登出，而这件事与读工作区无关。
3. **把 Notion 的注册也放进远端作用域。** 那样一换源就要重建后端作用域，而后端作用域是后端 origin 的；
   工作区的生死就会绑在后端 origin 的生死上。后端作用域被丢弃时，工作区必须自己还站在上面。
4. **用 `if (isNotion)` 在界面里分叉。** ADR 0003 已经否决过一次：能力由来源声明，界面读能力。
   这一片如果开这个口子，下一个源就得再开一个。
5. **把令牌存进 metadata 或编译期常量。** 前者会让「拷走数据库」等于「拷走凭据」，
   后者是 ADR 0001 之后本仓库一直拒绝的路（凭据不进 bundle）。
6. **设置页直接把令牌明文回填到输入框。** 一个打开就带着凭据的输入框，就是一张可能被截图的凭据。
   输入框只用来**输入新的**令牌；已保存的令牌只显示「已保存」。

## 后果

- **代码：** 新增 `ContentSourceTarget`、`ContentSourceTargetStore`、`SourceSwitchService`、
  `notion` 作用域与 Notion 模块；`ContentSource` 改为由目标派生身份，注册表改为多来源。
- **界面：** 「关于」页与个人页各多一行入口，设置页覆盖令牌校验、保存、data source 配置、
  换源与本机清除令牌。所有文案英中双语，句子里不带凭据。
- **数据：** 工作区的行按 `notion:<data source id>` 分行，与后端行、与本机行都不混。
  切换不搬运数据。
- **测试：** 目标的往返与身份隔离、切换服务的四种结果与互斥、两个存储的往返、
  Notion 作用域的遮蔽与顺序、设置页的四种动作、真实 SQLite 下的换源与「后端仍然登录」。
- **未覆盖：** 撤销集成要在 Notion 自己的设置里做，app 只能删掉本机的那一份令牌，
  设置页必须把这件事说清楚；服务端撤销在离线时无法完成。
- **边界：** 换源期间正在写的草稿不会被额外处理（工作区是只读源，没有草稿可写）；
  后端自己的未落盘缓冲仍由 ADR 0012 的流程负责。

## 实施顺序

1. **目标与注册表。** `ContentSourceTarget`、多来源注册表、活动目标存储。
2. **Notion 的装配。** `notion` 作用域与模块、令牌校验、data source 设置、设置页入口。
3. **换源。** `SourceSwitchService`、树的重建与回滚、启动时恢复上次的工作区。
4. **文档与守卫。** 模块索引、双语文案、本决策与多来源程序评估的更新。

## 状态说明

本 ADR 记录的是已确认的决定。落地情况：

1. **目标与注册表已落地。** `ContentSourceTarget`（`lib/core/content_source/content_source.dart`）
   以「来源 + 身份」表达具体来源，`wireName` 是 `<source>:<identity>`；`ContentSource` 由目标
   派生 `id` 与 `namespace`；`ContentSourceRegistry` 变成多来源列表并有唯一的 `activeTarget`；
   `ContentSourceTargetStore` 把活动目标写进 metadata（键 `active_content_source`）。
2. **Notion 的装配已落地。** `notion` 作用域（`lib/di/notion_scope.dart`）压在远端作用域之上，
   持有 `BlogRepository`、三个读取用例、feed 与搜索的 bloc；令牌校验走 `users/me`；
   data source id 存在 metadata（键 `notion_data_source_id`）；设置页在
   `lib/features/user/presentation/pages/notion_source_page.dart`，入口在「关于」页与个人页。
3. **换源已落地。** `SourceSwitchService`（`lib/core/content_source/source_switch_service.dart`）
   负责顺序、互斥与结果；`lib/di/source_switch.dart` 负责摘树、换作用域、失败回滚；
   `restoreConfiguredSource` 在启动时把上次的工作区放回来——放不回来就退回后端，app 仍然可用。
4. **文档已落地。** 模块索引新增五行（目标、目标存储、切换服务、切换结果、切换拒绝）；
   `docs/multi-source-program.md` 记录这一片的边界。

## 补记：能力位真的被读，摘树那一帧是硬前提（2026-12-11）

上面第 3 步落地之后又补了两件事。它们都不是新功能，而是「顺序」与「显示层的诚实」：

- **点名目标的是接线，不是服务。** `lib/di/source_switch.dart` 在抬起重建 generation 之前
  `registry.activate(target)`，所以重建出来的 router 拿到的是**新**源的能力；
  `SourceSwitchService` 不再自己激活，只**检查**接线有没有点名，没点名就算失败——那时应用读的
  还是原来那个源。注册表只在「活动目标真的动了」时广播，`activate` 同一个目标不再播第二次，
  于是一次切换只播一次（`lib/core/content_source/content_source_registry.dart`）。
- **摘掉那一帧不是风格问题。** 底栏四个 tab 的 navigator 各持一个顶层 `GlobalKey<NavigatorState>`
  （feed / search / saved / profile，根导航另有 `rootNavigatorKey`，见
  `lib/router/app_router.dart`），而一个 GlobalKey 同一时刻只能属于一棵树。
  `lib/boot/no_wave_boot_app.dart` 在容器重建期间渲染空白，正是这件事把键放开；少了这一帧，
  新 router 会与还攥着键的旧壳层相撞，报的是收树时的 Duplicate GlobalKey。
- **阅读标记逐行筛来源。** 同一个人的历史行来自所有源，所以 `ReadingMarks` 装载时只保留活动源
  自己写的行，保存位置也只有落在活动源上时才更新列表——「不混源」不再依赖两个源的 id 恰好
  不撞（`lib/features/blog/presentation/viewer/reading_marks.dart`）。
- **测试：** `test/widget/source_capability_routes_test.dart`（按能力注册的路由、换源后回来的树）
  与 `test/unit/features/blog/reading_marks_test.dart`（逐行筛来源）。

## 补记：能力位多了一条，namespace 也多了一处用法（2026-12-11）

[ADR 0014](0014-copying-across-sources-into-the-device-library.md) 把「一篇工作区页面可以抄进本机库」
写成了代码，两处都靠本页：

- 新能力位 `ContentSourceCapabilities.copyToLocalLibrary` 是「按能力渲染入口」的一次正常应用：
  阅读器顶栏问的是这一位，不是「是不是 Notion」。
- 溯源表把本页的 `(target, 身份)` 又用了一次：`article_provenance` 的**唯一索引里含 namespace**。
  理由就是本页 §决定 4 那一句——所有 Notion 工作区共用 `api.notion.com`，少了 namespace，
  两个工作区里同 id 的页面会互相冒充对方的副本，于是「刷新」会去写别人家的文章。

本页的结论没有变。Notion 仍然不往这台设备写**它的**东西：副本是本机库里读者自己的一行，
编辑它、删掉它都不碰 Notion 的一根手指；反过来说，抄来的那行也不是缓存，不会被下一次同步
覆盖掉——这两件事分别由 ADR 0002 的命名空间与 ADR 0014 的拒绝覆盖保证。
