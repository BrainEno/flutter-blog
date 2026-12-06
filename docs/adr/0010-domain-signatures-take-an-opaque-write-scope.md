# 0010 领域签名收不透明的 WriteScope，源的 session 类型留在源自己的数据层

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-05 @ fc20738

本决策：**完成**（四段落地：9 个仓储接口 + 6 个只透传的 usecase + Notion 那 4 个领域文件 + 最后
那条 `comment.dart` 的接线）。`lib/features/**/domain/**` 对 `package:belog/core/nowave/` 的 import
现在是 **0**，两条棘轮合并成一条硬规则（`core/nowave/` 一律不许进领域，附带「数据层必须还数得出」
的活性断言）；另有一条形状规则：每个 `WriteScope` 实现必须自己写 `==` 与 `hashCode`。
｜ 日期：2026-12-02 ｜ 相关：[0002 本地存储按来源命名空间隔离](0002-source-namespaced-local-storage.md)、
[0003 内容源用能力声明](0003-capability-declared-content-sources.md)、
[0009 「源」是一等对象](0009-derive-content-sources-once-and-read-capabilities.md)、
[多来源程序评估](../multi-source-program.md)

## 背景

多来源评估的 P0-4：`NowaveSessionFence` 出现在**领域接口**的签名里。它只有两个字段
（`userId`、`generation`），却是三件事的合谋：

- 领域层在此宣布「只有 no-wave 后端能服务这个方法」——而领域层的存在理由就是对源中立；
- 每接一个新源，就要给同一批方法并行长出一套签名（或者更糟：伪造一个假的后端 session 去喂旧签名，
  那与 0002 里否决的「伪造 URL 喂 `backendKeyOf`」是同一种掏空）；
- 写操作的「按谁的身份发出去」这件事，被一个跨层复用的具体类型绑死。

评估原文说这片的代价在**测试面**：「presentation 层与 40 个测试文件的适配按接口分片跟进」。
本轮实测下来，真正的成本不在文件数，而在两件事——一是 mock 框架怎么给 `any()` 造兜底值，
二是哪个领域文件其实**读了** fence 的字段。前者决定了改动要不要动 20 多个 mock 站点
（结论：不用，见「后果」），后者决定了 `notion_import_plan.dart` 为什么不能跟着一起改。

## 决策

**领域签名收 `WriteScope`；每个源发自己的 scope，并在自己的数据层把它认回来。**

- `lib/core/content_source/write_scope.dart`：`abstract interface class WriteScope {}`——
  **故意一个成员都没有**。它不是「暂时没想好要放什么」，而是这条边界的形状：领域只传递、不读取。
  也不换成 `Object` 或 `String`：`Object` 任何值都满足，`String` 一个拼错的常量也满足，
  只有名义接口能让「这张票是谁开的」变成一个必须被发出的动作。
- `NowaveSessionFence implements WriteScope`，并加两个收窄入口：`from(scope)` 与
  `fromOrNull(scope)`。实现体里只在这一行把票换成 `NowaveSessionFence`，往下才是
  `userId`/`generation`。外来票抛 `StateError`（不是 `ArgumentError`：这是装配不一致，
  不是用户输入坏了），消息只有一份。
- 守卫用**双向棘轮**（`test/unit/core/content_source_guard_test.dart`）：推进期间领域文件 import
  `nowave_session_fence.dart` 必须落在名单里；名单里的文件若已经不 import 了，测试也失败。
  于是「分片推进」这件事不需要有人记得——列表自己会过期。
- 名单清空之后它换成**硬规则**（同文件，第三片）：`lib/features/**/domain/**` 里出现那个 import
  就是失败。为了让「扫不到」不被当成「通过」，硬规则带一条反向断言：同一个 pattern 在被允许的
  那一层（`/data/`）必须仍然数得出文件——收窄点还在，规则才有东西可守。
- 还加了一条**形状规则**：`lib/` 里每个 `implements WriteScope` 的类必须自己写 `operator ==` 与
  `hashCode`。领域只许比较 scope、不许读 scope，所以「相等」只能由发票的一方定义；漏掉的后果不是
  崩溃而是静默：默认的身份相等会把每次重建重新 mint 的票当成换人，多步流程白白作废。

