# 0002 本地存储按「来源」命名空间隔离

> 状态：active ｜ 最后核对：2026-12-02 @ c16b8a6

本决策：accepted ｜ 日期：2026-11-29 ｜ 相关：[多来源程序评估](../multi-source-program.md)、
[SQLite 存储](../sqlite-storage.md)

## 背景

`lib/core/storage/backend_key.dart` 定了一条不变量：本地每一行都属于「产生它的那个后端」，
把安装指向另一个后端时，**读不到、改不掉、也发不出**上一个后端的行。这条不变量已经落到
主键上（`blog_cache` 是 `(backend, id, content_locale)`，`reading_history` 是
`(backend, user_id, blog_id)`，v17 原子重建过）。写这篇 ADR 时，每个写入方还要自己在构造时算出
`_backend = nowaveNamespaceFor(apiBaseUrl)`；2026-12-01 起那条推导只有 `lib/core/content_source/`
一个入口（ADR 0009），2026-12-02 起 store 连推导的输入都不再收：namespaced store 的构造参数是
`String namespace`，值由组合根 `DependencyContext.storageNamespace` 给出，
由 `test/unit/core/content_source_guard_test.dart` 同时钉住「谁能推导」与「装配点递的是不是同一个表达式」。

问题出在**值的定义**而不是机制：`backendKeyOf` 只接受 HTTP(S) 的 API origin，所以
「来源」今天恰好等于「后端地址」。多来源之后不再相等——本地源没有 API 地址，Notion 源的
身份是工作区/数据库而不是本 App 配置的 origin。若不处理，第一个接进来的实现只能伪造一个
假 URL 去喂这个函数，那正是把不变量掏空的方式。

## 决策

保留机制，泛化取值：**命名空间由每个内容源自己给出**，存储层只接受一个不透明的
namespace 字符串，不再自己从 URL 推导。

- no-wave 源的 namespace 仍是 `backendKeyOf(origin)` 的结果，**逐字不变**，所以现有
  数据库里的行不需要迁移；
- 本地源的 namespace 是设备本地固定值；未来任何远端源的 namespace 由它自己的身份构成
  （例如工作区 id），且必须与「地址」无关——地址变了而身份未变时，用户的行不能变成
  另一个人的；
- 各源的 namespace 生成函数放在一起，是为了让「两个源给出同一个 key」这种错误可被一条
  测试钉住（值域不相交）。

## 否决的方案

- **给每张表加 `source` 列并进主键**：主键形状变了就要重建表，而现有 `backend` 列已经
  承担了同一职责；两个维度同时存在时，「同一来源换地址」与「同一地址换来源」谁覆盖谁
  会变成新的语义债。
- **各源各建一张表**：缓存、LRU、批量回滚、离线库的边界逻辑全部要写 N 遍，而这些正是
  现在被测试钉得最紧的部分。
- **本地数据不分命名空间（裸放）**：一旦同一台设备接两个后端，本地源的行就成了唯一
  没有隔离的那一类，而它恰恰是最不能丢的那一类。

## 后果

- 现有测试的断言不变（值未变），改的是构造参数的名字与来源：`apiBaseUrl:` →
  `namespace:` 之类，改名是有意的，因为旧名字在新世界里是假话。
- 落地记录（2026-12-02）：七个 store（`SqliteBlogCache`、`SqliteBlogDraftStore`、
  `SqliteCommentDraftStore`、`SqlitePublishQueueStore`、`SqliteReadingHistoryStore`、
  `SqliteRecentSearchStore`、`SqliteProfileCache`）改为收 `namespace`，改动 7 处 DI 装配点
  与 15 个测试文件里的 78 个构造点。**对 `API_BASE_URL` 的普通写法，键值逐字未变**
  （origin + 去掉尾斜杠的路径 == `backendKeyOf` 的结果），所以没有迁移、没有 schema 改动，
  既有的 `backend` 列与 metadata 键都继续有效；`profile_cache_isolation_test.dart` 现在
  把这个键逐字节钉住，正是因为「换个地方算」最容易改掉的恰好是最后一格。
- 落地时抓到的东西比改动本身重要：第七个 store 从没调用过 `backendKeyOf`——它在自己
  文件里抄了一份（读 URI 的 origin 段、手工去掉路径尾斜杠）。2026-12-01 那条守卫只数
  「谁调用了规则」，于是抄本安然通过。要说清楚的是：新加的形状扫描只是补刀——它按文本
  匹配，换一种写法就躲得开；真正的防线是签名本身，store 已经收不到 `Uri`，手里再没有
  可以重新发明的输入。两份实现对同一输入也不保证等价（抄本靠 `Uri` 的 origin 取值，
  非 HTTP(S) 时抛 `StateError`，规则抛 `ArgumentError`；对带转义或显式端口的写法，两者
  给出的字符串也可能不同），而当时**没有任何测试断言它们逐字节相同**。守卫现在既扫
  调用者、也扫「手写规则的形状」，被抄的那个入口因此不再是可选的。
- 引入第二个**远端**源时仍需一次 schema 迁移——但只在需要新值域时；纯本地源不需要。
- 若未来要「跨源复制」，复制出来的行必须落在目标源的 namespace 下，而不是保留原 namespace：
  否则一次复制就顺手造出一条跨源串写的通道。
