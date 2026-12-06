# 0007 启动时先探一次存储，把「被占用」与「配置坏了」分开处理

> 状态：active ｜ 类别：draft ｜ 最后核对：2026-11-30 @ 09907d0

本决策：proposed ｜ 日期：2026-11-30 ｜ 相关：
[0004 本地优先启动与认证隔离](0004-local-first-startup-and-auth-isolation.md)、
[0006 版本戳进迁移事务与真实并发打开](0006-version-stamp-in-transaction-and-real-concurrent-openers.md)、
[SQLite 存储](../sqlite-storage.md)

## 背景

0006 把"两个窗口抢同一份 SQLite 文件"从推断变成被测过的事实：迁移是一次 `BEGIN IMMEDIATE`，排队的一方
要么等到，要么在 `busy_timeout = 5000` 用尽后干净地报 SQLITE_BUSY。这一轮处理的是**报完之后**。

`lib/init_dependencies.dart` 用 `AppDatabase.open(file)` 打开本地库，而 drift 的
`NativeDatabase.createInBackground` 把开 isolate、打开文件、跑迁移全部推迟到第一条语句。所以那句 `await`
几乎不可能失败——它返回的是一个还没打开任何东西的句柄。两件事跟着错位：真出错时报错落在第一个查库的页面上，
而唯一还在看启动错误的 `NoWaveBootApp` 只有一块屏可渲染，那块屏写死了「你的配置坏了 → 复制
`env.example.json`」。于是"另一个窗口的迁移还占着写锁"这种**会自己好**的暂时状态，被当成安装坏了来汇报；
用户照提示做完，重启，撞上同一把锁。

## 决定

1. **启动路径主动探一次。** `AppDatabase.ensureReady()` 就是一条 `SELECT 1`，把"第一条语句"搬到还能解释
   它的地方。没有这一步，后面两条都无从触发。
2. **只重试 busy。** `AppDatabase.openForLaunch` = 探针 + `retryWhileDatabaseBusy`。判定读的是**错误文本**
   （`isDatabaseBusy`：`database is locked`、`SQLITE_BUSY`、`code: 5)`、`code: 6)`）：错误跨 isolate 边界回来
   时被 drift 重新包过一层，类型信息留不下来；而按 `SqliteException` 判会把 `package:sqlite3` 拖进
   `lib/core/storage`，那个目录的 Flutter-free 约定由分层测试守着。永久错误（`unable to open database file`、
   `already exists`、写满磁盘）一次都不重试——多跑三次只是把坏消息推迟。
3. **放弃的那一次要先关句柄。** 一次迁移失败的句柄仍持有这个文件；不关掉它，下一次重试就是在等自己——
   这正是 0006 里那条"isolate 不退出、`Isolate.run` 永不返回"的同一形状。`close()` 自己也可能抛，所以包起来、
   记日志，往上重抛的仍是**启动错误**，不是清理过程的噪音。
4. **重试预算按"净更快"选，不按"更耐心"选。** 启动用 `AppDurations.storageLaunchProbeTimeout = 750ms`
   的短探针、最多 4 次 60ms 起倍增封顶的退避，总等待**短于**今天那一次 5000ms 的 `busy_timeout`：多买几次
   机会，不多花一秒。生产 `AppDatabase.open` 的 5 秒不动，只有启动路径改短——迁移本身就是一次事务，锁早晚
   会放，短探针要抓的就是这"早晚"里的大部分。探针与正式值之间要补一句：`busy_timeout` 是**按连接**生效的，
   而 `openForLaunch` 返回的句柄就是整个会话要用的那一个——所以探完之后立刻 `useRuntimeBusyTimeout()` 把它写回
   5000，否则"让启动快一点"会变成"之后每一次写入都提前放弃"。
   这条预算买的是什么，CI 上跑出来的比设计稿准：锁还握着时**最先抛的是 `setup` 里的
   `PRAGMA journal_mode = WAL`**，而那条 PRAGMA 不吃 `busy_timeout`——它当场就失败，于是五次探针能在几毫秒内
   连着跑完。换句话说：查询/迁移阶段的等锁由**探针超时**盖住，setup 阶段的立刻失败只能由**重试之间的退避**盖住，
   两段各管一头。所以退避不是"礼貌"，是这条路径上真正起作用的那一半；短探针因此不会把启动拖慢，却也不会
   单独撑起整个覆盖。
