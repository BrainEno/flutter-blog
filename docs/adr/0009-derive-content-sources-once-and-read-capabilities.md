# 0009 「源」是一等对象：注册表给能力与命名空间，启动模式不再被比较

> 状态：active ｜ 类别：draft ｜ 最后核对：2026-12-06 @ e61d3df

本决策：proposed（只有「注册表 + 能力消费」这段已落地）｜ 日期：2026-12-01 ｜
相关：[0003 内容源用能力声明](0003-capability-declared-content-sources.md)、
[0002 本地存储按来源命名空间](0002-source-namespaced-local-storage.md)

## 背景

`docs/multi-source-program.md` §一 把「『内容源』这个概念」列为**不存在**，而
§三 A 的第 4、5 条要的就是它。当时的事实是：`StartupMode`（`lib/boot/startup_mode.dart`）
只回答「编译期有没有 `API_BASE_URL`」，然后每个消费者各自把它翻译回自己想要的东西：

- `lib/boot/boot_sequence.dart` 用它决定要不要恢复会话、同步阅读字号；
- `lib/boot/no_wave_boot_app.dart` 用它决定要不要转发 no-wave 的 bloc providers；
- 六个 `lib/features/blog/data/datasources/sqlite_*.dart` 各自调
  `backendKeyOf(apiBaseUrl)` 算出自己那一份命名空间。

这三处都不是「模式」问题，而是「这个源能不能做这件事」问题。把它们写成模式比较，代价在
第二、第三个远端源出现时才付：`if (mode == StartupMode.localOnly)` 会散落在十几个文件里，
每加一个源都要重找一遍——正是 0003 否决 `if (isNotion)` 的那个形状，只是换了个变量名。

## 决策

1. `lib/core/content_source/` 成为唯一的「源」层：`ContentSourceId`（带稳定 wire name）、
   `ContentSourceCapabilities`（一能力一布尔）、`ContentSource`（id + namespace + 能力 +
   可选 origin）、`ContentSourceRegistry`。
2. 注册表**只由组合根派生**：`registerContentSources(locator, apiOrigin: uri)`，输入就是
   已经解析过的 origin。它不读环境变量、不做二次解析，所以「解析失败」仍旧在
   `parseApiBaseUrlSetting` 抛出，永不出半个远端源。
3. 消费者问能力，不问模式：`registry.requiresSessionRestore`（boot_sequence）、
   `registry.providesRemoteRoutes`（no_wave_boot_app）。行为逐字节不变——这两处原来就是
   「有没有远端源」的同义反复。
4. 命名空间是源的数据：`ContentSource.namespace`，而**推导本身也归源层所有**——
   `nowaveNamespaceFor` 是 `backendKeyOf` 在 `lib/` 里唯一的门（六个 `sqlite_*` 数据源
   改为经它取值，守卫见 `content_source_guard_test.dart`）。远端用 `backendKeyOf(origin)`（与
   磁盘上现有值恒等，`content_source_registry_test.dart` 钉死了这四个 origin 的字符串），
   本机库用常量 `local`，两者不可能相撞。
5. `test/unit/core/content_source_guard_test.dart` 两条守卫：`lib/` 里除模式本身与
   装配层（`lib/di/`、组合根）外**不得**出现 `[!=]= StartupMode.`；能力位必须在 `lib/`
   有读者，否则不许声明。

## 否决的方案

- **能力探测做成运行时试探**（0003 已否决，这里补一条实测理由）：注册表是启动期一次性
  构造，任何网络试探都会把「源有没有评论」变成首帧延迟的一部分。
- **把 `StartupMode` 直接删掉、只留注册表**：模式还承担「present-but-invalid origin 不算
  local launch」这条语义（`startupModeFor` 的文档写明了它不降级），而注册表刻意不参与
  解析。删掉它会把那条例外的归属挪到一个刻意不做决定的对象上。等 §三 B.9 定案（构建期
  选源 vs 运行时切源）再合并不迟。
- **一次把六个 store 改成接收 namespace**：这是 P0-1 的下半段，改的是六个构造签名加
  它们的测试固件，混进本 PR 会让「无行为变化」这条不再可核。先把恒等式钉住，下一轮改。
  （已改，2026-12-02；顺带发现**第七个** store 自己抄了一份推导，见 ADR 0002 的后果一节。
  本条否决的不是改动本身，而是「先钉恒等式、再动签名」这个顺序——它让抄本无处可藏这件事
  变成守卫的责任，而不是某个人的记性。）
- **先声明 `comments/likes/follows/trash/serverSearch/mediaUpload` 六个位**：0003 的后果
  一节说「加了没人读的能力位会长期存在」。所以本 PR 只声明**有读者的那两个**，其余随各自
  入口同 PR 落地，由守卫强制这个顺序。

## 后果

- 能力位的字段名从这一刻起是契约：改名等于同时改 boot 侧的读法与守卫。
- 加第三个源 = 一个 `ContentSourceId` 值 + 一份能力声明 + 注册它的那一行；不需要动
  `lib/features/**` 与 `lib/boot/**`（守卫证明没有别处读模式）。