分片顺序：本 PR 走 `BlogRepository`、`CommentRepository`、`FeaturedShelfRepository`、
`TaxonomyAdminRepository`（它们的领域侧只传递、不读取，且 mock 侧零改动）。

## 否决的方案

- **`WriteScope` 上放 `userId`/`generation` 两个 getter**：这看着更「有用」，但那是替第二个源
  预先把它的身份模型猜成我们的样子——Notion 侧对应的是工作区与连接纪元，把它们的形状取成
  `userId`/`generation` 只是给 no-wave 的字段换个中性名字，领域层仍然在读身份。真要把这两个
  概念上升为跨源概念，得等到有第二个源能验证它（同 0009 否决「先声明没人读的能力位」）。
- **让实现体用协变参数（`save({required NowaveSessionFence fence})` 覆盖 `WriteScope` 版本）**：
  Dart 允许，改动也确实最小；但向下转型就悄悄发生在语言的协变检查里，`TypeError` 的措辞按调用点
  散布，且新实现可以各自决定怎么转。收窄只需要一处、要能带着消息被测试——所以走 `from`。
- **一次把 19 个领域文件全改完**：`blog/domain/notion_import/notion_import_plan.dart` 逐字段读
  `fence.userId`/`fence.generation` 来做计划等价比较。那里要先回答的是「scope 的等价是什么」
  （要不要给 fence 加值相等？加了会不会顺手把别处的身份比较也改成 `==`？），这是另一个决定，
  不该塞进一次「签名中性化」的改动里。其余 14 个同理，各自跟着自己的入口分片走。
  ——那两条问句在第三片各自有了答案，见文末补记 3：加值相等，别处的身份比较**不**跟着改。
- **等真机/第二个源到位再做**：这一片的价值正是让「第二个源」在领域层不需要新签名；等到那时做，
  就是同时改两套调用点。

## 后果

- 4 个仓储接口的领域文件不再 import `core/nowave/`（第三片之后整个 `lib/features/**/domain/**` 不再
  import `NowaveSessionFence`，第四片之后连 `NowaveSessionIdentity` 也没有了——见补记 4）；调用侧
  （presentation、usecase）**一行未改**——
  传 fence 的站点满足 `WriteScope` 参数是向上转型。这是「先加不透明类型、再换签名」这个顺序买到的东西。
- **mock 侧零改动，原因是实测出来的**：`publish_queue_runner_test.dart` 有 20 多个
  `any(named: 'sessionFence')`，按经验这类改动会撞上「mocktail 没注册该类型的兜底值」。
  本轮读了 mocktail 的实现：`registerFallbackValue` 只是把值塞进一个列表，取用时
  `_getFallbackValue<T>()` 用的是 `element is T`——是 **is-a**，不是精确类型键。
  于是既有的 `registerFallbackValue(const NowaveSessionFence(...))` 天然满足
  `T == WriteScope`。留在这里是给下一轮省一次「先猜框架行为」的循环；但它不是承诺：
  若哪天 mocktail 改成按精确类型取兜底值，这 20 多个站点会一起红，而不是悄悄放宽匹配。
- `from`/`fromOrNull` 现在是**唯一**收窄点，`test/unit/core/write_scope_test.dart` 钉住三件事：
  `implements` 的名义关系成立、外来票被拒且消息可读、`null` 仍然是「没捕获到写身份」而不是错误
  （`BlogRepository` 的可空参数就是靠这个分支走未认证上传的，收窄不许把它变成异常）。
- 等第二个源真的调用这些领域方法时，`from` 里那句抛错必须改成一个**决定**（按能力路由，或让
  调用方选实现）。这一点写在 `from` 的文档注释里；棘轮保证领域侧不会先偷偷长出第二个版本。
- 未验证：本轮无 Dart SDK 可用，`flutter analyze`/`flutter test`/`dart format` 全部依赖 CI；
  「mock 侧零改动」这一条也是 CI 的 `flutter test` 判定，不是本地跑出来的。

## 补记：第二片落地的两件事（2026-12-03）

