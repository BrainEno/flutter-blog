# 0014 跨源复制：副本是本机的一篇普通文章，溯源只记「从哪来」

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-11 @ 39b510d6

本决策：proposed ｜ 日期：2026-12-11 ｜ 相关：[0002 本地存储按来源命名空间](0002-source-namespaced-local-storage.md)、
[0003 内容源用能力声明](0003-capability-declared-content-sources.md)、[0005 本地写入的原子性与冲突上报](0005-local-write-atomicity-and-conflict-reporting.md)、
[0011 新稿槽](0011-new-draft-slot-a-buffer-without-a-row.md)、[0013 运行时切换内容源](0013-runtime-content-source-switch-with-a-target.md)、
[多来源程序评估](../multi-source-program.md)（§四 P3）、[本机库导出](../local-library-export.md)（ADR 0008 的损失说明形状）

## 背景

[多来源程序评估](../multi-source-program.md) §四 把 P3 写成「`Copy` 与 `Publish`」，但这条链上真正能先走的一格
不是发回 no-wave（那要账户与服务端），而是**读得到、写不进来的源 → 本机库**：Notion 这一片按 ADR 0013 的设计
**不往这台设备写任何东西**，读者想把一篇页面留住，只有「抄一份」这一条路。

相邻的三个功能都不能代替它，而且混淆它们的代价各不相同：

- 离线库缓存是**读过的痕迹**，会被淘汰、不为读者保留，也不进编辑器；
- 本机库导出（ADR 0008）是**给别的软件看的文件**；
- 服务端草稿是**作者自己的**，需要先有账户。

真正的难点不在搬运，而在**抄完之后就有了两篇**：来源会继续改，本机被人编辑，于是必须回答四个问题——再点一次
「复制」得到什么、谁的版本说话、哪些东西根本搬不过来、以及这篇是从哪儿来的。

## 决定

1. **副本就是本机的一篇普通文章**（`local_articles` 的一行），不是新表、不是缓存、不用来源的 id 寻址。抄完之后
   它与作者自己写的文章同权：能编辑、能导出、将来也能成为 `Publish` 的原始文本。
2. **另有一张表只记「从哪来」**：`article_provenance`。`local_article_id` 是主键，
   `(origin_namespace, origin_source, origin_id)` 是唯一索引——两个方向各锁一半，副本关系因此是一对一。
3. **这张表不存正文**。存了就等于同一篇文章在本机有两份文本，而「编辑写哪一份」是本机库最贵的一类问题
   （ADR 0005、ADR 0011 都在答它），不该由一个复制功能新造一次。
4. **幂等键是「来源 + 身份 + 文章 id」三样**，namespace 必须在里面：所有 Notion 工作区共用
   `api.notion.com`（ADR 0013），只用 ref 会让 B 工作区的页面冒充 A 工作区那篇的副本。
5. **第二次复制不产生第二行，也不默认覆盖**：`buildLocalArticleCopyPlan` 先判定属于
   `create / recreate / refresh / unchanged / conflict` 哪一种（顺序见上面 5–8），写只在计划点名时发生（形状沿用 ADR 0008 那一侧的
   「先计划、再应用、被拒的行列进报告」）。
6. **「读者改过」以行的 revision 为准**，不看时间。`revision` 每次保存才变，`updated_at` 会被导入、恢复一类的写
   动到——而这里要问的是「有人编辑过这篇吗」。
7. **「来源改过」以记录里的来源 stamp 为准**：来源自抄录以来没有再动，那么行上的差异全是读者自己写的，
   没有新文本要带进来——这是**无操作（unchanged）**，不是冲突。冲突需要两侧都开口，只有一侧说过就不算。
8. **两侧都变就拒绝写**：两份文本都留下（行里是自己的、来源那边原样），入口说清为什么没动，不重试、不合并
   （ADR 0005 的最小冲突形状在此处的第一次复用）。
9. **搬不过来的东西由入口在写之前说出来**：作者、封面、正文占位、分类、被摊平的结构化正文，各有一个稳定 code
   （`copy.*`），文案双语，且只列**这篇真的有**的那几项。
