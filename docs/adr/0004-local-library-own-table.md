# 0004 本机文章库用自己的表，而不是缓存的一个分区

> 状态：active ｜ 最后核对：2026-11-29 @ abc03e3

本决策：accepted ｜ 日期：2026-11-29 ｜ 相关：
[ADR-0002 本地存储按来源命名空间](0002-source-namespaced-local-storage.md)、
[本机文章库](../local-library.md)、[SQLite 存储](../sqlite-storage.md)

## 背景

要做「本机优先」的写作，最省事的写法是给 `blog_cache` 加一个分区（或一列 `source`），
把本地文章当成「没有远端来源的缓存行」。这条路看着复用充分，实际会撞三处：

1. `blog_cache` 是**有界**的：每个语言一个上限，按 `accessed_at` 淘汰最久没读的
   （`docs/offline-library.md`）。作者写到一半的文章被一次刷新的信息流挤掉，是事故。
2. `blog_cache` 的主键里有 `backend`，其含义是「这行属于产生它的那个后端」。作者自己的
   文章不属于任何后端——按 ADR-0002 的说法，它的命名空间是设备本身。把它塞进
   `backend` 维度，等于让「换指向另一个 API 地址」这件事顺手藏掉用户自己的写作。
3. 缓存行是服务端文章的**副本**：它有 `article_id`、`document_json`、`article_revision`
   这些「服务端真相的把手」。本机文章没有把手，硬造一个就是把 ADR-0002 明确禁止的
   「伪造身份」写进主键。

## 决策

新增一张表 `local_articles`，放在同一个 `AppDatabase`（drift）里，走既有的迁移阶梯
（schema v23），**不加** `backend` 列、**不加** `source` 列——表本身就是命名空间。
`revision` 是行内的写入计数，自动保存靠它而不是靠 UI 标志来判断自己是否过期。

同时**复用**该复用的部分：正文仍是应用自己的 Markdown 方言、标签仍是 JSON 数组、
渲染仍走共享的文章模型（`LocalArticle → Blog` 的只读视图），而不是再造一套文章概念。

## 否决的方案

- **给 `blog_cache` 加 `source` 列/分区**：见上面三条；还要改主键，代价比省下的多。
- **把本机文章写成「一条 `backend = ''` 的缓存行」**：空串是 ADR-0002 之前遗留的
  「未归属」状态，`hasUnattributedHistory` 那类维护分支已经在处理它，新代码不应再造。
- **一个独立的 `local.sqlite` 数据库文件**：迁移阶梯、busy_timeout、WAL、备份边界全部
  要复制一份；两处 schema 各自演进是长期的错乱来源。
- **用 `account_drafts` 当成本机库**：草稿是「未完成的输入」，按 (backend, user, blog)
  归属，会被发布成功后的清理删掉。本机文章是作品，不能跟着提交动作消失。

## 后果

- 「本机数据不随账户/后端切换而丢失」变成一句可以测的话：表里没有那些列
  （`test/unit/storage/local_article_migration_test.dart` 断言列清单）。
- 导入/导出、备份恢复、跨源复制必须显式实现，缓存不会替它们做任何事；本轮**未实现**，
  已在 `docs/local-library.md`「不能做什么」里写明，包括「Android 整库关闭备份，
  换机不会带走本机文章」这一条用户可见的代价。
- 两张表之间不会有外键。跨源复制出来的行必须落在目标源的命名空间里（ADR-0002 的
  同一条推论），不能保留原表身份。
