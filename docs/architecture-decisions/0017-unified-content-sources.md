# ADR 0017：把「内容源」抽成端口，本机、no-wave、Notion 各自实现

> 状态：draft ｜ 最后核对：2026-11-29 @ bd202d0 ｜ 关联：[统一内容源](../unified-content-sources.md)、[Notion 内容源评估](../notion-content-source-assessment.md)

## 背景

在此之前，App 只有一个运行时文章源：no-wave 后端。它的 API 客户端、`BlogRepository`、编辑器、
发布队列、离线缓存都是围绕「有一个服务端、有一个账号」写的。Notion 已经以**文件 bundle
导入/导出**的形式存在（#287），那是一次显式的文件交换，不涉及运行时 API。

需求变成：同一个客户端里，本机（SQLite）、no-wave、Notion 三个源可以**各自独立使用**——
本机不需要账号、离线可写；no-wave 只需要 no-wave 账号；Notion 只需要 Notion 授权。三者之间
要能复制和发布，但任何一个的认证失败都不能拖垮另外两个。

如果直接写，会出现三种坏味道：`if (isNotion)` 分支散落各处；为了「统一」把某一端的能力当
成所有端的底线（比如要求本机也有富文本、要求 Notion 也有回收站）；以及把三套认证塞进一个
会话状态里，于是任何一个 401 都被当成「用户登出了」。

## 决定

1. **领域端口 + 三个适配器。** 新接口 `ArticleSource`（`status`/`list`/`get`/`create`/`update`/
   `delete`/`refresh`）与规范模型 `Article` 放在 `lib/features/blog/domain/sources/` 与
   `domain/entities/`。三个数据源各自实现，互不继承。
2. **文章身份是 `ArticleRef{source, id}`。** 永远不出现裸 id 跨源使用；字符串形式 `source:id`。
3. **能力是显式声明的。** `ArticleSourceCapabilities` 说明富文本、是否必须登录、能否作为发布
   目标。界面按能力隐藏入口，而不是在点击后失败。
4. **一个管理器管当前源。** `ArticleSourceManager` 只负责「当前是哪个源」和「每个源的状
   态」，切换只写一行偏好，不碰任何认证、不删任何数据，且对每个源的状态查询做隔离。
5. **认证按源分区。** Notion 的 token 在自己的安全存储键下，由 `NotionConnectionManager` 独立
   管理；no-wave 沿用既有 `NowaveSessionManager`。两者不共享状态机、不共享 401 处理。
6. **跨源写入是一次事务性动作，不是后台同步。** `ArticlePublisher` 先写目标、成功后才记录
   链接；重复发布按记录的目标 revision 走 `update`；远端变了要先确认；没有后台轮询。
7. **转换必须自报损失。** `ContentLoss` 随 `Article` 走，导入/导出/发布都要能说清丢掉了什么。
8. **不新增第三方依赖，不做假的 OAuth。** DOCX 用 `dart:io` 的 ZLib 手写 ZIP + OOXML；Notion
   认证用作者自己的 Integration token，不内置 client secret。

## 备选方案与否决理由

| 方案 | 为什么没选 |
| --- | --- |
| 继续在 `BlogRepository` 上加分支 | 一个仓库类同时依赖三种认证与三种数据形状，任何一端的失败都会污染另一端的错误语义；测试也必须mock 全套 |
| 让 Notion 适配成 no-wave 的 `Blog` 模型 | `Blog` 带着 no-wave 专属字段（slug、posterId、categories、revision 语义）。适配成它意味着在 Notion 上假装这些字段存在 |
| 在 App 内置 Notion OAuth client secret | 客户端包里的 secret 等于公开；而且公共 OAuth 需要一个能保管 secret 的回调服务端，这不在本仓库 |
| 后台定时双向同步 | 冲突会变成「服务替作者决定」。而且没有服务端 webhook，轮询会直接撞上 180 次/分钟的限额 |
| 用第三方 `archive` / `xml` 包做 DOCX | 为一个格式引入两个依赖（含原生/传递依赖）不划算；`.docx` 需要的是 ZIP + 少量命名空间固定的 XML，手写可控且有测试 |

## 后果

**好处**

- 加第四个源只需要实现 `ArticleSource` + 一个 DI 注册；界面、发布、冲突检测都复用。
- 「本机不需要账号」变成结构性事实：本机源的 `status()` 是常量，切换源的代码路径里没有网络。
- 一个源的认证失败有明确的落点（该源的 `rejected` 状态），可以单独重连。
- 测试可以从 `ArticleSource` 这一层 mock，不用拖起整套会话。

**代价 / 风险**

- 两个模型并存：no-wave 仍然以 `Blog` 对外（既有页面、发布队列、缓存都用它）。`NowaveArticleSource`
  是两者之间的桥，`nowave.*` 元数据字段需要维护。
- 本机文章是设备级的，不跟账号走；换手机要靠 JSON 备份恢复。这是有意的取舍，但必须一直
  在文档里说清楚，否则会被当成 bug。
- Notion 的正文写入是有损拒绝策略：表格与嵌套列表会被拒绝而不是压平。作者可能觉得
  「为什么发不出去」，所以拒绝理由必须原样展示。
- 没有后台同步意味着「远端被改」只有作者主动看的时候才发现；同步状态因此只能是
  「与上次发布相比」的关系，不能是「实时」。

## 补充决定（同日）：没有后端时以「本地模式」启动

0017 让本机成为一等来源，但启动仍然要求 `API_BASE_URL` 能解析，否则
`initDependencies` 抛错、`StartupFailureApp` 占满整屏：本机源在数据层成立，在启动层
却不成立。补上的决定是把原本被一句话合并的两个问题分开：

1. **编译进来的 origin 可用吗？** 仍由 `parseApiBaseUrlSetting` 回答，且**只要值存在**
   就必须合法。`ftp://`、相对路径、带 query/fragment 的值仍然抛 `StateError`。
2. **这次启动需要 no-wave 吗？** 由 `BootConfiguration.fromCompiledValue` 回答：
   `null`/空串 ⇒ `BootMode.localOnly`，否则 `BootMode.nowave`。

本地模式下 `DependencyContext.localOnly` 只提供数据库、文档目录与恒离线的
`ConnectionChecker`；no-wave 成员**读取即抛**（不是 null），每个需要后端的模块首句
`if (!context.isNowaveEnabled) return;`；路由树去掉四标签 shell、把 `/` 重定向到内容源
中心、不注册登录/注册/找回密码、认证重定向整段短路。

**否决**：允许空 `API_BASE_URL` 但其余不动（第一帧解析 `BlogBloc` 就崩）；给每个页面加
`if (nowaveEnabled)` 分支（把结构事实降级成每页各自遵守的承诺）；把空值和非法值都当成本
地模式（`env.json` 里的错字会静默降级成离线应用，正是旧门禁要防的事）。

**后果**：一套 `appModules` 服务两种形态，新增模块必须自己决定是否 gated；
`test/unit/di/local_only_boot_test.dart` 让「注册了什么」可断言，
`test/widget/local_only_router_test.dart` 钉住本地模式的树。

## 未完成 / 需要真实验证

- 所有新增代码只过了语法检查；`flutter analyze`、`flutter test`、CI、真机都**没有运行**。
- 没有对真实 Notion 工作区发过请求：限流、分页、`in_trash`、`last_edited_time` 的行为都按
  官方文档实现，未实测。
- 编辑器的「发布」入口目前在本机文章列表行菜单里；把它并入编辑器表单是下一步。