5. **分类放在启动层，不在视图里。** `NoWaveBootApp` 用 `isDatabaseBusy` 决定 `StartupFailureApp.storageBusy`：
   占用时标题从「无法启动」换成「存储暂时繁忙」，正文说清是另一个窗口占着数据文件，再给一个 `重试 · Retry`
   按钮（按下重跑 boot）；配置错误时原文一字不改、也不给按钮——按了也一样坏的东西不该画成可点。标题也要换是
   后来补的：一次几百毫秒就能过去的等待被写成「无法启动」，用户读到的仍然是"这台机器上的 app 坏了"，正文再
   准确也压不住那行大字。视图因此不认识 SQLite 的错误文本，重试与提示不可能
   对"什么算暂时"各说一套。
6. **文档门禁从"版本号对不对"深化成"逐版对不对"。** `tool/ci/check_doc_claims.sh` 现在把 `onUpgrade` 里的每个
   `if (from < N)` 与 `docs/sqlite-storage.md` 版本表的行号逐个比对：步骤没有行 → 拒；行没有步骤 → 必须写
   `dropped in vN` 且那个 N 得是真步骤（v14–v16 对 v22 就是这一条），否则拒；重复行拒；表里不写 v1 基线拒；
   步骤号越出 `2..schemaVersion` 拒；步内 `// vN` 注释与其所在步骤不符拒。两个方向故意不对称：阶梯是跑的，
   所以它经过的每一版都必须有说明；文档可以留一个没有步骤的行，但留着的代价是把理由写进那一行。

## 已否决的方案

- **共用 `retryOnConnectionClosed`**：那是一条 HTTP 形状的谓词（连接重置类），放进存储层方向反了，还会把
  `package:http` 带进 `lib/core/storage`。真正重复的只有四行退避算术，是有意重复的，理由写在
  `database_busy_retry.dart` 里。
- **只改文案、不加探针**：`init_dependencies` 那句 `await` 不会失败，分支永远走不到，测试就只能手写
  `storageBusy: true` 来让自己通过——那是给一个够不着的代码路径拍照片。
- **把 busy 当永久错误、只给一句更准的提示**：误导确实消除了，但代价是把一次两三百毫秒就能过去的等待固定
  变成一次用户可见的失败。
- **顺手修 0006 留下的"旧文件号码停在 v2 及以下"那类残局**（本轮提过的选项 A）：那要动迁移语义，超出"把
  错误说清楚"的范围，不在这条决策里。

## 后果

- `lib/` 里除 `app_database.dart` 自己以外不许出现 `AppDatabase.open(`（`test/unit/storage/
  database_busy_retry_test.dart` 里有一条源码扫描）。绕过 `openForLaunch` 的打开会把启动期错误推到某个页面上，
  而那一层将来还会加东西。
- 启动多一条 `SELECT 1` 与一条 `PRAGMA busy_timeout`：本地文件上是几毫秒，换来的是错误落在能解释它的地方。
  `AppDurations` 因此多了三个存储常量（5 s / 750 ms / 60 ms），启动等多久第一次成为写得出来的东西，而不是
  埋在 `setup` 里的一句 SQL。
- **本轮全部改动都没在这个沙箱里跑过 Dart**（没有可用的 Flutter/Dart 工具链，CI 是第一次执行）：真机双窗口
  下重试是否真能在几百毫秒内赶上锁被放开，只有 CI 的 `test/concurrency/` 两条用例算半个证据——而且第一轮
  CI 就把"等得起"的那条跑红了：夹具当时把 `initialDelay` 设成 0，六次重试挤在几毫秒内跑完，够不到占锁方
  200 ms 后的提交。改法不是把断言放宽，是让重试**真的隔开了等**（50 ms 起），因为上面那段机制说的就是间隔本身。widget 侧刻意
  不断言动画收尾——`NoWaveSplashScreen` 的周期 ticker 让 `pumpAndSettle` 挂住，所以那条用例只钉"boot 又跑了
  一次、报错页下去、幕布回来"。
- 门禁**看不见**的东西也值得记：它比的是号码，不是内容。改文档时正好抓到一处内容错位——版本表的 v3/v4 与
  阶梯正文对调（`from < 3` 建的是 `reading_history`，`from < 4` 是那条"只加索引"的空步骤，表格把两者写反了），
  旁证是 `docs/architecture.md` 的「v4 数据库迁移仅添加对应索引」。号码对等照样通过、内容却是错的：逐版本
  比对能把"漏一行、多一行、指向不存在的版本"变成红，"描述写错"仍然只能靠人读。