10. **入口按能力决定，不按源**：`ContentSourceCapabilities.copyToLocalLibrary`。no-wave 说 no——它的行在本机已经
   有两个家（离线库与账户草稿），第三个家要先回答「两边都改了听谁的」。
11. **删行连带删溯源，在同一个事务里**。留着的记录会对一篇读者自己删掉的文章说「已经复制过了」。
12. **`unrestricted` 对这一位也说 no**。那个值的契约是「表现得像能力位还不存在时的树」，而那时没有复制
    功能；把它设成 yes 会让没接注册表的半启动树（结构金样正在渲染的那种）多出一个按钮。

## 否决的方案

- **把工作区文章写进 `blog_cache`。** 快是快，但缓存的行不属于读者：会被淘汰、不进编辑器、也不会在库页出现。
  「我想留着」与「我碰巧读过」是两件事，用一张表答两件迟早要出事。
- **在 `local_articles` 上加 `origin_ref` 列。** 溯源与正文的生命周期就此缠在一起：改一行要顾三张表的语义，
  而「一来源一副本」这个约束在一张以 id 为主键的表上表达不出来。
- **按钮直接判断 `source == notion`。** ADR 0003 立着就是为了拦这一句。
- **第二次复制覆盖过去。** 会静默丢掉读者自己打的字，而这正是本机库唯一持有的一份。
- **第二次复制永远新增。** 点五次得五篇，收拾的责任推给了读者。
- **用时间戳判断「有没有编辑过」。** 见决定 6。
- **把「只有行变了」也报成冲突。** 第一版就是这样，测试把它抓了出来：读者改过副本、而来源自抄录以来没动过，
  于是屏幕上会出现「两边都变了」——一句话把没发生过的事说成发生过，读者会去找那个不存在的上游改动。
  现在的顺序是先问来源有没有开口（决定 7），再问行有没有变（决定 6）。
- **复制时顺手抓封面。** 抓回来要落文件、要清理、要算配额，而工作区给的是**一小时就过期**的签名地址；那是独立的
  一格，不该塞进一个「把文字抄下来」的功能里。
- **顺手也做 `Publish`（副本发回后端）。** §三 B.11 还没答「Copy/Publish/Sync 三条里哪条在本期」。

## 后果

- **代码**：`lib/core/content_source/article_provenance.dart`、
  `lib/features/local_library/domain/article_provenance_store.dart`、
  `lib/features/local_library/domain/local_article_copy.dart`、
  `lib/features/local_library/data/sqlite_article_provenance_store.dart`、
  `lib/features/local_library/data/local_library_copy.dart`、
  `lib/features/blog/presentation/viewer/article_copy_draft.dart`、
  `lib/features/blog/presentation/viewer/reader_copy_sheet.dart`；装配在
  `lib/di/local_library_module.dart`（设备半边，因此 Local-only 启动也有它）。
- **数据**：schema 24 → 25，纯新增一张表一个索引；没有一次迁移需要搬读者的字节。
- **界面**：阅读器多一个入口（只在源允许时出现）、一张先说损失的确认表、一句结果。文案英中双语。
- **测试**：计划表五种情形与写侧三条规则（`test/unit/local_library/local_article_copy_test.dart`）、真 SQLite 上
  的两个约束、命名空间隔离、删除联动与 v25 迁移（`test/unit/storage/article_provenance_store_test.dart`）、
  「按能力出现 / 取消不写」（`test/widget/reader_copy_entry_test.dart`）。
- **仍未覆盖**：本机库列表不显示「这篇是从哪抄来的」；工作区封面；副本再发回后端；`Sync`。
- **备份边界**：`[sqlite-storage.md](../sqlite-storage.md)` 的 Android 策略是整个数据库文件一并排除，这张新表跟着走，不需要单独一条；「副本里没有秘密」因此是结果而不是前提。

## 状态说明

`proposed`：代码已落地并被 CI 判定，等 owner 认可两处判断——

1. no-wave 不提供复制（决定 9）。若 owner 要说 yes，得先答「离线库缓存、账户草稿、本机副本三边都改了听谁的」。
2. 库页要不要标出来处（「来自工作区 · 3 月 1 日复制」）。那会让 `article_provenance` 从「写侧的凭据」变成
   「读侧的信息」，值得单独一格，而不是顺手加在同一个 PR 里。
