# 0006 版本戳进迁移事务，并发打开用真实连接验证

> 状态：active ｜ 类别：draft ｜ 最后核对：2026-11-30 @ 5f66205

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

**而并发一被测出来，就爆出一个比上面两条都严重的问题。** 两个 isolate 同时首开一份 v6 文件时，
落后的一方在 `BEGIN IMMEDIATE` 上排队，等到赢家提交才继续——可它手里的 `from` 是**抢锁之前**读到的
6。落后的号码不会让整段阶梯重跑，只会让**它之上**的那些步骤跑一遍，所以杀伤面随号码而变。停在 v6 的
文件（本轮 CI 上真实出现的形态）走 v7..v23：

- `from < 7` 把已经带 `backend`/`summary`/`accessed_at`/`article_revision` 的表改名成 `blog_cache_v6`，
  按 v7 之前的 12 列清单建新表、复制、删掉源表。**不报错，只是把 v17..v21 加过的列值安静地抹掉**：
  离线条目失去归属命名空间，摘要与阅读进度归零，乐观并发计数器消失；
- 紧接着 `from < 8` 的裸 `CREATE TABLE publish_queue` 抛 `table publish_queue already exists`，整个
  打开失败——CI 报的就是这一条。

顺序要反过来读一遍：**是后面那步的抛错回滚了前面那步的破坏**。那批行还在，是 v8 的意外兜底，不是设计。
号码停在 v2 及以下时，`from < 3` 的裸 `CREATE TABLE reading_history` 是同类的另一种抛法。

第 10 轮"每一步都要能重跑"那条前提，在这个形态下并不成立：它验的是版本戳正确时的重开（那时 drift
根本不调用 `onUpgrade`），不是号码落后时的重放。

## 决定

1. **`user_version` 由迁移事务自己写。** `onCreate`/`onUpgrade` 的最后一条语句是
   `PRAGMA user_version = $schemaVersion`（`_stampUserVersion`）。SQLite 把这个值存在数据库头页，
   因此它随事务一起提交或回滚；drift 随后再写一次同样的数字，是无操作。
2. **并发打开用真连接测，不再用「重开句柄」替代。** `LocalTestDatabase.openLikeTheApp()` 走生产的
   `AppDatabase.open`（WAL + `busy_timeout = 5000`），`test/concurrency/local_migration_contention_test.dart`
   让两个句柄与两个 isolate 争同一个文件：被挡住的一方只能等到或报 SQLITE_BUSY，两种结局都不许留下
   「新形状 + 旧版本」的文件；另一条连接的 CAS 必须看到赢家写下的 revision。
3. **号码要在事务里重读。** `onCreate`/`onUpgrade` 进事务后的第一件事是 `_skipMigration(to)`：重读
   `PRAGMA user_version`，已经到位就直接返回。抢到写锁之后再读，答案才不会被别人改动；这一层把"落后一方
   白跑一趟阶梯"整类问题关掉，也覆盖以后别人新加的、可能不幂等的步骤，顺带让**降级**不把更新的号码写回去。
   阶梯本身**不改**：每一步照 main 的语义走。两条"顺手把每一步做成容忍"的修法都试过、都被既有测试否决，
   见下面否决的方案——把它们留在代码里，等于把一次响亮的失败换成一次安静的丢数据。

4. **文档里的版本号由门禁看住。** `tool/ci/check_doc_claims.sh` 现在把
   `docs/sqlite-storage.md` 的句子（`` `schemaVersion` is N ``）与版本表的最大行号一起对着
   `AppDatabase` 里的数字比。存储文档此前整整一轮停在 22，而 CI 全绿——这类漂移不该靠人记得去核。
   比较只在两侧文件都在时进行：那个脚本自己有两套最小夹具（`tool/ci/test_ci_scripts.sh` 的 heredoc
   与 `tool/ci/test_check_doc_claims.py` 的 `TemporaryDirectory`），先试的方案是往 heredoc 里补上
   `app_database.dart`/`sqlite-storage.md`，结果只修好了一套、另一套仍红，还顺手把 shell 引号弄坏过一次。
   真正的形状是"这一项比对的是两份文档，任一份不在就不比"——夹具不必假装是仓库；而真仓库里删掉任何一侧
   都会被同一个脚本的引用检查接住（`docs/sqlite-storage.md` 用反引号点了 `lib/core/storage/app_database.dart`）。
   正反例都在 `tool/ci/test_check_doc_claims.py`：一致放行、句子漂移拒、版本表短一行拒、两侧缺一放行、
   代码里查不到 `int get schemaVersion => N;` 要**报**而不是抛 traceback。

