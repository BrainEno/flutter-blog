# 文档索引

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 70bfcb75

以当前源码和 GitHub issue/PR 状态为准。审计文件固定在所列快照，不是自动更新
的部署或生产验收报告；未合并 PR 不代表主线功能。根 [README](../README.md)
只做入口（#298）：功能摘要、快速开始和本索引的链接；被移出的细则都在下面能找到。

## 入门与本地开发

- [功能清单（详细版）](features.md)（contract，最后核对 2026-12-11）：根 README 功能表每一行的完整边界说明。
- [本地开发](local-development.md)（contract，最后核对 2026-12-01）：初始配置、Windows/macOS 一键脚本、明文 HTTP、
  手动命令与依赖升级。
- [本地启动排障](troubleshooting.md)（contract，最后核对 2026-12-07）：版本不符、Pub 哈希错误、白屏、「无法连接到网络」
  与后端未启动时的表现。

## 日常使用、隐私与发布

- [个人安装 IPA / APK](mobile-packages.md)（contract，最后核对 2026-11-16）：GitHub Actions、AltStore 重签、
  Android 签名、权限和真机检查。不要提供 Apple ID 或签名凭据给聊天。
- [发布流程](releasing.md)（contract，最后核对 2026-11-16）：应用身份（`com.nodeman24.nowave`）、版本
  （`0.2.0+1`）、许可证、签名和发布门禁。
- [隐私政策草案](privacy-policy-draft.md)（draft，最后核对 2026-11-16）：未发布；正式政策仍需运营主体审阅。
- [无障碍](accessibility.md)（contract，最后核对 2026-11-27）：语义、键盘、字体缩放和仍需真机验收的边界。
- [核心屏的视觉验收策略](visual-acceptance.md)（contract，最后核对 2026-12-07）：结构级 golden 与像素 golden 的界线、
  五屏清单各自的「已钉住」与「测不到」，以及引用被测试逐条核对这件事。

## 架构决策与多来源

- [架构决策记录索引](adr/README.md)（contract，最后核对 2026-12-06）：客户端为什么开始记 ADR、约定是什么、现有十六条。
- [0001 引入 ADR](adr/0001-record-architecture-decisions.md)（contract，最后核对 2026-11-29）
  [0002 本地存储按来源命名空间](adr/0002-source-namespaced-local-storage.md)（contract，最后核对 2026-11-29）、
  [0003 内容源用能力声明](adr/0003-capability-declared-content-sources.md)（draft，最后核对 2026-11-29）（proposed）。
- [0004 本地优先启动与认证隔离](adr/0004-local-first-startup-and-auth-isolation.md)（draft，最后核对 2026-12-03）（proposed）。
- [0005 本地写入的原子性与拒绝原因区分](adr/0005-local-write-atomicity-and-conflict-reporting.md)（draft，最后核对 2026-11-29）（proposed）。
- [0006 版本戳进迁移事务与真实并发打开](adr/0006-version-stamp-in-transaction-and-real-concurrent-openers.md)（draft，最后核对 2026-11-30）（proposed）。
- [0007 启动时的存储占用与逐版文档门禁](adr/0007-launch-time-storage-contention-and-per-version-doc-parity.md)（draft，最后核对 2026-11-30）（proposed）。
- [0008 本机库导出的形状与损失说明](adr/0008-local-library-export-shape-and-loss-reporting.md)（draft，最后核对 2026-12-06）（proposed）。
- [0009 「源」是一等对象](adr/0009-derive-content-sources-once-and-read-capabilities.md)（draft，最后核对 2026-12-06）（proposed）。
- [0010 领域签名收不透明的 WriteScope](adr/0010-domain-signatures-take-an-opaque-write-scope.md)（contract，最后核对 2026-12-05）（accepted，第一段已落地）。
- [0011 新稿槽：一行还不存在时文本放哪](adr/0011-new-draft-slot-a-buffer-without-a-row.md)（contract，最后核对 2026-12-04）（accepted）。
- [0012 运行时切换后端：只在编译期白名单内切](adr/0012-runtime-backend-switch-within-compiled-origin-allowlist.md)（contract，最后核对 2026-12-09）（accepted）。
- [0013 运行时切换内容源：目标由「来源 + 身份」组成](adr/0013-runtime-content-source-switch-with-a-target.md)（contract，最后核对 2026-12-10）（accepted）。
- [0014 跨源复制：副本是本机的一篇普通文章](adr/0014-copying-across-sources-into-the-device-library.md)（contract，最后核对 2026-12-11）（proposed，代码已落地、待 owner 认可）。
- [0015 写 Word 文档，但拒绝读它](adr/0015-writing-a-word-document-and-refusing-to-read-it.md)（contract，最后核对 2026-12-06）（proposed，写侧已落地、读侧明确拒绝，未在真实 Word 里验证）。
- [0016 别人表里的列名：命中不等于读得动](adr/0016-column-mapping-is-checked-against-the-table-not-the-name.md)（contract，最后核对 2026-12-06）（accepted，Notion 列名的类型核对与诊断已落地；逐页诊断仍未接到界面，真实 App 端到端未验证）。
- [多来源、本地优先：程序评估与分期计划](multi-source-program.md)（draft，最后核对 2026-12-11）：23 条验收按「谁能做」
  分堆、旧评估 8 个前置的复核结果、P0–P4 分期，以及需要 owner 提供的五项外部输入。