**分片边界由「谁实现这个接口」决定，不由「谁出现这个类型名」决定。** 原计划把四个 usecase 与
`notion_image_upload.dart` 放在同一片（都只是透传）。读代码后拆开：usecase 的 params 字段一旦改成
`WriteScope`，它转手调用的那个接口就必须先接受 `WriteScope`，否则是向下转型——所以 `EditUserParams`
必须跟着 `UserRepository` 走，而不是跟着「改动大小」走；`NotionImageUploader` 把 fence 存成字段并
交给 `NotionImportRepository`，就与那个接口绑成同一个改动单元，而该接口又把值交给 plan 去读，于是
Notion 四个文件整体留到「scope 的等价是什么」有答案为止。名单从 15 缩到 4，剩的都是这一组。

**棘轮的第二条：不看 fence，看 `core/nowave/` 的一切。** 只盯一个文件名，规则就只是关于那个文件的。
把扫描扩到整个 `core/nowave/`（fence 自己那条名单除外，避免同一文件被两条规则重复计数）之后，第一个
被逮到的就是文档里没有的：`lib/features/blog/domain/usecases/comment.dart` 的 `CreateComment` 持有
`NowaveSessionIdentity`——`comment_bloc` 靠它订 `identityChanges`、在每个 await 之后比
`activeUserId`/`sessionGeneration`。这是**读**，不是透传，处理方式与 plan 那条一样：不就地发明
`SessionEpoch` 之类的跨源名字（ADR 0009 否决过给没有第二个源的概念取名），而是进第二条名单、写明
理由与出路（把 identity 在装配点直接交给 bloc，让 usecase 忘掉它）。名单本身仍是双向的：新增会红，
清掉不删也会红，而 `seen` 非空那条断言保证「扫不到」不会被当成「通过」。

## 补记 3：Notion 组落地，以及它要的那个决定（2026-12-04）

前两片把「只透传」的都清完了，剩下的 4 个文件不是透传：`NotionImportPlan` 要回答「这张票还是不是
我预览时那张」。所以这一片的正文不是改签名，而是回答 ADR 一开始问的那句「scope 的等价是什么」。

**答案：值相等，而且只在发票那一层定义。** `NowaveSessionFence` 加了 `operator ==` / `hashCode`
（两个字段都比），类本身改成 `final class`——不 final 的话 `other is NowaveSessionFence` 就会让一个
带额外状态的子类与一张干净的票相等，而「身份快照被子类加料」正是这个类型最不该有的事。为什么不是
别的两种做法：

- **在 `WriteScope` 上放一个 `sameScope(Object)` 之类的方法**：那是把「什么算同一张票」写成跨源算法,
  第二个源实现它时仍然要读自己的字段——领域只是换了个姿势读身份，0010 的整条理由会绕回来。
- **让 plan 继续存 `NowaveSessionFence`**（把它当 Notion 功能内部的例外）：那 4 个文件里的另外 3 个
  仍然得 import 源类型才能把值喂给它，棘轮就得给一个功能领域文件开永久豁免；而 plan 存 `Object`
  再 `as` 回去等于把协变参数那条否决的理由重犯一遍。
- **别处也一起改成 `==`**（例如 `comment_event.dart` 的 `props` 现在逐字段列
  `fence?.userId, fence?.generation`）：值相等让那种写法**变成**等价的，但它读的是 presentation 层
  自己的字段、与「领域能不能读 scope」无关，顺手统一只会把一片收口做成一片重构。它留给
  `comment.dart` 那条接线一起收（见下）。

`==` 不是纯为 plan 加的：fence 在每个读 session 的地方重新 mint（`EditorNotionCoordinator` 每次
开表就用 `userId`/`generation` 组一张），身份相等会把「父级重建」读成「换人」，于是预览白丢。测试
里那条 `reminted` 断言刻意从 `_fence` 的字段**运行时**取值——写成 `const` 会被规范化成同一个对象，
身份比较也能过，那条测试就什么都没了。

**顺带清掉的一条：plan 自己那句 `fence.userId.isEmpty`。** 领域文件不能读 scope，所以它要么搬进
`WriteScope` 的 getter（否决，见上），要么删。查了实现才敢删：`NowaveApiClient.postJsonForViewerOnce`
在建请求**之前**就跑 `matches()`，其中一条就是 `expectedUserId.isNotEmpty`，`_request` 里的
`_requireSessionFence` 同样拒空 `userId`——而 plan 只可能从这两个调用返回的响应里 mint。原来的检查
因此在 app 里根本到不了；`test/unit/blog/notion_import_test.dart` 里新增的那条测试钉的是**边界**给出
的 `auth.sessionChanged`，不是请求数——检查在请求之前，请求数两种情况都是 0，分不出对错（上一轮
`message_scope_guard_test` 就是栽在这个假设上）。

