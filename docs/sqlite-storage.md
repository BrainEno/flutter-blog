# SQLite storage

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-04 @ 2678b10

Drift on SQLite is the **only** local store: theme preference, drafts, the
bounded article cache, reading history, read-aloud preferences, the no-wave
session copy, profile cache and app metadata all live in `belog.sqlite`.

- `lib/core/storage/app_database.dart` owns the schema, the migrations and
  primitive row access (no feature or Flutter UI types; guarded by
  `tool/ci/check_core_dependencies.py`).
- The adapters that map rows to feature models live with their feature:
  `lib/features/blog/data/datasources/`, `lib/features/auth/data/datasources/`,
  `lib/core/theme/sqlite_theme_store.dart`, `lib/core/nowave/`.
- `id` in `blog_cache` is the article's route-facing id (slug); `article_id`
  keeps the server id when it differs.

## Schema versions

`schemaVersion` is 26. The v26 step adds nullable INTEGER `authored_at` to
`local_articles`: the date an article claims for itself, which is not the row's
`updated_at` (the moment this device last wrote it). Nullable is the whole design -
every article already on a device was written before anyone was asked for a date, so
every existing row must keep answering "no date" rather than inheriting the upgrade
day; `local_article_migration_safety_test.dart` pins exactly that, including that the
added column is NULL and not 0 (0 reads as 1970). The v17 migration rebuilds cache and history tables to
add backend keys while retaining all old row values in an unattributed
namespace. It does not assign these rows to the currently configured server.
The v18 migration adds nullable TEXT `article_revision` / `expected_revision`
columns to public cache, account drafts and queued edits. Values are opaque
no-wave decimal int64 strings; NULL means an old or unsupported source and
authoring fails closed rather than issuing an unconditional update.
The v19 migration adds a nullable REAL `reading_history.progress`: where the
reader last left the article, as a share of its text (0–1). It is only ever
written for an article already in that account's history, is removed with
the entry, and NULL simply means "open at the top".
The v20 migration adds a nullable TEXT `blog_cache.summary`: the summary the
server sent with the row, so an offline feed shows the same excerpt as the
live one. It is display-only and never feeds an edit (writes still require a
fresh `serverSummary`); NULL is a row cached before v20, and the list then cuts
an excerpt from the body.
The v22 migration drops `structured_body_drafts`, the recovery store of the
removed local block editor (v14–v16). No screen has read it since the
traditional editor replaced that prototype; an upgrade from before v14 now
skips the v14–v16 steps rather than creating a table only to drop it.

Four rows below have no `onUpgrade` step, and saying so is part of the contract:
v1 is the baseline `onCreate` builds, and v14–v16 are the recovery store whose
steps v22 removed. `tool/ci/check_doc_claims.sh` reads both sides of this table
version by version - a step without a row fails it, and so does a row that has
no step without naming the version that dropped it - so a bump cannot quietly
document one version and migrate another.