## 否决的方案

- **逐步守卫：给 v2/v3/v5/v6/v8 加 `_tableExists`/`_columnExists`，v7 的重建分支认
  `content_locale`**。听着像正解——每一步都幂等，号码爱写几就写几。两处硬伤，都是 CI 上的既有测试指出
  来的：
  - 它**改了真·老文件的迁移语义**。`test/unit/storage/sqlite_feed_paging_test.dart` 把号码退回 3 之后，
    期望的正是"v7 重建 → v17 再重建"这条链把行归到 `backend = ''` 的无主命名空间；v7 一旦"看形状跳过"，
    那条断言就找不到 `backend = ''` 的行。为了让一个撒谎的号码好看而改动合法路径的行为，不划算。
  - 更坏的是**只补一半也会更糟**：v8 不再抛错之后，v7 的改名-重建-删源就没人拦了——号码撒谎的文件会
    *安静地*提交那次破坏。也就是说逐步守卫把"响亮地失败并回滚"换成"静默丢数据"。
- **形状探针：号码落后时认终态形状（`local_articles` + `blog_cache.article_revision` 同时存在就算已迁移），
  跳过整段并把号码补上**。理由是"阶梯在一条事务里跑到 `schemaVersion`，旧窗口只能造出终态形状"——这个推断
  本身成立，但"两个标记 == 已是最新形状"不成立：`sqlite_feed_paging_test.dart` 造的库里两个标记都在、别的表
  却缺着（它要测的就是"后面的步骤还得把缺的补上"），探针把那些迁移整段吞掉，`no such table: account_drafts`
  当场红。在二十步 schema 上抽样几列反推版本号，本质上做不出可靠的判断。
- **把"号码撒谎的文件"当成本轮必须消掉的用户可见故障**：那个窗口只对*本轮之前*的构建开放，而
  `_stampUserVersion` 已经把它关掉；受害者打开时会响、回滚后数据一件不少。真要救它们需要的是一次**显式的
  版本修复**（识别"形状 == v23"的一次性 repair，配自己的测试与文档），而不是让二十步迁移集体变宽容。本轮
  明确不做，并用测试把当前行为钉住：
  `test/unit/storage/local_article_migration_safety_test.dart` 的
  "a number that lies about the shape fails the open and changes nothing"。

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
- 那条"两个 isolate 抢同一份文件"的用例是**先跑红、后修绿**的：CI 报的就是 v8 那条抛错，而绿是靠
  `_skipMigration` 一层拿到的——逐步守卫与形状探针都实现过、都撤了，撤的理由是它们会红掉既有测试。
  本轮因此留下一条固定回归：A 族的 "a number that lies about the shape fails the open and changes
  nothing" 钉住"响亮失败 + 整体回滚"（号码仍是 6、v17..v21 的列都还在、没有残骸表）。它记的是**决定保留
  的行为**，不是待修的缺陷。
- 过程也值得记：这个沙箱里能本地跑的只有 shell 与 python 门禁（`bash tool/ci/*.sh`、
  `python3 -m unittest discover -s tool/ci -p 'test_check*.py'`）。上一提交只想着给
  `test_ci_scripts.sh` 的 heredoc 夹具补文件，python 那套 `TemporaryDirectory` 夹具照样红——**两条本地
  命令都要跑**，它们能替 CI 挡掉一半；剩下的一半（Dart 的语义）只能等 CI，这一点不遮。
- `test/concurrency/` 用真文件与 WAL，比同目录其它单元测试慢，且两个句柄不能同时在飞；夹具里那圈
  `LocalTestDatabase._bounded` 的 30 秒界限因此继续保留。子 isolate 里另加一圈 20 秒：一次失败的 open
  会让 `db.close()` 卡在没人推进的队列上，isolate 不退出、`Isolate.run` 就永不返回，最后只剩一次作业
  超时可看——这是上一轮已经踩过一次的形状，本轮提前挡住。失败信息里带 reports/userVersion/rows/objects，
  因为这类用例本地复现不了。
- `docs/sqlite-storage.md` 的版本号与版本表现在是 CI 检查项，改 `schemaVersion` 而不同步文档会直接变红。
