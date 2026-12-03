# 0010 领域签名收不透明的 WriteScope，源的 session 类型留在源自己的数据层

> 状态：active ｜ 最后核对：2026-12-03 @ 7e68b94

本决策：accepted（两段已落地：9 个仓储接口 + 6 个只透传的 usecase；名单里剩 4 个 Notion 领域
文件，另有一条本 ADR 的扫描扩宽后新逮到的债，见文末补记）｜ 日期：2026-12-02 ｜ 相关：[0002 本地存储按来源命名空间隔离](0002-source-namespaced-local-storage.md)、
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
- 守卫用**双向棘轮**（`test/unit/core/content_source_guard_test.dart`）：领域文件 import
  `nowave_session_fence.dart` 必须落在名单里；名单里的文件若已经不 import 了，测试也失败。
  于是「分片推进」这件事不需要有人记得——列表自己会过期。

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
- **等真机/第二个源到位再做**：这一片的价值正是让「第二个源」在领域层不需要新签名；等到那时做，
  就是同时改两套调用点。

## 后果

- 4 个仓储接口的领域文件不再 import `core/nowave/`；调用侧（presentation、usecase）**一行未改**——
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
被逮到的就是文档里没有的：`lib/features/blog/domain/usecase/comment.dart` 的 `CreateComment` 持有
`NowaveSessionIdentity`——`comment_bloc` 靠它订 `identityChanges`、在每个 await 之后比
`activeUserId`/`sessionGeneration`。这是**读**，不是透传，处理方式与 plan 那条一样：不就地发明
`SessionEpoch` 之类的跨源名字（ADR 0009 否决过给没有第二个源的概念取名），而是进第二条名单、写明
理由与出路（把 identity 在装配点直接交给 bloc，让 usecase 忘掉它）。名单本身仍是双向的：新增会红，
清掉不删也会红，而 `seen` 非空那条断言保证「扫不到」不会被当成「通过」。
