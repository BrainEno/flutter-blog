# 0006 版本戳进迁移事务，并发打开用真实连接验证

> 状态：active ｜ 最后核对：2026-11-30 @ 5f66205

本决策：proposed ｜ 日期：2026-11-30 ｜ 相关：
[0005 本地写入的原子性与「为什么被拒」的区分](0005-local-write-atomicity-and-conflict-reporting.md)、
[SQLite 存储](../sqlite-storage.md)

## 背景

第 10 轮把整条迁移包进一个事务，并在交付报告里留了两条"本轮没解决"的风险。这一轮先去查证它们，
结果一真一假：

- **「drift 的 `transaction()` 是 deferred-BEGIN，跨进程能看到中间态」——不成立。** drift 2.35 的
  sqlite3 执行器把 `transactionDelegate` 覆盖成
  `NoTransactionDelegate(start: 'BEGIN IMMEDIATE')`（`drift/lib/src/sqlite3/database.dart`），源码里的
  注释正是"没有只读事务，所以尽早取写锁，避免多个连接打开同一个库时事务第一条语句互相争用"。
  也就是说迁移从第一条语句起就持着写锁，别的连接只能等；`AppDatabase.open` 的 `setup` 又给了它
  `PRAGMA busy_timeout = 5000`，等不到就报 SQLITE_BUSY 打开失败。
- **「表结构与 `user_version` 是两个提交点」——成立。** `_runMigrations`
  （`drift/lib/src/runtime/executor/helpers/engines.dart`）先跑 `beforeOpen`，回来之后才
  `setSchemaVersion(currentVersion)`。中间被杀掉，文件就是「已经是 23 的形状、还挂着 16 的号」。
  后果不是损坏——每一步都可重跑，这正是第 10 轮要求的前提——而是下一次启动对着已建好的 schema
  把整段阶梯重放一遍，且在这段时间里"这个库是几版"对任何别的连接都是假答案。

顺带一条本轮才承认的事实：上一轮写"两个真进程的锁竞态无法在 `flutter test` 里复现"也过于悲观。
SQLite 的锁按打开的句柄计，同进程内两个句柄、或两个 isolate，争的就是同一把真锁；能把这句写进
测试，就不该只写在报告里。

## 决定

1. **`user_version` 由迁移事务自己写。** `onCreate`/`onUpgrade` 的最后一条语句是
   `PRAGMA user_version = $schemaVersion`（`_stampUserVersion`）。SQLite 把这个值存在数据库头页，
   因此它随事务一起提交或回滚；drift 随后再写一次同样的数字，是无操作。
2. **并发打开用真连接测，不再用「重开句柄」替代。** `LocalTestDatabase.openLikeTheApp()` 走生产的
   `AppDatabase.open`（WAL + `busy_timeout = 5000`），`test/concurrency/local_migration_contention_test.dart`
   让两个句柄与两个 isolate 争同一个文件：被挡住的一方只能等到或报 SQLITE_BUSY，两种结局都不许留下
   「新形状 + 旧版本」的文件；另一条连接的 CAS 必须看到赢家写下的 revision。
3. **文档里的版本号由门禁看住。** `tool/ci/check_doc_claims.sh` 现在把
   `docs/sqlite-storage.md` 的句子（`` `schemaVersion` is N ``）与版本表的最大行号一起对着
   `AppDatabase` 里的数字比。存储文档此前整整一轮停在 22，而 CI 全绿——这类漂移不该靠人记得去核。

## 否决的方案

- **把 `PRAGMA user_version` 写在建表之前**：失败时它同样被回滚，但成功路径上"版本号已新、表还没建完"
  的窗口被挪到了前面。窗口没有消失，只是搬家。
- **在 `beforeOpen` 里自己发 `BEGIN IMMEDIATE`、绕开 drift 的 `transaction()`**：drift 已经是
  `BEGIN IMMEDIATE` 了；绕开只会多出一套要自己负责的回滚与嵌套计数，换来的保护是零。
- **`PRAGMA locking_mode = EXCLUSIVE`**：确实挡得住别的连接，代价是自己退出后文件仍被锁着，
  第二个连接（后台 isolate、以及同一份测试）连读都读不到。用可用性换一个已经由事务给出的保证。
- **为了让测试能"杀进程"而引入进程启动器**（`Process.start` + 一个可执行入口）：`flutter test` 跑在
  `flutter_tester` 里，`Platform.resolvedExecutable` 不是能喂 `.dart` 脚本的 Dart VM。为一个断言去
  造一套基础设施，换来的是只在 CI 上成立的测试。
- **把有界清除做成默认行为**（`commit()` 总是只清到某个时刻）：既有契约
  （`test/unit/local_library/local_article_repository_impl_test.dart`）说的是"成功后缓冲区不再挡路"，
  把默认改成"也许留着"会让所有不知道这一层的调用方默默承担残留。边界因此是**可选**的，只有确实知道
  自己吸收了哪个缓冲的调用方（编辑器）才传。

## 后果

- 迁移的提交点从两个变成一个：文件或旧或新，不再有"新 schema 挂旧版本号"的中间态，也就没有白跑的
  重放；代价是 `AppDatabase` 里多一条与 drift 重复的写，注释已写明它为何是空操作。
- 上一轮报告里"跨进程原子性未解决"这条**作废**：事务本就是 `BEGIN IMMEDIATE`；本轮把它变成被测过的事实，
  并把文档与代码的矛盾改正。仍**未**覆盖的是杀死一个持有未提交事务的连接——丢掉句柄只会让锁在本进程里
  继续被持有，与进程死亡恰好相反；断电与磁盘半写也照旧在套件之外。
- `test/concurrency/` 用真文件与 WAL，比同目录其它单元测试慢，且两个句柄不能同时在飞；夹具里那圈
  `LocalTestDatabase._bounded` 的 30 秒界限因此继续保留。
- `docs/sqlite-storage.md` 的版本号与版本表现在是 CI 检查项，改 `schemaVersion` 而不同步文档会直接变红。