- [朗读功能](read-aloud.md)（contract，最后核对 2026-11-16）：操作、平台语音和设备/隐私边界。
- [密码恢复](password-recovery.md)（contract，最后核对 2026-11-16）：匿名恢复接口、邮件链接及客户端处理范围。

## 账户、文章与本地数据

- [账户邮箱](account-email.md)（contract，最后核对 2026-11-16）：`PUT /me/email` 的当前密码、单飞写、结果未知；
  邮箱验证的发信、`MAIL_DISABLED`、确认码与「不验证也能用」的边界。
- [语言版本](article-editions.md)（contract，最后核对 2026-11-16）：文章各语言版本的寻址、写入、缓存和旧部署降级。
- [评论线程](comments.md)（contract，最后核对 2026-11-19）：顶级评论 cursor 分页、嵌套回复、加载重试、旧部署保护与
  后端迁移要求。
- [私信](messages.md)（contract，最后核对 2026-11-16）：会话与消息游标、幂等键、显式已读和旧部署降级。
- [通知收件箱](notifications.md)（contract，最后核对 2026-11-16）：按需 cursor 翻页、无推送与轮询、账号围栏、已读语义。
- [首页最新分页](latest-feed-cursor.md)（contract，最后核对 2026-11-16）：游标、旧部署回退和密集边界。
- [精选书架的编辑端策展](featured-curation.md)（contract，最后核对 2026-11-25）：整份替换的写入、三态角色、
  回退顺序不可分辨带来的界面义务，以及锁住它的守卫测试。
- [分类目录的编辑端维护](taxonomy-maintenance.md)（contract，最后核对 2026-11-27）：只吃 `zh-CN` 的写侧、只有
  一页的目录、一个布尔收据给措辞划的上限，以及不给服务端替它补理由的界面。
- [离线书库](offline-library.md)（contract，最后核对 2026-11-16）：有界本地全文搜索、backend/语言隔离、清空范围与
  存储估算。
- [本机文章库的导出与导入](local-library-export.md)（contract，最后核对 2026-12-11）：整库一个文件的三种格式、有损转换怎么把丢
  了什么说出来、以及导入这一侧只认 backup、整库进整库出的边界。
- [发布队列](publish-queue.md)（contract，最后核对 2026-11-19）：离线/失败后的安全重试、幂等键、账号与后端隔离和
  已知限制。
- [SQLite 存储](sqlite-storage.md)（contract，最后核对 2026-12-11）：schema 版本（当前 25）、迁移、Isar 移除与降级限制。
- [未归属旧草稿](unclaimed-drafts.md)（contract，最后核对 2026-12-04）：保留、只读导出范围和降级风险。
- [分享与深链](deep-links.md)（contract，最后核对 2026-11-25）：出站分享 payload、`nowave://` 入站与通用链接的验收边界。
- [会话生命周期](session-lifecycle.md)（contract，最后核对 2026-11-16）：refresh 单飞、账号 fence、花费策略与改动守则。

