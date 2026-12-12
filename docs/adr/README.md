# 架构决策记录（ADR）

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 42cf6a30

本目录记的是**已经决定的事**：为什么这样决定、否决过哪些替代方案、代价是什么。
每条一个文件，编号递增，文件名 `NNNN-短横线标题.md`。

为什么客户端仓库现在才引入：决策此前散在 41 份 `docs/*.md` 与 PR 说明里，读的人要
自己拼；而「多来源」这类改动会连续踩到同一批被否决过的方案（token 进 bundle、
`if (isNotion)` 分支、放宽启动门禁）。ADR 的作用就是让这些结论带上日期与理由，
不必每次重新争论。

约定：

- 状态只写 `proposed` / `accepted` / `superseded`（写在文件头的 `> 状态：` 行里，格式受
  `tool/ci/check_doc_claims.sh` 约束，因此正文用「本决策：accepted」表达 ADR 自己的状态）；
- 每条必须有「否决的方案」与「后果」两节：没有否决记录的决策说明没比较过；
- 代码与 ADR 不一致时，**以代码为准并立刻改 ADR**，不改代码去迁就旧文；
- 相关实现细节仍在各自文档里（`docs/architecture.md`、`docs/sqlite-storage.md` 等），
  ADR 不复述实现，只记决定。

| 编号 | 决策 | 状态 |
| --- | --- | --- |
| [0001](0001-record-architecture-decisions.md) | 客户端仓库引入 ADR | accepted |
| [0002](0002-source-namespaced-local-storage.md) | 本地存储按「来源」命名空间隔离 | accepted |
| [0003](0003-capability-declared-content-sources.md) | 内容源用能力声明，不在 UI 里分叉 | proposed |
| [0004](0004-local-first-startup-and-auth-isolation.md) | 本地优先启动模式与认证隔离 | proposed |
| [0005](0005-local-write-atomicity-and-conflict-reporting.md) | 本地写入的原子性与「为什么被拒」的区分 | proposed |
| [0006](0006-version-stamp-in-transaction-and-real-concurrent-openers.md) | 版本戳进迁移事务，并发打开用真实连接验证 | proposed |
| [0007](0007-launch-time-storage-contention-and-per-version-doc-parity.md) | 启动时先探一次存储，把「被占用」与「配置坏了」分开 | proposed |
| [0008](0008-local-library-export-shape-and-loss-reporting.md) | 本机库导出：整库一个文件，损失由文件自己说 | proposed |
| [0009](0009-derive-content-sources-once-and-read-capabilities.md) | 「源」是一等对象：注册表给能力与命名空间，启动模式不再被比较 | proposed |
| [0010](0010-domain-signatures-take-an-opaque-write-scope.md) | 领域签名收不透明的 `WriteScope`，源的 session 类型留在源自己的数据层 | accepted |
| [0011](0011-new-draft-slot-a-buffer-without-a-row.md) | 新稿槽：一行还不存在时，未保存的文本放哪 | accepted |
| [0012](0012-runtime-backend-switch-within-compiled-origin-allowlist.md) | 运行时切换后端：只在编译期白名单内切，切换必须显式、先清会话 | accepted |
| [0013](0013-runtime-content-source-switch-with-a-target.md) | 运行时切换内容源：目标由「来源 + 身份」组成，换源不是登出 | accepted |
| [0014](0014-copying-across-sources-into-the-device-library.md) | 跨源复制：副本是本机的一篇普通文章，溯源只记「从哪来」 | proposed |
| [0015](0015-writing-a-word-document-and-refusing-to-read-it.md) | 写 Word 文档，但拒绝读它：导出侧自建 OPC 包 | proposed |
| [0016](0016-column-mapping-is-checked-against-the-table-not-the-name.md) | 别人表里的列名：命中不等于读得动 | accepted |