**当时还剩什么。** `comment.dart` 的 `CreateComment` 仍持 `NowaveSessionIdentity`（fence 之外的第二条
名单）。它不是透传，是**读**，出路是接线而不是取名——这条在下一片做掉了，见补记 4；当时它留在这里，
是因为「先换类型、以后再说接线」会让那条名单变成永久豁免。

**未验证：无本地 Dart SDK，`flutter analyze` / `flutter test` / `dart format` 全部依赖 CI**；上面的
「检查在请求之前」是读 `nowave_api_client.dart` 的实现得出的，不是跑出来的。

## 补记 4：接线落地，两条棘轮合成一条硬规则（2026-12-05）

`CreateComment` 那个字段从来不是它自己要用的：全仓只有一处读它——`CommentBloc` 构造式的
`sessionIdentity ?? createComment.sessionIdentity`。也就是说，**领域签名里多出来的一个 no-wave 类型，
存在的唯一理由是给 presentation 层当邮差**。所以这一片没有任何新抽象：

- `lib/di/core_module.dart` 多一条注册：`registerLazySingleton<NowaveSessionIdentity>(() => identity)`，
  其中 `identity = context.sessionManager`。**同一个对象**，两个键——照 `ReadingHistoryStore`→`ReadingMarks`
  那条先例，并在 `app_modules_test.dart` 里用 `identical(...)` 钉住：如果这两条各自 `new` 一个源，
  「身份变了」就会有两个不同的 `identityChanges` 流，bloc 订的那个与实际在换的那个可以错开。
- `lib/router/app_router.dart` 的 viewer 路由把 `serviceLocator<NowaveSessionIdentity>()` 交给 bloc，
  这与同一份路由里三条 `serviceLocator<NowaveSessionManager>()`（改密码 / 改邮箱 / 邮箱验证三页）
  的硬取写法一致。**这里是硬取，不是 `tryGet`**：local-only 启动走的是 `lib/router/local_only_router.dart`，那条路
  由 `registerLocalOnlyModules` 装配，本来既不注册 comments 三个 usecase 也不注册 session；因此
  「缺注册就该响亮地炸」在这一层已经由 `local_only_modules_test.dart` 逐类型钉住（本片把
  `NowaveSessionIdentity` 补成第四行）。
- `CreateComment` 只剩 `commentRepository`，`comment.dart` 不再 import `core/nowave/`；
  `comments_module.dart` 的 usecase 工厂少一个实参。
- bloc 的 `sessionIdentity` 仍可空，且**没有**顺手改成必填：null 是这条链上真实存在过的状态
  （`captureFence()` 返回 null → 写入被 `Failure.auth` 拒掉，绝不发出无归属的写）。必填会让「装配点忘了
  给」变成编译错，但那本来就由路由的硬取负责；把可空分支删掉反而要动 `comment_edit_dialog` 的 `?.`
  与一片 mock，收益不抵代价。这一点写在构造式的文档注释里。

守卫那边因此**合并**：原来两条名单（fence 一条、`core/nowave/` 其余一条）变成一条——`domain/` 里出现
`import 'package:belog/core/nowave/` 的任意一行即失败，带行号；同时保留活性控制（同一 pattern 在
`/data/` 层必须仍数得出 >5 个文件，实测 27），以及三条匹配指纹：fence 与 `session_identity` 都要匹配上，
`core/content_source/write_scope.dart` **不得**匹配（领域层正是靠它拿 `WriteScope`，误伤等于把收口后的
形状整体禁掉）。`_nowaveImport` 那条「负向前瞻排除 fence」的正则随之删除——它存在的唯一理由就是让两条
名单不重复计数。

**未验证：无本地 Dart SDK，analyze/test/format 仍以 CI 为准**。「local-only 不会走到这条路由」是读
`local_only_router.dart` 与 `route_paths.dart`（`/local/article/:id`）得到的，并有
`test/unit/di/local_only_modules_test.dart` 的四条 `isRegistered` 断言背书；真机上 local-only 与
no-wave 两种启动各自打开一篇文章，本轮没有跑。