## 架构、编辑器与后端集成

- [架构与约定](architecture.md)（contract，最后核对 2026-12-08）：目录分层、数据流、正文模型、Failure 契约、本地存储、
  首页离线范围、图片/媒体约定，以及**公共模块索引**（已有能力 → 入口符号 → 文件）；依赖注入模块在 `lib/di/`。

- [公共模块索引（可检索清单）](module-index.md)（contract，最后核对 2026-12-08）：机器可读目录 `docs/module-index.json`、
  检索入口 `python3 tool/module_index.py search`、覆盖规则与豁免流程，以及按文件查看的公开名清单。

- [冷启动与墨色幕布](startup.md)（contract，最后核对 2026-12-03）：`main` 之后不再 await 的启动顺序、幕布时序与
  原生静态启动图的边界。
- [界面设计系统](design-system.md)（contract，最后核对 2026-12-06）：色板与间距 token、共用组件目录、无障碍契约、Material 行动组件的分批迁移表。
- [编辑器收敛路线图](editor-architecture-roadmap.md)（contract，最后核对 2026-11-19）：唯一的传统编辑器、Markdown 与
  no-wave blocks 的互转、条件并发，以及本地块编辑原型的移除。
- [no-wave 传输层](nowave-transport.md)（contract，最后核对 2026-11-16）：URL 组合、响应信封映射与 401 重放决策。
- [后端差距摘要](backend-gaps.md)（contract，最后核对 2026-11-19）：客户端视角的当前差距与服务端待办。
- [no-wave API 差距](nowave-api-gap-audit.md)（contract，最后核对 2026-11-16）：指定审计快照的已接入与未接入能力。
- [API 连通性证据](api-connectivity-evidence.md)（contract，最后核对 2026-11-16）：探测、诊断和网络验证的证据边界。
- [API 重定向策略](api-redirect-policy.md)（contract，最后核对 2026-11-16）：HTTP 重定向的安全边界与客户端行为。
- [Supabase 到 no-wave 的迁移](supabase-to-nowave-migration.md)（contract，最后核对 2026-11-16）：历史迁移背景；
  旧快照的接口结论以较新的 API 差距审计和当前源码为准。
- [Notion 内容源评估](notion-content-source-assessment.md)（draft，最后核对 2026-12-11）：直接 Notion 数据库内容源
  的未实现评估；编辑器的 Notion bundle 导入/导出属于已接入的独立能力，行为说明见
  [功能清单](features.md)「Notion 导入 / 导出」，范围摘要见根 README「Notion 的范围」。

## 工程与质量门禁

- [Agent 开发流程](agent-development.md)（contract，最后核对 2026-12-08）
  验证与 PR 证据；会话平台若限定工作分支，应遵守该更高优先级的约束。
- [CI 可观测性](ci-observability.md)（contract，最后核对 2026-12-08）：失败证据与构建诊断。
- [人设巡检与 AI 真机测试员](agent-testers.md)（contract，最后核对 2026-11-19）：mobile-agent-testers 式的 6 人设 ×
  17 界面巡检（布局、点击区域、名称、对比度、截断、漏翻），以及手动跑真机代理的步骤。
- [路线图](roadmap.md)（contract，最后核对 2026-11-19）：已落地阶段与重点修复（开放工作以 issue 列表为准）。
- [代码健壮性审查](code-audit.md)（snapshot，最后核对 2026-11-19）：指定基线的已修复项与剩余风险。
- [未引用资源来源](assets-source/README.md)（contract，最后核对 2026-11-16）：保留在仓库、但不再随应用打包的历史图片。

## 已归档快照

归档资料保留当时的审计证据和结论，不应被当作当前功能、issue 或部署状态。

- [2026-11-02 全面代码审查](archive/comprehensive-code-review-2026-11-02.md)（snapshot，最后核对 2026-11-16）
- [2026-11-05 Issue 勘误与完成度核对](archive/issue-errata-2026-11-05.md)（snapshot，最后核对 2026-11-16）