- `ContentSourceRegistry.describe()` 是给日志与诊断报告用的那一行；它只含 origin，
  不含凭据。用户可见的那一行也接上了（`ContentSourceStatus` +
  `lib/features/local_library/presentation/local_library_source_line.dart`，本机库列表
  顶部）：它把后端**按 namespace 报出来**，因为「哪个后端」对本地行而言就是这个键值，
  不是谁起的显示名。它**不**探测可达性——那是一条会被读成「保存状态」的实时问题，
  与 ADR 0007 拒绝在启动屏上显示忙状态同理。可见层接在**三个** router builder 上（列表、
  新文章、既有文章）：参数留了默认值，但默认值只在 Local-only 的装配里是完整的真话，所以
  每个装配点都要自己传，渲染测试逐个路由检查。P1-3 剩下的「切源不丢正在编辑的内容」
  那条用例仍未写。同一行也已进入编辑器与诊断报告首段（12-01 续）。
- 状态标 proposed：`§三 B.8/B.9`（运行时切源 vs 构建期选源）没有定案，注册表先按
  「启动期一次决定」实现；若 owner 选运行时切源，改的是注册表的构造时机与重新注册
  （`GetIt` 的 `allowReassignment`），接口与守卫不变。

## 补记：装配也是注册表的投影（2026-12-06）

正文说的「注册表给能力与命名空间」管的是**读侧**；这一片补上写侧的那一半：**有哪些仓储**也从注册表
投影出来，不再由组合根数第二遍。

- `lib/di/content_source_modules.dart` 是一张 `const` 表，13 行，每行 =（一个源、一个功能名、
  一个形状）。设备半边是 `deviceModulesFor(那个注册表)`，远端半边是
  `remoteModulesFor(那个注册表)`——两处都不再自己列功能。`registerDeviceModules` /
  `registerRemoteModules` 的 `modules` 因此从默认参数变成必填：调用方必须说出「我为哪些源装配」。
- **为什么两个形状都要在表里。** `withContext` 收 `DependencyContext`，`withDatabase` 只收打开的
  `AppDatabase`——离线那次启动手里只有后者。一行 Local 模块若只声明前者，就是「有后端时存在、
  离线时消失」的功能，而这正是本程序要禁止的那句话。所以守卫（`test/unit/di/`
  `content_source_modules_test.dart`）钉三件事：`withDatabase` 存在**当且仅当**该行的源是 Local；
  表里两种行都必须在（否则前一条是空话）；投影出来的名字表对两次启动各自完整。
- **顺带拆掉一处越界。** `registerCoreModule` 过去内联调用 `registerAppPreferences`，等于组合根里
  藏着第二个设备功能的清单；现在它进了表（Local 行），core 模块只注册 core 的东西。
- **为什么这一步不需要动领域签名。** 当初排到 P0-4 之后的理由是「领域仓储签名里还带着
  `NowaveSessionFence`」——那是按**仓储**装配的看法。投影的单位是**模块**，不是签名：Local 的两行
  本来就不需要票，no-wave 的十行照常从 context 取。ADR 0010 关掉之后这个耦合已经清零，两边都不欠
  对方了。
- **注册表多了一个返回口。** `registerContentSources` 现在把 `ContentSourceRegistry` 交回调用方，
  `init_dependencies.dart` 拿它去装配；组合根里只此一处决定「有哪些源」，`uri == null` 那个分支只
  决定「要不要接 HTTP 与会话」，不再决定功能集合。`ContentSourceRegistry.localOnlyLaunch` 是这个
  形状的常量值，测试用它，不必再编一个假 origin。
- 表仍然是手写的：加一个源要在 `ContentSourceId` 加值、在这里加行。**没有**做的是「模块自己声明
  属于哪个源」的注解式方案——Dart 没有那种元数据，硬做就会变成一个注册期才报的查找表，而表在编译期
  就能被守卫扫。

## 补记二：形状即容器（2026-12-06，ADR 0012 实施）

ADR 0012 落地之后，这张表多出第二个维度：**形状说明模块住在哪个容器里**。

- `withDatabase` 的行是**设备半边**，登记在根容器（`registerDeviceModules`）。它们不依赖 origin：
  主题、语言、本机库、阅读器自己的选择、编辑器未落盘缓冲的登记表，都是这台设备的事，换后端不动
  它们。`withContext` 的行是**远端半边**，登记在一个可丢弃的子作用域（GetIt 的 scope，
  `lib/di/remote_scope.dart`）里；切换时整体释放并按新 origin 重建。
- **为什么远端半边必须是一个可丢弃的作用域，而不是「重建整个容器」。** 远端半边里的每个带命名
  空间的 store（ADR 0002）都按 origin 分行：不跟着重建，新后端就会在自己的名下读到旧后端的行。
  会话、客户端与登录用户也必须跟着走——切换之后屏幕上不能还留着已经失效的账号。反过来，设备半边
  必须留下：重建整个容器会把本机库和阅读器偏好也换掉，而它们与后端无关。
- **守卫多了一条。** 一行必须**恰好**有一个形状，且形状要与它的源一致：两行形状会让模块被登记
  两次（一次在每个容器里），零行形状是「哪次启动都不存在」的功能。
- **注册表的远端条目现在是可替换的。** `ContentSourceRegistry.replaceRemoteOrigin` 与启动时走的是
  同一个派生函数（`nowaveContentSource`），所以「来源行印出来的 namespace」与「新 store 写下去的
  namespace」不会各说各话；设备条目不动。