| Version | Change |
| --- | --- |
| 1 | Initial SQLite schema: `metadata`, `theme`, `drafts`, `blog_cache` |
| 2 | `blog_cache.article_id` |
| 3 | `reading_history`: the device-local reading history (issue #22) |
| 4 | The feed ordering index on `blog_cache`; v7 rebuilds the table and recreates the index, so this step has nothing to do on its own |
| 5 | `blog_cache.document_json` (structured bodies) and read-aloud preferences |
| 6 | `account_drafts`, backend/owner columns for drafts, profile cache |
| 7 | `blog_cache.content_locale`: both content languages cached side by side (#108) |
| 8 | `publish_queue` and its due index: publishes the server has not accepted yet ([发布队列](publish-queue.md)) |
| 9 | `publish_queue.cover_url`: the cover a queued send already uploaded, so a retry reuses the asset instead of uploading it again |
| 10 | `publish_queue.kind` and `target_id`: the queue now carries edits of published articles, not only new ones |
| 11 | `publish_queue.locale` |
| 12 | Category selections in drafts and queue |
| 13 | Categories in cached articles |
| 14 | Account/backend/edition-scoped structured body recovery (dropped in v22) |
| 15 | Structured recovery metadata (dropped in v22) |
| 16 | Exclusive structured intermediate text buffer (dropped in v22) |
| 17 | Backend-scoped article cache and reading history, and cache access index |
| 18 | Opaque no-wave article revision strings in cache, account drafts and queued edits; safe conditional update recovery |
| 19 | `reading_history.progress`: where the reader left each article, for 「从上次停下的地方继续」 |
| 20 | `blog_cache.summary`: the server summary, for the excerpt under each title in an offline feed |
| 21 | `account_drafts.summary`, `publish_queue.summary` and `publish_queue.publish`: the author's summary and server drafts ([发布队列](publish-queue.md)) |
| 22 | Drops `structured_body_drafts`: the removed local block editor's recovery store |
| 23 | `local_articles` and `local_article_autosaves`: the Local source's own tables, with no account column（见 [多来源程序评估](multi-source-program.md)） |
| 24 | `reading_history.source`: the source an article came from, so a device article and a remote article are never one entry（见 [多来源程序评估](multi-source-program.md)） |
| 25 | `article_provenance`: which device row came from copying which article in which source, with a unique index so one source article has one copy（见 [ADR 0014](adr/0014-copying-across-sources-into-the-device-library.md)） |
| 26 | `local_articles.authored_at`: nullable epoch-ms, the date an article claims for itself, kept apart from the row's `updated_at` so a save timestamp can never be offered as a publication date（见 [多来源程序评估](multi-source-program.md)） |

### 草稿的跨 namespace 恢复：没有新表、没有新列

`account_drafts` 的唯一索引 `(backend, user_id, blog_id)`（`blog_id IS NULL` 时退化为
`(backend, user_id)`）意味着「一个 namespace、一个账号、一篇文章最多一份草稿」。本机库换后端
重启后，前一后端的草稿因此读不到、也删不掉；恢复它不需要迁移，只需要两条新查询：一条按
`backend <> ? AND user_id = ? AND blog_id IS ?` 取最新一行（只读，`lib/` 里独此一份，由
`test/unit/core/content_source_guard_test.dart` 钉住），另一条是 `saveIfAbsent`——先问
「本 namespace 有没有」再插，写进去的行用自己的 namespace，所以复制出来的草稿从那一刻起属于
当前后端，而原行留在原处。唯一索引是这条判断的兜底：先查后插之间若有别处写了同一格，
SQLite 会拒绝第二条，`saveIfAbsent` 返回 false，界面只说「草稿已更改」。

`local_articles` 不参与这件事：它的 namespace 是常量 `local`，换后端不会让它变得不可见。

### 本机库的新稿槽：一行还不存在时，文本放在哪

`local_article_autosaves` 的写入有一条硬规则：`INSERT ... SELECT ... WHERE EXISTS`
——文章行不存在就不写缓冲区。这是 ADR 0005 的兜底，防的是「删掉的文章从自己的缓冲区里长回来」。

但「行还不存在」有一种情况不是「行被删了」：作者正在 `/local/new` 里打字，那篇文章第一次 create
还在队列里、或者已经失败。编辑器为此在第一按键就补一行，可那仍然留着一个窗口——被杀死的进程
不会等队列。所以这一张表承认**唯一一个**例外：主键 `local:new`（`LocalArticleIds.newDraftSlot`）。

它只装缓冲区，永远不装行，因此每个行写入都单独拒它（`ensureNotNewDraftSlot`），而
`ensureLocalId` 放过它。它也不会有歧义：真实 id 只能是 `local:` 加 32 位小写十六进制。

三条配套规则，都是为了让这个例外不变成新的漏口：

- **create 交接，不是 create 清空。** 插入行的那个事务里，只有当槽里的 `title`/`body` 与这一行
  完全相同、且 `saved_at <= created_at` 时才删槽。另一个窗口在这之后又打了字，那份文本不在这个
  行里，删掉它就是这里一切规则要避免的「静默丢失」。（单看时间戳不够：导入整份备份时，
  文件里的 `createdAt` 也可能晚于槽。）
- **空文本对槽是删除，对文章是记录。** 槽没有行可以「不同」，所以「作者把两个框都清了」与
  「本来就没有新稿」是同一句话；而行存在时，空缓冲区是一个真实的差异，必须留着。
- **读回来不等于替他建一篇。** 打开新稿界面只把槽里的文本放进输入框并标成未保存，
  不写行、也不算 dirty。行是作者的决定：下一次按键，或者离开时的那次 flush。否则「点开看看」
  就会在库里多出一篇，而一份没人认领的旧槽会在每次打开时重复它。

**「读不到」在这一层是另一种答案，编辑器据此分三种状态办事。** `LocalArticleRepositoryImpl`
把仓储层的异常一律折成 `left(Failure)`，而「没有缓冲区」是 `right(null)`——这两句话在
`getAutosave` 上必须能被区分开，因为下游要靠它决定能不能覆盖。于是 `LocalEditorCubit` 持有
`LocalDraftSlotAccess`：读过才知道替换有授权（`writable`）；读失败或写入未被确认就是什么都不知道
（`unknown`），此时槽不写、行也不建，只有 `retrySlotRead()`（只读）能把它解回 `writable`；
读到的是别人的草稿而手上有不同的字，就谁也不盖谁（`elsewhere`），这份字改由新建的行保管。
同一句话反过来也成立：`putAutosave` 的 `left` 不只来自异常——存储层「这一笔没写进去」
（`WHERE EXISTS` 没命中）同样返回 `left`，所以「写了」只在 `right` 里成立，
而第一次建行只允许站在 `right` 上。细则与被否决的方案见
[ADR 0011](adr/0011-new-draft-slot-a-buffer-without-a-row.md)。

### 跨源副本：正文只有一份，第二次复制要么不动、要么拒绝

`article_provenance` 回答的是「这一行是从哪儿抄来的」，正文仍只在 `local_articles` 里有一份——表里没有
`body_md`，正是为了让「编辑写哪一份」这个问题根本没有第二个答案（[ADR 0014](adr/0014-copying-across-sources-into-the-device-library.md)）。

约束由两个唯一性表达，方向各锁一半：

- `local_article_id` 是主键 ⇒ 一行最多来自一个来源；
- `(origin_namespace, origin_source, origin_id)` 唯一 ⇒ 一篇文章在这台设备上最多一个副本。

namespace 必须在键里：所有 Notion 工作区共用 `api.notion.com`，只按 `(origin, id)` 匹配会让 B 工作区的页面
冒充 A 工作区那篇的副本，从而**覆盖**掉 A 的副本行。

删除与写入都靠事务把两张表对齐：`SqliteLocalArticleStore.delete` 在删行的同一个事务里 `DELETE` 溯源行
（留着的记录会对一篇读者自己删掉的文章说「已经复制过了」，于是下一次复制走「刷新」去写一行已经不存在的
东西）；`applyLocalArticleCopy` 先写行、行落地后才记溯源，写失败就一条记录都不留。

`local_revision` 是编辑判据：复制发生时记下行当时的 revision，下一次复制若 `revision` 已经不是那个数字，就说明
有人在设备上编辑过，于是**拒绝覆盖**（[ADR 0005](adr/0005-local-write-atomicity-and-conflict-reporting.md) 的最小冲突形状）。
用 revision 而不是 `updated_at`，因为后者会被导入、恢复一类的写动到，而这里要问的是「有人编辑过这篇吗」。
另一半判据在记录里：来源自抄录以来的 stamp 没有变，就说明行上的差异全是读者自己写的，没有新文本要带进来
——那是无操作，不是冲突（「两边都改了」这句话必须两边真的都改过才能说）。
刷新走 `commit(expectedRevision: 预览时的 revision, absorbsAutosaveSavedAtOrBefore: copiedAt)` ——
「谁改过」的判断只能来自被写那一侧，而只有比原副本更旧的缓冲才是这份副本自己攒下的未保存文字。

### 迁移是一个事务，而且必须能重跑

`AppDatabase` 手写每条 `customStatement`，`onCreate` 与 `onUpgrade` 整体包在
`transaction()` 里。理由不是风格：v7 与 v17 会把表改名、复制、再删掉旧表，逐条自动提交
时，一个在「改名之后、复制之前」被杀掉的进程会留下 `blog_cache_v6`、`blog_cache_v16`、
`reading_history_v16` 这类谁也不会再读的表——旧版本数据还在磁盘上，但没有任何版本的界面
能看到它。因此除事务之外，这两步还先认出遗留临时表并把行搬回去（`INSERT OR IGNORE`：
装不下的行跳过，不让一行坏数据废掉整次升级），而每一步都用 `_tableExists` /
`_columnExists` 与 `IF NOT EXISTS` 守住可重跑：`user_version` 落后于表结构时，重跑必须
是空操作，不能抛「table already exists」把启动卡死。

由 `test/unit/storage/local_article_migration_safety_test.dart` 用真实的旧版本文件驱动，
包括「迁移中途失败后文件与失败前逐字节同构」这条。

### 版本号在事务里，并发打开按真实连接测

迁移回调返回之后 drift 才写 `PRAGMA user_version`（`_runMigrations` → `setSchemaVersion`），
于是表结构与版本号是两个提交点：中间被杀掉，文件就变成「已经是 23 的形状、还挂着 16 的号」，
下一次启动对着已建好的 schema 把整段阶梯重放一遍。步骤可重跑保证了不损坏数据，但白干与错答都
留着。现在 `onCreate`/`onUpgrade` 的最后一条语句自己写版本号，SQLite 把它存在头页里，随事务一起
提交或回滚；drift 随后再写一次同样的数字，是无操作。

另一个连接看到的到底是什么，本轮不再靠推断：drift 2.35 的 sqlite3 执行器把 `transactionDelegate`
覆盖为 `NoTransactionDelegate(start: 'BEGIN IMMEDIATE')`，写锁在第一条语句前就取到，`AppDatabase.open`
另配 `PRAGMA busy_timeout = 5000`。因此并发打开只有两种结局——等到，或者干净地报 SQLITE_BUSY——
而「半提交」不是其中之一。`test/concurrency/local_migration_contention_test.dart` 用两个真句柄与
两个 isolate 把这两种结局都跑了一遍，顺带钉住第二条连接的 CAS 必须看到赢家写的 revision。

**排队的那一方在启动时说什么，是另一件事。** `lib/init_dependencies.dart` 里 `await
AppDatabase.open(file)` 返回的是一个还没打开任何东西的句柄——`createInBackground` 把打开与迁移推到第一条
语句——所以"等不到锁"这件事在启动路径上本来根本不被看见，看见时已经落在某个页面上，而启动失败屏只有一句
「你的配置坏了」。现在启动走 `AppDatabase.openForLaunch`：先 `ensureReady()` 探一次（一条 `SELECT 1`），
只有错误像 SQLITE_BUSY/LOCKED 才按短预算重试（探针 750 ms × 最多 5 次加退避，总等待仍短于上面那一次
5000 ms 的 `busy_timeout`——重试要买的是多几次机会，不是更久），放弃时先关掉那个仍持有文件的句柄再抛。
重试真正盖住的是哪一段也测过：锁被握着时先抛的是 `setup` 里的 `PRAGMA journal_mode = WAL`，那条不吃
`busy_timeout`、当场失败，所以覆盖它的是**重试之间的退避**，而不是探针时长；探针时长管的是等锁发生在查询/
迁移阶段那一半。分不出来的错误一律照原样抛：坏文件、只读目录、schema 不认，都还是那一次失败、那一句提示。
`AppDatabase.open(file)` 因此只允许被 `openForLaunch` 调用，源码扫描盯着这一点。

**那条「先关掉句柄」的收尾，版本号也算一个前提。** `createInBackground` 的句柄活在 worker isolate 里，
而放弃重试时主 isolate 会去关它——`sqlite3.dart` 3.9.2 修的正是这个形状：isolate 在语句/数据库正被关闭时被
杀掉，native finalizer 会在已释放的句柄上再跑一次，崩在 `sqlite3_finalize`。本仓库没有复现过这个崩溃，
写在这里是为了说清 #397 那次 bump 的位置：`pubspec.lock` 里只有一个 `sqlite3`，它同时是 Drift 运行期与
移动端 build hook 用的那一个，所以「dev 依赖」只说明谁声明它，不说明它够不着产物。

**并发把一件被当成已解决的事问了出来。** 排队等锁那一方手里的 `from` 是抢锁*之前*读到的旧号码；号码
落后不会让整段阶梯重跑，只会让它**之上**的步骤跑一遍，所以杀伤面随号码而变。停在 v6 的文件（本轮 CI 上
真实出现的形态）走 v7..v26：v7 把已经带 `backend`/`summary`/`accessed_at`/`article_revision` 的表改名、
按 v7 之前的 12 列清单重建、复制、删掉源表——不报错，只是把 v17..v21 加过的列值抹掉；紧接着 v8 的裸
`CREATE TABLE publish_queue` 抛 `table publish_queue already exists`，整个打开失败（CI 红的就是它）。
顺序要反过来读一遍：是后面那步的抛错回滚了前面那步的破坏，数据还在纯属侥幸。第 10 轮说的「每一步都能
重跑」当时验的是版本戳正确时的重开（那时 drift 根本不会调用 `onUpgrade`），不是号码落后时的重放。

现在补了两处，都不动阶梯本身：`onCreate`/`onUpgrade` 的最后一条语句自己写版本号（`_stampUserVersion`），
窗口从此关掉；进事务的第一件事是 `_skipMigration(to)` 重读号码，到位就直接返回（等锁期间别人已经迁完、
以及降级两种情形都由这一条挡下）。阶梯的每一步**照旧**：把每步改成"认形状再动手"、或号码落后时认终态
形状跳过整段，两条都实现过、都被既有测试否决——前者会改掉真·老文件该走的 v7→v17 重建链，后者会在
`test/unit/storage/sqlite_feed_paging_test.dart` 那种"标记齐全但表缺着"的库上把该补的迁移吞掉。号码撒谎
的文件于是仍然响亮地失败并整体回滚，这是**决定保留的行为**，A 族的
「a number that lies about the shape fails the open and changes nothing」把它钉住；详见
[ADR 0006](adr/0006-version-stamp-in-transaction-and-real-concurrent-openers.md)。

Recent searches need no migration: each signed-in account's list (at most 8,
newest first) is one JSON array in `metadata`, under a key naming the backend
and the user, so another backend or account never reads it.

Unsent comments need no migration either: each signed-in account's drafts (at
most 20 articles, most recently written first; text, the comment it answers and
that author's name) are one JSON array in `metadata` under a key naming the
backend and the user. A blank draft removes its entry, and the last one removes
the row.

The production file connection sets SQLite WAL and a 5000 ms busy timeout before
migrations. New cache writes prune least-recently-accessed entries to 250 per
backend and content language. Access is tracked best-effort: if a touch cannot
be written, the offline read still succeeds, but the row may be evicted earlier.
This is a row-count limit, not a byte quota or TTL; large individual articles,
multiple backends and the preserved legacy namespace can still consume space.

## Android backup boundary

`belog.sqlite` can hold a session fallback containing access/refresh tokens when
platform secure storage is unavailable, as well as unpublished drafts, queued
writes, reading history, recent searches, unsent comments, article cache and
reader preferences.
Android therefore
sets `android:allowBackup="false"` in the release manifest. It also references
explicit `res/xml/backup_rules.xml` and `data_extraction_rules.xml` deny-lists
for legacy full backup and Android 12+ cloud/device-transfer parsers; each
excludes the app root, files, databases, preferences and external app storage.
The manifest flag is the primary block, not encryption or a promise that every
OEM migration/forensics tool can never copy a device. The checked-in XML is a
regression-tested defense-in-depth policy, not a user-managed backup/export
feature.

This applies to Android app data only. iOS/macOS/Windows backup, restore,
enterprise management and filesystem-retention policies remain platform or
deployment concerns. Before an upgrade, downgrade, device migration or manual
copy of private app data, treat the database as sensitive and do not assume a
restored secure-storage key can decrypt an old session.

## Offline Library

The Search tab's Offline Library is a read-only catalog over **only the active
backend + content-language** `blog_cache` rows. It has no schema migration or
FTS side table: the already bounded 250-row namespace is read once, then title,
author, tags and flattened reader body text are matched in memory with bounded
substring terms. Listing/searching does not touch `accessed_at`; opening an
article through the usual viewer remains an ordinary cache read and may update
its LRU timestamp.

The catalog shows an estimate of the row-owned UTF-8 text/JSON/URL bytes. It is
not SQLite/WAL page usage, the app's total data use, or the image cache size.
Its confirmed clear action deletes only `blog_cache` rows for the active backend
and language. It does not clear drafts, publish queue,
reading history, profile/session data or any other cache namespace. See
[Offline Library](offline-library.md) for the user-visible behavior and query
limits.

Older cache and history records do not identify their backend. They remain in an
unattributed namespace and are not displayed or cleared by any normal backend
session. This prevents cross-server disclosure but means old offline articles
and history will not appear after upgrade; old history remains on disk and is
not deleted by sign-out. When such history exists, the history page offers an
explicit device-wide deletion with a warning that it may include other accounts.
No automatic owner assignment or cleanup is attempted.
Back up the app data directory before migration. Downgrade and WAL operation on
real devices have not been verified; older clients may not understand v20 and
must not be assumed safe to open the upgraded file.

## Isar is gone (#107)

Isar was the store before SQLite. Upstream `isar` stopped at 3.1.0+1, and after
the SQLite migration the app kept only a **one-time reader** so that devices with
an existing `default.isar` could import their data. That reader still shipped a
native engine, generated schemas and a fixture generator for zero live use, so
it was removed completely:

- dependencies: `isar_community`, `isar_community_flutter_libs`,
  `isar_community_generator`;
- code: the removed legacy Isar storage directory (generated schemas),
  `AppDatabase.importLegacyIfNeeded`, `tool/legacy_isar_fixture/`,
  `test/fixtures/legacy_isar_3_1_0/`, the Isar import tests, `build.yaml` and
  the analyzer excludes that existed only for the generated code.

What this means for a device that still has `default.isar`:

- the file is **never opened, imported or deleted**; the app only checks that it
  exists and logs one debug line (`default.isar` found, importer removed). A
  marker in the SQLite `metadata` table keeps later launches quiet;
- affected local data is the theme choice, unsent drafts and the cached
  articles. The cache refills from the network; drafts are not recoverable
  in-app;
- to migrate such a device, install a build that still contains the importer
  (any build from a commit before this change) **first**, launch it once so the
  `isar_import_v1` marker is committed, and only then upgrade. After the
  upgrade there is no path back to the Isar file;
- no published release is known to contain the importer, so check which build a
  device actually ran before promising a migration.

The unclaimed-draft export (`tool/export_unclaimed_drafts.py`,
[docs/unclaimed-drafts.md](unclaimed-drafts.md)) only reads SQLite rows that
already exist; it cannot read an Isar file.

## Former notes on the migration (kept for context)

The reader copied `default.isar` to a temporary directory before opening it, so
a failed or interrupted attempt could not alter the only copy, and it committed
the imported rows together with the marker in one transaction. The importer
picked the highest-ID theme, all drafts and all cached posts, and collapsed
cache rows with duplicate business ids in legacy id order. SQLite writes were
never synchronized back to Isar.
