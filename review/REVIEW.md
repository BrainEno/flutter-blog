# No Wave（flutter-blog）全面代码评审

> 评审日期：2026-12-06
> 评审分支：`arena/cecaa323-flutter-blog`（基于 `main` 的 `274cdf74`）
> 仓库：`BrainEno/flutter-blog`
> 评审对象：项目整体（代码 + 文档 + 工程流程 + 已有 issue 状态）

---

## 摘要

### 一句话结论

**No Wave 是一个工程质量显著高于同规模开源项目的 Flutter 客户端**：它有
62 份带状态头与核对日期的文档、12 条 ADR、约 30 道自动守卫测试、6 关 CI、
85% 的覆盖率硬门禁、以及一份写给 AI Agent 的工程合同（`AGENTS.md`）。
本次评审**没有发现 P0 级问题**，也没有发现安全缺陷。

发现的问题集中在**「守卫的扫描面比规则窄」**这一类系统性缺口上：
项目用大量零容忍的扫描测试把「数字必须来自令牌」「组件必须用 NoWave*」
「文案必须走 ARB」等规则变成了 CI 门禁，但这些门禁的正则只覆盖了几种
具体写法，因此**其它写法的违规能悄悄通过**。由此派生出一批可以量化的
存量不一致（20 处透明度字面量、8 处图标尺寸字面量、26 个散落的分页/上限常量、
3 处硬编码点击区、75 处未迁移的原生 Material 组件）。

同时发现**文档与代码的三处实质漂移**（其中一处引用的 workflow 文件
在仓库全部历史里从未存在过），以及**一处已上线但完全没进 README 功能表的
功能**（「本机文章库」）。

### 关键数字

| 指标 | 数值 | 测量方式 |
| --- | --- | --- |
| Dart 源文件 | 502（`lib/`），约 72,500 行 | `find lib -name "*.dart"` |
| 测试文件 | 319，约 84,200 行 | `find test -name "*_test.dart"` |
| 文档 | 62 份，约 7,400 行 | `find docs -type f` |
| ADR | 12 条 + 索引 | `docs/adr/` |
| CI 作业 | 6 个（agent-contract / environment-contract / format / analyze / test / android-release） | `.github/workflows/ci.yml` |
| 覆盖率硬门禁 | 行覆盖率 ≥ 85% | `tool/ci/coverage_threshold.json` |
| 本次提交的问题 | 22 条现存问题（F-001 ~ F-022）+ 6 条优化建议（B-001 ~ B-006） | 本文 |
| 已有 open issue | 6 条（#364、#365、#367、#368、#377、#381） | `gh issue list` |

### 问题分布

| 严重程度 | 条数 |
| --- | --- |
| P0 阻塞 | 0 |
| P1 高 | 1（F-010） |
| P2 中 | 13 |
| P3 低 | 14（现存 8 + 未来优化 6） |

### 评分总览（10 分制）

每个维度一个分数与一句话结论。分数是**对评审时点（`main@274cdf74`）的
判断**，不是对后续状态的跟踪；下面的「常规评审维度」一节是同一个判断的
展开依据。

| 维度 | 评分 | 一句话结论 |
| --- | --- | --- |
| 功能完整度 | 8 | 读 / 写 / 发 / 评 / 离线 / 编辑台齐备；缺举报屏蔽与真部署验收 |
| 健壮性 | 9 | 账号围栏、幂等键、条件写、超时与退避都有一处定义与测试 |
| 可维护性 | 7 | 守卫测试齐全，但有 3 组循环依赖、目录命名不一、公共模块无索引 |
| 可观测性 | 8 | 无遥测（有意），但有脱敏诊断缓冲与用户主动导出 |
| 一致性（UI / 代码） | 7 | 令牌体系完整，但守卫扫描面有盲区，存量硬编码与原生组件仍在 |
| 文档健康度 | 7 | 62 份带状态头、CI 有门禁，但发现 3 处与代码漂移 |
| 安全与隐私 | 9 | 单一 launchUrl 门、URL 白名单、安全存储、无密钥入库，未发现高危 |
| 工程流程 | 9 | 6 关 CI、85% 覆盖率硬门禁、约 30 道守卫测试、AGENTS.md 合同 |
| Agent 友好度 | 8 | 工程合同 + ADR + 守卫齐备；先例会压过规则，公共模块找不到 |

### 最需要优先处理的 5 件事

1. **F-010（P1）** — 补齐设计令牌守卫的扫描面。这是 F-005 ~ F-009 的共同
   根因：不补扫描面，改完存量还会再长回来。
2. **F-017（P2）** — 修 `docs/troubleshooting.md` 里指向从未存在过的
   workflow 文件与三个不存在作业名的那一段。它在**新人的排障文档**里。
3. **F-008（P2）** — 26 个分页/上限常量仍散落在 `lib/features`，违反
   `AGENTS.md` 自己写下的「唯一归宿」约定；其中三处「一页多少」已经各自定义。
4. **F-011（P2）** — 标签页与分类页是两套平行实现，标题回退、失败文案、
   分页判据已经出现分歧。
5. **F-019 / F-018（P2）** — 「本机文章库」已上线、有独立路由、16 个文件，
   却不在 README 功能表与 `docs/features.md` 里；唯一提到它的索引行还写错了
   （说「为什么没有导入」，而导入已实现并成文）。

---

## 范围与方法

### 覆盖范围

| 区域 | 覆盖情况 |
| --- | --- |
| `lib/core/`（全部 13 个子目录、114 个 Dart 文件） | 逐文件阅读与静态扫描 |
| `lib/features/`（6 个 feature，365 个文件） | 全部目录结构、入口、bloc、仓库层；重点阅读 blog / local_library / auth / messages / notifications |
| `lib/di/`、`lib/boot/`、`lib/router/`、`lib/l10n/` | 全部阅读 |
| `test/`（319 个 `*_test.dart`） | 目录与守卫测试逐个阅读；未逐行阅读全部断言 |
| `docs/`（62 份） | 全部读取状态头与结构；对 30+ 份做代码比对 |
| `.github/`（6 个 workflow、2 个 issue 模板、dependabot、PR 模板） | 全部阅读 |
| `tool/`（59 个脚本）、`scripts/`（15 个脚本） | 全部列出；可执行者实跑 |
| `android/`、`ios/`、`macos/`、`windows/` | 目录与关键配置核对，未构建 |
| Git 历史 | 已 `git fetch --unshallow`，恢复 1101 个提交，用以判断文档与代码谁更新 |
| GitHub issues | 已拉取 6 条 open + 100 条 closed |

### 未覆盖范围

- **未运行 Flutter / Dart**：沙箱无 Flutter SDK（`which flutter dart` 无输出）。
  因此 `flutter test`（319 个测试文件）、`flutter analyze`、`dart format`
  **全部未执行**。本文对 Dart 代码的所有结论都来自静态阅读与文本扫描，
  不依赖运行结果。
- **未构建任何平台产物**：Android APK / iOS IPA / 桌面 runner 均未构建。
- **未连任何后端**：no-wave API 未部署、无 staging，#364 的集成验收无法执行。
- **未做真机 / 模拟器验证**：读屏、字号、键盘、视觉均未验证（#365 的范围）。
- **未做像素级视觉审查**：仓库无 golden 测试（`docs/visual-acceptance.md`
  写明「当前状态：未启用」）。
- **未审计 `no-wave` 后端仓库**：本文只按客户端视角记录后端差距。

### 使用过的检查方法与命令

```bash
# 结构与规模
find lib -name "*.dart" | wc -l ; find lib -name "*.dart" | xargs wc -l | tail -1
find test -name "*.dart" | wc -l
find docs -type f | wc -l

# 硬编码扫描（自写 Python 文本扫描）
#   十六进制颜色 / Color(0x…) / withAlpha(…) / Icon(size:) / Container(w,h)
#   / Size(w,h) / Divider(height|thickness) / Duration(...) / 顶层 const int
#   / 重复字符串 / URL 字面量

# 重复实现检测：标识符归一化后 14-gram 滑窗 + md5 分桶，跨文件计数
#   → category_articles_page ↔ tag_articles_page : 463 个相同窗口（占较小文件 77%）
#   → featured_shelf_page ↔ taxonomy_admin_page : 619
#   → change_email_page ↔ change_password_page : 523

# 循环依赖：文件级 import 图 + Tarjan 强连通分量
#   → 3 组：notion(4) / notion(2) / app_router(3)

# 死代码：文件级 import 图入度 + 公开符号跨仓引用计数（排除 part of 文件）

# 文档核对
#   → 对全部活文档套用 docs_contract_test 的「引用必须存在」逻辑
#   → 对全部活文档扩展 check_doc_claims.sh 的路径正则（lib|docs → 加
#      .github|tool|scripts|test|assets|android|ios|macos|windows）

# 可执行的 CI 门禁（本次实跑，全过）
bash tool/ci/check_doc_claims.sh            # ✓
python3 tool/ci/check_ci_tooling.py         # ✓
python3 tool/ci/check_core_dependencies.py  # ✓
bash tool/ci/validate_agent_contract.sh      # ✓
python3 -m unittest discover -s scripts/tests -p 'test_*.py'   # ✓ 34 项
python3 -m unittest discover -s tool/ci -p 'test_check*.py'     # ✓ 86 项
python3 -m unittest discover -s tool/release -p 'test_*.py'    # ✓ 16 项

# GitHub
gh issue list --state open --limit 100 --json number,title,labels
gh issue list --state closed --limit 100 --json number,title,closedAt
```

---

## 项目讲解与使用文档

> 本节面向不熟悉代码的项目负责人。术语第一次出现时用一句话解释。

### 3.1 项目全貌

#### 这是什么

**No Wave（无浪潮）** 是一个用 Flutter 写的**移动端博客客户端**，连接到你自己
托管的博客后端 no-wave（Node + TypeScript）。它让你在手机上读文章、写文章、
评论、点赞、收藏、管理分类目录，并能把内容离线带在身上。

- **Flutter** = Google 的跨平台 UI 框架，一份 Dart 代码同时编译成
  Android、iOS、macOS、Windows 应用。
- **Dart** = Flutter 使用的编程语言。
- **no-wave** = 本项目配套的博客服务端项目（另一个仓库），本仓库只是客户端。

#### 给谁用

- 主要用户：自建博客的作者本人，以及他们的读者。
- 读者拿到的是「一个能装在自己手机上的博客阅读器」；
- 作者额外得到「在手机上写稿、排版、插图、发布」的能力，以及一个
  「不联网也能写」的本地稿库。

#### 当前已实现的功能清单（依据代码，不是依据文档）

| 领域 | 代码里的实现位置 | 状态 |
| --- | --- | --- |
| 注册 / 登录 / 退出 / 改密 / 改邮箱 / 找回密码 | `lib/features/auth/`（39 个文件） | 已实现 |
| Markdown 编辑器（格式工具栏、图片上传、专注模式、实时高亮） | `lib/features/blog/presentation/editor/` | 已实现 |
| 分页 Feed（最新 / 精选 / 收藏榜 / 关注） | `lib/features/blog/presentation/blocs/blog*` | 已实现 |
| 标签浏览 / 分类目录浏览 | `tag_articles_*` / `category_articles_*` | 已实现（两套平行实现，见 F-011） |
| 文章搜索 + 最近搜索记忆 | `blog_search_bloc.dart` | 已实现 |
| 离线缓存阅读 + 本地全文检索（离线书库） | `sqlite_blog_cache.dart` | 已实现 |
| **本机文章库**（不登录也能写、整库导出 / 导入） | `lib/features/local_library/`（16 个文件） | 已实现，**但 README 功能表里没有**（F-019） |
| 点赞 / 收藏列表 | `blog_liked_bloc.dart` | 已实现 |
| 嵌套评论（纯文本、幂等发送） | `comment_bloc.dart` | 已实现 |
| 评论编辑 | `comment_edit_guard.dart` | 已实现 |
| 公开作者主页 / 关注 / 粉丝 / 作者目录与搜索 | `lib/features/user/`（46 个文件） | 已实现 |
| 通知收件箱 / 私信 | `lib/features/notifications/`、`lib/features/messages/` | 已实现 |
| 阅读历史（带「读到 42%」标记）/ 长文目录 | `reading_history_store.dart`、`article_outline_sheet.dart` | 已实现 |
| 系统朗读（read-aloud）/ 分享面板 / `nowave://` 深链 | `lib/features/blog/presentation/read_aloud/`、`lib/core/utils/article_share.dart` | 已实现 |
| 本地草稿（2 秒防抖自动保存）+ 离线发布队列（幂等键重试） | `sqlite_draft_store.dart`、`publish_queue_runner.dart` | 已实现 |
| 精选书架策展（编辑者，20 篇上限） | `featured_shelf_repository_impl.dart` | 已实现 |
| 分类目录维护（新建 / 删除，编辑者） | `taxonomy_admin_repository_impl.dart` | 已实现 |
| Notion bundle 导入 / 导出（经后端处理） | `lib/features/blog/data/notion_{import,export}/` | 已实现 |
| 中文 / 英文界面 | `lib/l10n/app_{zh,en}.arb`（各 1074 个键，完全对齐） | 已实现 |
| 数据导出（JSON，**不是完整备份**） | `user_data_export.dart` | 已实现 |
| 举报 / 屏蔽 | — | **未实现**（依赖后端，见 #18） |
| 通用链接 / App Links / Universal Links | 客户端解析已就绪 | **未完成**（依赖域名部署，见 #367） |
| 生产签名与发布 | `tool/release/` 齐备 | **未执行**（见 #368） |

#### 「文档说有、代码里没有」与「代码里有、文档没说」

- **文档说有、代码里没有**：无。逐条核对了 README 功能表 14 行与
  `docs/features.md` 的展开条目，除下面两条边界说明外均能在代码里找到实现。
- **代码里有、文档没说**：
  1. **本机文章库**整条功能（F-019）——16 个文件、完整界面、独立路由，
     无后端时的默认入口，README 与 `docs/features.md` 都没有；
  2. **本地文章库导入**（F-018）——`docs/README.md` 的索引行还写着
     「为什么没有导入」，而导入已实现并有专章。

#### 项目所处阶段：**可用（接近稳定），但尚未做真实部署验收**

依据：

- 工程侧：6 关 CI、85% 覆盖率硬门禁、30+ 道守卫测试、12 项 ADR 决策记录、
  1,101 个提交、7,368 行文档——这些都指向「长期维护中」而非原型。
- 功能侧：核心用户流程（读、写、发、评、离线）都有实现与测试。
- **但**：`docs/troubleshooting.md`、`docs/accessibility.md`、
  `docs/publish-queue.md` 多处写着「沙箱里没有设备与后端，因此未执行」；
  6 条 open issue 里有 4 条（#364、#365、#367、#368）是**真实部署 / 真机**
  验收，全部未做。#377 与 #381 的代码已全部落地，只差 owner 在真实部署上点一次。

结论：**代码可以交付，功能可以演示，但「在真实后端与真机上完整可用」尚未被
证据支持**。这是当前最大的风险点，且它不是代码问题。

---

### 3.2 技术栈说明

| 项 | 版本 / 选择 | 在本项目里负责什么 | 通俗解释 | 风险与替代 |
| --- | --- | --- | --- | --- |
| Flutter | **3.47.8 严格锁定**（`tool/flutter_version.txt`） | 整个 UI 与跨平台构建 | 一套代码写四个平台的界面 | 版本较新（3.x 系列），锁定策略合理；release 构建严格校验，本地脚本只警告 |
| Dart | `>=3.10.0 <4.0.0` | 语言 | Flutter 的语言 | 与 Flutter 3.47.8 匹配，无风险 |
| 状态管理 | `flutter_bloc` ^9.1.2 | UI ↔ 业务逻辑 | 一个「消息盒子」：界面发事件、bloc 处理并回状态 | 与仓库的 `Bloc`/`Cubit` 风格一致，无第二套状态管理 |
| 依赖注入 | `get_it` ^9.3.0 | 全局服务定位 | 一个「总机」：谁需要什么服务就向它要 | `lib/di/` 按 feature 分模块注册，有测试解析每一个注册类型 |
| 路由 | `go_router` ^18.1.4 | 页面导航与深链 | 一张「地图」：URL ↔ 页面 | 支持 `nowave://` 自定义 scheme；App Links 需要原生配置（#367） |
| 本地数据库 | `drift` 2.35.4（SQLite） | 离线缓存、草稿、发布队列、阅读历史、主题偏好 | 本机上的一个小数据库文件 | **Isar 已在 #107 移除**（上游不再维护），是一次正确的止损 |
| 网络 | `http` ^1.6.0 | REST 客户端 | 发 HTTP 请求的底层库 | 客户端很薄，`NowaveApiClient` 负责信封拆解、超时、401 重放、禁重定向 |
| 错误模型 | `fpdart` ^1.1.1 | `Either<Failure, T>` | 「要么成功，要么失败，且失败有类型」 | 全仓统一，仓库是唯一把异常翻译成 `Failure` 的地方 |
| 本地化 | `flutter_localizations` + ARB | 中英界面 | 一个翻译表文件 | 两个 `.arb` 各 1074 键，**完全对齐**；有测试禁止硬编码文案 |
| 图片 | `cached_network_image` ^4.0.7 | 封面 / 头像加载与缓存 | 会记住看过图片的软件 | 配合 `memCacheWidth` 控制解码内存，8 处调用都做了尺寸约束 |
| 图片处理 | `image` ^4.13.1 | 封面裁剪（纯 Dart isolate） | 不依赖原生库的裁图工具 | 选纯 Dart 是为了不加原生插件，合理 |
| 安全存储 | `flutter_secure_storage` ^11.2.0 | 会话令牌 | 把密码放进手机钥匙串而不是普通文件 | #46 落地；有 SQLite → 安全存储的迁移垫片（见 F-023 之外的遗留讨论） |
| 深链 / 分享 | `url_launcher` ^6.3.1、`share_plus` ^13.3.1 | 打开外链、系统分享面板 | 把内容交给系统分享面板 | **`launchUrl` 全仓只有 1 处调用**（统一的「门」），有守卫测试保证 |
| 文件选择 | `file_selector` ^1.1.0 | Notion / 本机库导入选文件 | 系统文件选择器 | 无需存储权限，好 |
| 其它 | `dotted_border`、`uuid`、`equatable`、`package_info_plus`、`image_picker` | 零散用途 | — | 依赖总数克制（约 25 个直接依赖） |

**技术栈的一致性问题（未发现）**：

- 没有两套状态管理、没有两套路由、没有两套 HTTP 客户端。
- 依赖声明全部是 caret 范围，但 `drift` 与 `sqlite3` 被**精确钉住**
  （`drift: 2.35.4`、`sqlite3: ^3.9.2`），理由写在 `pubspec.yaml` 注释里：
  sqlite3 的 native build hook 会进入移动端产物，所以它的升级必须在
  Android/iOS job 上审。**这是本仓库依赖管理做得最好的一处。**

---

### 3.3 架构与实现思路

#### 整体架构

```
用户操作
   │
   ▼
Presentation（页面 / 组件）        lib/features/*/presentation/
   │  发事件、读状态、拼文案
   ▼
Bloc / Cubit（状态机）             lib/features/*/presentation/bloc(s)/
   │  处理事件，发新状态
   ▼
Usecase（一个动作）                lib/features/*/domain/usecase(s)/
   │  参数 → 调仓库 → 返回 Either<Failure, T>
   ▼
Repository（端口 + 实现）          domain/repositories/  +  data/repositories/
   │  唯一把异常翻译成 Failure 的地方
   ▼
Datasource（远端 / 本地）          data/datasources/  +  core/storage/
   │
   ▼
no-wave REST API  /  本机 SQLite
```

横向的三条基础设施带：

- `lib/core/` —— 与业务无关的基础设施：HTTP 客户端与会话、存储、主题、
  本地化、**设计令牌**、配置常量、错误模型、工具函数。**core 不得依赖 feature**
  （`tool/ci/check_core_dependencies.py` 与 `layering_test.dart` 双重强制）。
- `lib/di/` —— 依赖注册模块，一个 feature 一个文件，由 `app_modules.dart` 汇总；
  `lib/init_dependencies.dart` 只是组合根，**149 行**（约定上限 150）。
- `lib/router/` —— `go_router` 路由表 + `RoutePaths`（所有地址常量）。

#### 5 条核心流程

**① 冷启动**
`lib/main.dart` → 全局错误钩子 → `lib/app.dart` → `lib/boot/` 编排：
打开 SQLite（带启动期占用重试）→ 恢复会话（≤3 秒）→ 恢复语言（≤2 秒）→
拉起「墨色幕布」→ 路由就绪。幕布最短 1.4 秒、最长 4.5 秒 bail——
**幕布不是「假装在加载」，它的时长有依据**（`AppDurations.splashBail`）。

**② 读一篇新文章**
Feed 页 `blog_bloc` → `GetAllBlogs` → `BlogRepository` →
`BlogRemoteDataSource` → `NowaveApiClient`（拆 `{data:…}` 信封）→
列表 → 点开 → `blog_viewer_page` → `BlogViewerCubit` → 正文由
`markdown_renderer.dart` 自己渲染（**从不构建或执行 HTML**）。
同时写阅读历史（本地）并触发封面缓存。

**③ 写一篇并发布**
`blog_editor_page` → `editor_session_coordinator.dart`（526 行，拆成
`_EditorCoverSelection` / `_EditorDraftLifecycle` / `_EditorPublishFlow`
三个 mixin）→ 正文 2 秒防抖自动存本地草稿 → 发布时先上传封面并把
`cover_url` 落盘 → `POST /articles` 带 `Idempotency-Key` →
服务端用**条件写**（`version`）防覆盖 → 冲突则弹「版本冲突复核」面板。
离线则进发布队列，按 `AppDurations.publishRetrySchedule`
（1/5/15/60/180 分钟）重试。

**④ 离线阅读**
Feed 拉到的文章写进 SQLite（`blog_cache_max_rows = 500`）→
「离线书库」页做**有界本地全文检索**（按后端与内容语言隔离）→
文章页读缓存并标注来源。

**⑤ 诊断**
`AppLogger` 把失败记进**进程内有界缓冲**（24 小时窗口）→
用户在「关于 → 诊断」页手动查看 / 复制 / 导出（脱敏）→ 交给系统分享面板。
**应用没有任何遥测、不会自动上传任何东西。**

#### 关键设计决策（与代价）

| 决策 | 理由 | 代价 |
| --- | --- | --- |
| **无遥测** | 隐私优先 | 出问题只能靠用户主动导出诊断；排障链路更长（#364 / #365 都需要人工） |
| **本地优先 + 认证隔离** | 没后端也能写（`/local` 路由） | 两套内容源路径要维护（ADR 0004） |
| **单一 `launchUrl` 门** | 服务端可控的地址只有这一个出口 | 每加一个外链都要改这一个文件 |
| **条件写 + 幂等键** | 不覆盖别处的修改；重试不产生重复文章 | 后端必须支持，否则功能降级（#364 待验） |
| **设计令牌 + 零容忍守卫** | 界面统一 | 初期迁移成本高；**扫描面不全时会产生「假绿」（F-010）** |
| **Isar → Drift/SQLite** | Isar 上游停止维护 | 迁移写在了 ADR 0002 / 0006 / 0007 |

#### 数据与状态管理

- **存在哪**：本机 SQLite（`belog.sqlite`）+ 平台安全存储（会话令牌）。
- **怎么流**：UI → Bloc → Usecase → Repository → Datasource；
  Repository 是唯一把异常翻译成 `Failure` 的地方。
- **谁负责改**：只有 Repository / Datasource 写库；UI 不直接碰存储端口。
- **账号围栏（session fence）**：每个写操作带
  `NowaveSessionFence(userId, generation)`，服务端回包前本地校验账号没变，
  防止「A 账号的响应落到 B 账号的界面上」。

#### 配置体系

| 配置 | 来源 | 优先级 | 必填 |
| --- | --- | --- | --- |
| `API_BASE_URL` | `env.json` → `--dart-define-from-file` | 编译期常量（`String.fromEnvironment`） | 否（留空 = local-only 模式） |
| `WEB_BASE_URL` | 同上 | 同上 | 否（留空则站点相对资源/头像显示中性占位） |
| 时长 / 超时 / 退避 | `lib/core/config/app_durations.dart` | 代码常量 | — |
| 页大小 / 上限 | `lib/core/config/app_limits.dart`（**但 26 个同类常量仍在外面**，F-008） | 代码常量 | — |
| 路由地址 | `lib/router/route_paths.dart` | 代码常量 | — |
| 主题 / 语言偏好 | 本机 SQLite `metadata` 表 | 运行时 | — |

**`env.json` 会编译进应用，里面不能放任何秘密**（仓库没有客户端密钥，
鉴权完全在服务端）。

#### 对外接口

- **REST（客户端 → no-wave）**：`/api/v1/...`；客户端负责 URL 组合、
  信封拆解、每段 30 秒超时、401 单次重放、**拒绝一切重定向**。
- **CLI**：`scripts/run_android.cmd` / `run_ios.sh`（一键脚本）、
  `tool/export_unclaimed_drafts.py`（导出未归属旧草稿）。
- **平台通道**：`belog/read_aloud`（朗读）、系统分享面板、`nowave://` 深链。
- **插件点**：无（应用不做插件）。

#### 目录结构导览与建议阅读顺序

```
lib/main.dart                 入口 + 全局错误钩子
lib/app.dart                  MaterialApp / 主题 / 路由挂载
lib/boot/                     冷启动编排（先读这里，理解启动顺序）
lib/core/config/              时长与上限常量（改行为先看这里）
lib/core/design/              设计令牌 + NoWave* 组件（改界面必读）
lib/core/nowave/              HTTP 客户端、会话、传输层（改接口必读）
lib/core/error/               Failure 契约与异常映射
lib/core/storage/             Drift 数据库与 schema 版本
lib/features/<f>/data/        数据源与仓库实现
lib/features/<f>/domain/      实体、仓库端口、用例
lib/features/<f>/presentation/ Bloc / 页面 / 组件
lib/di/                       依赖注册（新增功能要在这里登记）
lib/router/                   路由表与地址常量
```

**建议阅读顺序**：① `README.md` → ② `docs/README.md`（索引）→
③ `AGENTS.md`（工程合同）→ ④ `docs/architecture.md` →
⑤ `lib/core/design/design_tokens.dart` → ⑥ 挑一个 feature 顺着
UI → Bloc → Usecase → Repository → Datasource 读一遍。

#### 最容易踩坑的地方

1. **`lib/core` 不得依赖 `lib/features`**——改 core 前先看
   `layering_test.dart`，否则 CI 直接红。
2. **不要在页面里写数字**——`no_magic_numbers_test.dart` 的 `ceiling = 0`。
   但注意：**它只看 5 种写法**（F-010），`Icon(size: 20)` 能混过去。
3. **不要写 `context.push('/xxx')`**——地址必须走 `RoutePaths`
   （`route_paths_guard_test.dart`）。
4. **不要新建 `TextButton` / `AlertDialog`**——业务动作走 `NoWaveButton`
   （`component_usage_guard_test.dart`）。
5. **不要改 `coverage_threshold.json` 的下限**——只升不降。
6. **不要碰 `belog` 这几个名字**（Dart 包名、`BELOG_*`、`belog.sqlite`、
   `belog.exe`、`belog/read_aloud`）——改了就破坏构建或让本地数据变孤儿。
7. **`lib/init_dependencies.dart` 不得超过 150 行**——新增注册写进
   `lib/di/<feature>_module.dart`。

---

### 3.4 部署与运行指南

> **验证状态说明**：本次评审环境**没有 Flutter / Dart SDK**，因此下面凡是
> 标注 ⚠️ **未验证** 的，都是依据仓库脚本与 CI 配置的**静态推断**；
> 标注 ✅ 的，是本次评审**实际执行并观察到成功退出**的。

#### 环境要求

| 项 | 要求 | 依据 |
| --- | --- | --- |
| Flutter | **3.47.8**（严格锁定，CI 与发布构建校验） | `tool/flutter_version.txt`、`.github/workflows/ci.yml` 的 `FLUTTER_VERSION` |
| Dart | `>=3.10.0 <4.0.0` | `pubspec.yaml` |
| JDK | 17 | `ci.yml` 的 `setup-java` |
| Android SDK / Xcode | 构建 Android / iOS 所需 | `ci.yml`、`docs/local-development.md` |
| 外部账号与密钥 | **无**（客户端不嵌入任何密钥） | `lib/core/secrets/app_secrets.dart` |
| 后端 | 可选的 no-wave 部署（不配也能用本地文章库） | `README.md`「快速开始」 |

#### 本地开发环境（照做即可）

```bash
# 1. 配置（Windows 用 copy，macOS/Linux 用 cp）
cp env.example.json env.json
# 然后编辑 env.json：
#   API_BASE_URL = 你的 no-wave API origin（不带 /api/v1、不带路径、不带凭据）
#   Android 模拟器访问宿主机用 http://10.0.2.2:端口
#   WEB_BASE_URL 可留空
# 提示：env.json 会编译进应用，绝不要放秘密。

# 2. 依赖
flutter pub get

# 3. 运行
flutter run --debug --dart-define-from-file=env.json

# 4. 测试与检查
flutter analyze --fatal-infos
flutter test --coverage
dart format --output=none --set-exit-if-changed <改动的文件>
```

**一键脚本**（Windows 双击 `scripts\run_android.cmd`；macOS `./scripts/run_ios.sh`）：
首次会提示输入 API origin 并生成 `env.json`。

**启动成功的标志**：看到「墨色幕布」（纸墨两色、6 竖列、计数器从 000 走到 100）
→ 进入 Feed。若 `API_BASE_URL` 为空，会直接进入 `/local` 本机文章库
（这是**正常的 local-only 模式**，不是错误）。

**验证过的仓库自带门禁** ✅（本次实跑，全过）：

```
bash tool/ci/check_doc_claims.sh            → 通过
python3 tool/ci/check_ci_tooling.py         → 通过
python3 tool/ci/check_core_dependencies.py  → 通过
bash tool/ci/validate_agent_contract.sh      → 通过
python3 -m unittest discover -s scripts/tests -p 'test_*.py'  → 34 项全过
python3 -m unittest discover -s tool/ci -p 'test_check*.py'    → 86 项全过
python3 -m unittest discover -s tool/release -p 'test_*.py'   → 16 项全过
```

⚠️ **未验证**：`flutter pub get` / `flutter analyze` / `flutter test` /
`flutter build apk`（无 Flutter SDK）。

#### 构建与生产部署

**推荐方式：走 CI 手动工作流**（仓库不提供本地生产构建路径）。

1. 合并到 `main`。
2. Actions → **Build personal mobile packages** → 手动触发（`mobile-packages.yml`）。
3. 选 `target`（`ios` / `android` / `both`）、填 `api_base_url` /
   `web_base_url`（或用仓库变量）、选 Android 的 `personal`（自己的稳定签名
   key）或 `debug`（临时测试 key）、按需填 `build_number`。
4. 下载 Artifacts（外层 ZIP 里才是真正的 `.ipa` / `.apk`）。
   `SHA256SUMS.txt` 用来核对完整性，`BUILD-INFO.txt` 记录提交、版本与产物类型。
   Artifact 保留 30 天。
5. iOS 的 IPA 需要用 AltStore Classic 以个人 Apple ID 重签。

**正式发布**：`.github/workflows/release.yml`（tag 触发）。门禁包括 tag 必须在
`main`、必须走 `production` environment、application ID / 证书指纹 / API origin
必须显式提供。

**回滚方法**：Android 与 iOS 都是**版本码单调递增**的安装模型，回滚 = 用
**更高的版本码**重新发一个旧内容的包（不能直接降版本码安装）。回滚前请确认
旧版本的数据库 schema 版本能被新版本读取——`docs/sqlite-storage.md` 的版本表
给出每一级的迁移方向。⚠️ 未验证（未做真实发布演练，见 #368）。

#### 升级、数据迁移与备份

- **本地 schema**：`AppDatabase.schemaVersion` 当前为 **v23**（本次评审从
  `docs/sqlite-storage.md` 与 `app_database.dart` 的 `onUpgrade` 阶梯逐级比对，
  两者一致；`check_doc_claims.sh` 有一道专门的门在守这件事）。
- **迁移原则**：`onUpgrade` 阶梯里每个版本都必须在文档表里有一行；
  被移除的步骤必须写明「dropped in vN」。这是 CI 检查的。
- **不做破坏性迁移**：不删草稿、不清偏好。旧数据孤儿（未归属旧草稿）会被保留，
  只能只读导出。
- **备份**：**没有内建的完整备份**。能做的有两条：
  ① 本机文章库「整库导出」成一个文件（`docs/local-library-export.md`）；
  ② 「数据导出」导出资料 + 最多 100 篇作品的**部分文字** JSON。
  **两者都不是可恢复的完整备份。**
- **会话令牌**：存平台安全存储；SQLite 里可能还有一份 legacy 副本，
  迁移时**先写后读再删**，读不到就不删。

#### 常见启动与部署错误排查

`docs/troubleshooting.md` 已有清单；下表补上本次评审发现的问题。

| 现象 | 可能原因 | 解决办法 |
| --- | --- | --- |
| `flutter pub get` 报 `wrong content-hash` | Pub 镜像返回的归档与 `pubspec.lock` 不符 | **不要**改锁文件哈希或关校验；`run_android.cmd` 会自动重试一次官方源。⚠️ 该文档段落里引用的 workflow 名是错的（F-017），以本文为准 |
| `flutter pub get` 版本求解失败（sqlite3/hooks/record_use/meta） | SDK 太旧 | 升级 SDK。**不要**降低 `pubspec.yaml` 里的 `sqlite3: ^3.9.2` 下限 |
| 白屏 / 卡在幕布 | 后端不可达，或启动期存储被占 | 幕布最多 4.5 秒后 bail，之后应显示应用自己的错误态；`docs/troubleshooting.md` 有对应条目 |
| 「无法连接到网络」 | `API_BASE_URL` 指向设备访问不到的主机 | Android 模拟器用 `http://10.0.2.2:端口`；真机用局域网 IP |
| 明文 HTTP 被拒 | Android 9+ 默认禁明文 | 仓库有 debug 变体的网络策略开关（`tool/ci/check_android_debug.sh` 会检查） |
| 找不到 `flutter-test.yml` 这个 CI 文件 | **文档错误**，该文件从未存在 | 见 F-017；真实的是 `.github/workflows/ci.yml` |

---

### 3.5 用户手册

> 面向最终使用者。命令 / 点击路径均来自代码与 ARB 文案。

#### 快速上手（5 分钟）

1. 装好 App（见 3.4 的「安装包与发布」）。
2. 首次打开：**不用登录也能用**——直接进入「本机文章库」写稿。
   要读服务器上的文章，请在设置里填入 API 地址后重新登录。
3. 想读别人的博客：登录 → 首页 Feed。
4. 想写：点右下角「+」→ 写标题和正文 → 「发布」。
   （离线时会进发布队列，有网后自动重试。）

#### 核心功能怎么用

**写一篇并发布**

1. 首页右下角「+」，或个人中心「撰写新文章」。
2. 写标题（必填）和正文（必填）。正文是 **Markdown**：工具栏有 H2–H4、
   粗/斜/删除线/下划线、代码、引用、列表、链接、插入图片。
3. 封面可选；从相册选图会先进裁剪页（16:10）。
4. 标签可选（诗歌 / 小说 / 原创 / 其他）；分类由编辑台维护。
5. 点「发布」。若此时离线，条目会进入发布队列并自动重试
   （1 / 5 / 15 / 60 / 180 分钟）。

**读一篇**

1. Feed 里点一篇 → 进入阅读页。
2. 阅读页有长文目录、字号调节（5 档）、系统朗读、分享、收藏、点赞。
3. 读完会有「文末小方块」标记；阅读历史在个人中心。

**离线读**

- Feed 拉过的文章自动进本地缓存（最多 500 篇）。
- 搜索页 → 「离线书库」，可在无网时检索当前服务器 / 内容语言下的缓存。

**评论 / 回复 / 编辑**

- 文章文末评论区。评论是**纯文本**、可嵌套回复。
- 已发的评论可以编辑（有时间戳保护）。

**管理分类目录（编辑者）**

- 个人中心 → 「分类目录维护」→ 新建 / 删除。
- 页面会明确写「这是目录的一页，不是目录的全部」——该目录是分页的。

**整理精选书架（编辑者）**

- 个人中心 → 「精选书架」→ 增删、上下移 → 保存（整份覆盖）。
- 保存前会二次确认；如果这台服务器还没人排过书架，你看到的是服务端按篇幅
  排的默认列表——页面会写明这一点。

**导出我的数据**

- 个人中心 → 导出（JSON，交系统分享面板）。
- ⚠️ **这不是完整备份**：最多 100 篇、作品正文只是部分文字。

**本机文章库（不登录也能用）**

- 列表页右上角两个图标：`ios_share` 导出**整个库**，
  `file_download` 从一个文件**整库导入**。
- ⚠️ 导入**只认 backup 格式**，而且是**整库替换**，不能挑篇。

#### 常见场景示例

| 场景 | 怎么做 |
| --- | --- |
| 地铁里写稿 | 直接进「本机文章库」，不登录也行；写完导出文件，回家导入 |
| 换手机 | 本机文章库导出 → 传到新手机 → 导入。⚠️ 整库替换 |
| 服务端改了我的文章 | 编辑时保存会提示「版本冲突」，让你复核最新内容再决定 |
| 一直显示「离线」 | 检查 API 地址；Android 模拟器用 `10.0.2.2` |
| 评论发不出去 | 离线时评论会留在本机（按账号隔离），有网后重发 |

#### 常见问题与故障排除

| 现象 | 说明 |
| --- | --- |
| 头像不显示 | `WEB_BASE_URL` 没配时，站点相对头像显示中性占位（**不会**从 API 地址猜） |
| 分享出去的链接打不开 | 需要 `WEB_BASE_URL`；通用链接还需要服务器托管关联文件（#367） |
| 通知 / 私信角标数字偏小 | 私信角标是**最近若干个会话**的近似值，不是全信箱总数（F-012） |
| 分类列表看起来不完整 | 目录是分页的，页面已写明「这是目录的一页」 |
| 朗读没有声音 | 依赖系统语音引擎；设备需装有对应语言包（`docs/read-aloud.md`） |

#### 已知限制

- 没有举报 / 屏蔽功能（等后端）。
- 通用链接 / App Links 未配置（#367）。
- 数据导出不是完整备份；本机库导入只认 backup 且整库替换。
- 离线书库是**有界**检索，不是全库索引。
- 真机无障碍（读屏 / 最大字号）尚未验收（#365）。
- 部分文章正文若无法用 Markdown 无损表示，只能到网页端编辑。

---

### 3.6 开发者上手手册

> 面向未来接手项目的开发者或 AI Agent。

#### 加一个新功能的标准流程

1. **先检索，再动手**（防止重复实现）——见下面的检查清单。
2. **选层**：UI → `features/<f>/presentation/`；业务规则 →
   `features/<f>/domain/`；IO → `features/<f>/data/`；通用设施 → `lib/core/`。
3. **写实体与端口**（domain）：纯 Dart，不带 Flutter 类型，不带数据库注解。
4. **写实现**（data）：异常在这里翻译成 `Failure`。
5. **写 UseCase**：一个动作一个类，输入参数对象、输出 `Either<Failure, T>`。
6. **写 Bloc**：页面级，页面创建销毁时随之销毁（`lib/router/app_router.dart` 的
   `BlocProvider` 在路由层）。
7. **注册依赖**：在 `lib/di/` 新建或修改模块，并在 `lib/di/app_modules.dart`
   登记；在 `test/unit/di/app_modules_test.dart` 加一行
   （该测试会从真实模块解析每一个注册类型）。
8. **加路由**：地址常量写进 `lib/router/route_paths.dart`，**页面不写
   `context.push('/…')`**。
9. **加文案**：写进 `lib/l10n/app_zh.arb` 与 `app_en.arb` **两个**目录
   （`ui_copy_literals_test.dart` 禁止硬编码文案；CI 里有 ARB 双向对账）。
10. **写测试**：至少一条单元 + 一条 widget。
11. **跑检查**（见下）。
12. **提 PR**：分支名 `fix|feat|chore/issue-N-<短描述>`，PR 里写清
    「跑了什么命令、结果是什么、没跑什么」。

#### 开发前检查清单

复制到每个 PR 的自检里：

**防重复实现**
- [ ] 先搜 `lib/core/utils/`、`lib/core/common/widgets/`、
      `lib/core/design/components/`、`lib/core/config/` 有没有现成的
      （`docs/architecture.md` 的「公共模块索引」若已补上，从那里查）。
- [ ] 搜 `lib/features/*/domain/usecase*`：这个动作是不是已经有了？
- [ ] 搜同义的 bloc：有没有另一个 feature 已经做过同一件事
      （本次评审就发现 tag/category 两套平行实现）。

**防硬编码**
- [ ] 页面里没有数字字面量（间距 / 圆角 / 字号 / 图标尺寸 / 透明度 / 点击区）。
- [ ] 需要的新数值是否该进 `design_tokens.dart` / `app_limits.dart` /
      `app_durations.dart`？
- [ ] 注意：`no_magic_numbers_test.dart` **只看 5 种写法**，
      `Icon(size:)`、`Size(w,h)`、`withAlpha()`、`Divider(thickness:)` 会漏。

**防风格不统一**
- [ ] 业务动作是 `NoWaveButton`（不是 `TextButton`/`FilledButton`）。
- [ ] 确认框是 `showNoWaveConfirmDialog`（不是 `AlertDialog`）。
- [ ] 新组件已进 `docs/design-system.md` 的组件表（否则
      `docs_contract_test.dart` 会红）。
- [ ] 文案走 `context.l10n`，不写死。

**防文档过期**
- [ ] 改了行为就改对应文档，并在状态头更新「最后核对：日期 @ commit」。
- [ ] 文档里引用的文件路径都存在。
- [ ] README 的功能表与 `docs/features.md` 同步更新。

**提交前**
```bash
dart format --output=none --set-exit-if-changed <每个改动的 .dart 文件>
flutter analyze --fatal-infos
flutter test --coverage
flutter build apk --release        # 涉及原生改动时
```

#### 入口文档建议

| 文档 | 现状 | 建议 |
| --- | --- | --- |
| `README.md` | 良好，是入口 | **补「本机文章库」一行**（F-019） |
| `AGENTS.md` | 优秀，工程合同 | 加一句「守卫的扫描面有限，`Icon(size:)` 等写法目前不被拦截」（F-010） |
| `ARCHITECTURE.md` | **不存在** | 新建，内容 = 本文 3.3 的目录导览 + 5 条核心流程 + 公共模块索引（B-005） |
| `docs/architecture.md` | 存在，讲分层与数据流 | 加「公共模块索引」一节（B-005） |
| `docs/README.md` | 索引完整 | 修 F-018 那行；加类别与核对日期列（F-021） |

---

### 3.7 术语表与常见疑问

#### 术语表

| 术语 | 一句话解释 |
| --- | --- |
| **no-wave** | 本项目配套的自托管博客后端（Node + TypeScript），另一个仓库 |
| **ADR** | Architecture Decision Record，架构决策记录；本仓库有 12 条，记录「为什么这么做」 |
| **设计令牌（design token）** | 设计系统里的「常量表」：间距、圆角、字号、颜色、动效都从这里读，页面不自己写数字 |
| **守卫测试（guard test）** | 一种「扫描源码、发现违规就红」的测试。本仓库有约 30 个 |
| **冻结预算（frozen budget）** | 守卫里的一张表：记着「这个文件现在有多少处违规」，只许降不许升 |
| **DRY / 单一归宿** | 同一个数值只在一个地方定义，别处都引用它 |
| **Either\<Failure, T\>** | fpdart 的「二选一」类型：要么拿到数据，要么拿到一个带错误码的失败 |
| **Failure** | 统一错误模型；带稳定 `code`，界面按 code 本地化，不直接显示异常原文 |
| **Usecase** | 一个业务动作（例如「按标签浏览」），把参数变成 `Either<Failure, T>` |
| **Bloc / Cubit** | flutter_bloc 的状态管理单元；Bloc 处理事件，Cubit 直接暴露方法 |
| **session fence（账号围栏）** | 每次写操作带上的「我是谁 + 第几代会话」标记，防止响应落到别的账号 |
| **条件写（conditional write）** | 带版本号的写入：服务端发现版本变了就拒绝，而不是覆盖 |
| **幂等键（idempotency key）** | 一个请求的唯一标识；重发同一个键，服务端不会创建第二份 |
| **nowave:// 深链** | 自定义 scheme 的应用内跳转，如 `nowave://article/<slug>` |
| **App Links / Universal Links** | 让 `https://` 链接直接打开 App，需要服务器托管关联文件 + 原生配置 |
| **local-only 模式** | 没配 API 地址时的模式：只有本机文章库，没有网络客户端 |
| **localAutosaveDebounce / editorAutoSave** | 前者 800ms（Local 编辑器），后者 2 秒（服务器编辑器）——两个不同的自动保存节奏 |

#### 「我最该搞清楚的 10 个问题」

**Q1. 这个 App 现在到底能干什么？**
答：能读、能写、能离线读、能评论、能导出。**没做**的是举报屏蔽、通用链接、
生产签名与真机无障碍验收（见 3.1 的功能表）。

**Q2. 它需要我的服务器吗？**
答：不需要也能用——不配 API 地址就直接进入本机文章库写稿。配置后才有服务器内容。

**Q3. 代码是 AI 写的，我能信吗？**
答：可以信到「工程质量高」这一层。证据：1101 个提交、6 关 CI、85% 覆盖率硬门禁、
30+ 道守卫测试、12 条 ADR、每一处关键决策都有注释解释**为什么**。
但**不能**信到「已在真实环境验证」这一层——那 4 条真机/真部署验收都还没做。

**Q4. 我该从哪里开始读代码？**
答：`README.md` → `docs/README.md` → `AGENTS.md` → `docs/architecture.md` →
挑一个 feature 顺着 UI → Bloc → Usecase → Repository → Datasource 读一遍。

**Q5. 最容易改坏的地方是哪儿？**
答：① `lib/core` 反向依赖 feature；② 页面里写数字；③ 页面里写路由地址；
④ 改 `belog` 开头的兼容标识；⑤ 改 `coverage_threshold.json` 的下限。
前四条都有 CI 门禁，第五条是约定。

**Q6. 为什么 Dart 包名还叫 `belog`？**
答：为了不破坏构建和已有本机数据（`belog.sqlite`）。产品名是 No Wave，
包名是历史包袱，见 README 的「命名说明」。

**Q7. 以后谁来维护？**
答：仓库为 AI Agent 做了充分准备（`AGENTS.md` + `docs/agent-development.md`
+ ADR + 守卫测试）。人只需要做决策：产品取舍、密钥、域名、真机验收。

**Q8. 我改了代码，怎么知道没改坏？**
答：`dart format` + `flutter analyze --fatal-infos` + `flutter test --coverage`
三关，和 CI 里完全一样。另外本次评审的实跑结论是：仓库里 **136 个 Python
门禁测试全部通过**（34 + 86 + 16），文档与分层契约目前是自洽的。

**Q9. 文档准不准？**
答：整体非常准（62 份全部带状态头与核对日期，CI 有一道门在查路径是否存在）。
但**本次评审发现 3 处漂移**（F-017 / F-018 / F-019），其中一处引用了从未存在的
文件。判断标准是：**代码 > 活文档 > 归档快照**。

**Q10. 最大的风险是什么？**
答：**不是代码，是验收**。#364（真实后端幂等）、#365（真机无障碍）、
#367（域名与关联文件）、#368（生产签名）四条都只有 owner 能做，
而它们决定了这个 App 能不能真正交付给用户。

#### 需要你或开发者澄清的问题

| # | 问题 | 影响到 |
| --- | --- | --- |
| 1 | 「本机文章库」是否应该出现在 README 的正式功能表里？（本次评审认为应该） | F-019 |
| 2 | 私信角标显示**近似值**（最近若干会话的未读和），而通知角标显示**精确值**——界面上要不要区分？ | F-012 |
| 3 | `Divider(height: 1)` 的「占位高 1」是有意的设计，还是顺手写的？（决定 F-009 该收成哪个令牌） | F-009 |
| 4 | 「本机文章库」的导入是否要支持按篇挑选？（当前是整库替换） | F-019 / 用户手册 |
| 5 | 是否要引入像素级 golden 视觉回归？ | B-004 |
| 6 | `AppThemeModePresentation` 是保留给未来的设置页，还是删掉？ | F-016 |
| 7 | #377 / #381 的代码已全部落地，只差真实部署点一次——由谁执行、何时执行？ | 已有 issue |
| 8 | 标签页与分类页合并后，「分类不存在」与「分类存在但没文章」仍要保持两个状态吗？（本次评审认为要） | F-011 |

---

## 重点五类：系统性扫描结果

### 一、代码杂乱、样式与组件不统一

#### 现状结论

**整体一致性属优秀水平**：色彩全部集中在 `lib/core/theme/app_palette.dart`
（14 个 `Color(0x…)`，全仓 **0 个** 十六进制颜色字面量）；间距 / 圆角 / 字号 /
线宽 / 图标尺寸 / 动效全部有令牌；文案 100% 走 ARB（两个目录各 1074 键，
完全对齐，`ui_copy_literals_test.dart` 禁止硬编码）。

**但有三类不一致**：

1. **组件层**：两处共享控件目录（`core/design/components` 22 个 /
   `core/common/widgets` 9 个），后者的 3 个控件不在设计系统清单里，
   而清单门禁只扫前者（F-002）。
2. **原生组件残留**：75 处原生 Material 行动组件散在 28 个文件（F-001，
   已知冻结预算）。
3. **目录与命名**：`usecase`/`usecases`、`bloc`/`blocs`、
   `repository`/`repositories` 各有 2 种拼法；`user` feature 下有两个 bloc 根；
   `blog` 的 blocs 目录深度不一（F-003）。

#### 不一致清单（对比表）

| 维度 | 规范侧 | 实际侧 | 差异 | 证据 |
| --- | --- | --- | --- | --- |
| 颜色 | `AppPalette` 14 个 | 0 处十六进制字面量 | ✅ 一致 | 全仓扫描 |
| 间距 | `NoWaveSpacing` 8 档，0 字面量 | 0 处 | ✅ 一致 | `no_magic_numbers_test` |
| 圆角 / 字号 | `NoWaveRadius` / `NoWaveTypeScale`，0 字面量 | 0 处 | ✅ 一致 | `no_magic_radius_and_type_test` |
| 业务按钮 | `NoWaveButton` | **75 处原生**（TextButton 55 / FilledButton 8 / OutlinedButton 5 / AlertDialog 7），28 个文件 | ❌ 不一致 | `component_usage_guard_test` 预算表 |
| 共享控件目录 | 一个家 | 两个家，清单只覆盖一个 | ❌ 不一致 | `docs_contract_test.dart:96-113` |
| 共享控件清单 | 全部列出 | 3 个漏网（`language_menu_button` / `no_wave_wordmark` / `theme_toggle_button`） | ❌ 不一致 | `docs/design-system.md:244`（目录说明）、组件表 248 起 |
| 点击区 | `NoWaveSizes.tapTarget` | 15 处读令牌 + **2 处字面量**（`Size(48,48)`） | ⚠️ 局部 | F-005 |
| 透明度 | `NoWaveOpacity` 5 档，20 次引用 | **20 处字面量**（7 裸整数 + 13 比例式），其中 4 处数值等于令牌；另有 1 处 `withAlpha(0)` 属复位，不计入 | ❌ 不一致 | F-006 |
| 图标尺寸 | `NoWaveIconSize` 4 档，29 次引用 | **8 处 `Icon(size:)` 字面量**（5 处等于令牌）+ 3 处 `NoWaveAvatar(size:)` | ❌ 不一致 | F-007 |
| 分隔线 | `NoWaveStroke.hairline`（43 次引用） | 10 处 `Divider(height:1)` + 1 处 `thickness:1`（共 11 处字面量） | ⚠️ 局部 | F-009 |
| 可按压面 | `NoWavePressable` | 2 处手写 `TextButton` + 手写焦点洗色 | ❌ 不一致 | F-004 |
| 文案 | ARB 双目录 | 0 处硬编码用户可见文案 | ✅ 一致 | `ui_copy_literals_test` |
| 目录命名 | —— | 3 组同义词两种拼法 + 双 bloc 根 + blocs 深度不一 | ❌ 不一致 | F-003 |

#### 从用户视角看，这些不一致意味着什么

- **「点下去有反应吗？」**——标签和分类标签（两个高频入口）没有 `NoWavePressable`
  的下沉与箭头前移，和文章卡片手感不同。用户说不出来，但会觉得「这个 App
  有些地方特别灵，有些地方特别钝」。
- **「读屏念得清吗？」**——55 个 `TextButton` 里没有 `semanticLabel`。
  在「消息参与者面板」「评论编辑对话框」这种一排同形按钮的地方，读屏用户
  只能靠位置猜。
- **「为什么这个图标比那边大一点？」**——`offline_library_article_tile.dart:153`
  的箭头是 20，而 `no_wave_pressable.dart:138` 的同一个箭头也是 20，但一个
  写死一个读令牌。将来调档位时它们就会不一样。
- **「为什么有的线浅有的线深？」**——130 与 38 两个透明度出现两次以上且没有
  令牌，而 55/25/100 三个值既有令牌又写字面量。

#### 建议统一的组件清单

| 现状 | 建议 |
| --- | --- |
| `lib/core/design/components/`（22 个 `NoWave*`） | 保持为「共享控件的唯一家」 |
| `lib/core/common/widgets/`（9 个） | 全部并入上面的目录，或至少全部进设计系统清单 + 门禁覆盖 |
| 75 处原生 Material 组件 | 分 3 批迁移（见 B-003 的分批表） |
| 手写的可按压外壳（2 处） | 抽成 `NoWaveInlineAction` |
| 手写的焦点/悬停洗色（3 处） | 统一读 `NoWaveOpacity` |

#### 规范约束建议

| 机制 | 现状 | 建议 |
| --- | --- | --- |
| lint 规则 | `flutter_lints` + 4 条自定义（`cancel_subscriptions` / `close_sinks` / `unawaited_futures` / `avoid_print`） | 加上 `directives_ordering`；`unused_import` 单独判定为失败（F-022） |
| 组件库 | `NoWave*` 22 个 + `common/widgets` 9 个 | 合并为一个目录 + 一张目录表 |
| Storybook | 无（Flutter 项目一般不用） | 不必引入；改用「组件表 + widget 测试」 |
| 视觉回归 | 无 golden（`docs/visual-acceptance.md` 写明未启用） | 引入结构级 golden（B-004） |
| PR 检查清单 | `.github/pull_request_template.md` 存在 | 增加「设计令牌 / 组件 / 文档」三问（B-005 的清单） |
| 守卫扫描面 | 5 种写法 | 补齐 6 类写法（F-010） |

---

### 二、硬编码问题

#### 现状结论

**颜色、间距、圆角、字号：已彻底收敛**（0 字面量）。
**其它数值类：仍有 60 余处散落**，分三类：

- 「令牌已存在但被绕过」：`Size(48,48)` ×2 + `math.max(48.0, …)` ×1、
  `withAlpha` ×20（7 处裸整数，其中 4 处数值等于已有令牌；13 处比例式）、
  `Icon(size:)` ×8（其中 5 处等于已有令牌）、
  `Divider(height/thickness)` ×11（10 处 `height: 1` + 1 处 `thickness: 1`）、
  `NoWaveAvatar(size:)` ×3。
  （`withAlpha(0)` ×1 是复位、不计入绕过数。）
- 「没有令牌、且重复出现」：`withAlpha(130)` ×2、`withAlpha(38)` ×1、
  `withAlpha((0.x*255))` ×13（其中 0.7/0.6/0.4 在两个文件各写一遍）。
- 「配置值散落」：26 个页大小 / 行上限常量在 `lib/features/**`，
  违反 `AGENTS.md` 的约定。

#### 出现次数与分布

| 类型 | 次数 | 分布 |
| --- | --- | --- |
| `Color(0x…)` | 14 | **全部**在 `lib/core/theme/app_palette.dart` ✅ |
| 十六进制颜色字面量 | **0** | 全仓 ✅ |
| `Duration(...)` 字面量 | 5 | 4 个在 `lib/core/config/app_durations.dart`（正确），1 个在 `latest_feed_cursor.dart`（已在守卫白名单） ✅ |
| 路由地址字面量 | **0**（`lib/` 内） | 全部走 `RoutePaths` ✅ |
| URL 字面量 | 4 | 2 个 `https://example.invalid`（CI fixture）、1 个 `https://api.example.com`（注释）、1 个 GitHub 链接 ✅ |
| `withAlpha` 字面量 | **20** | 7 裸整数 + 13 比例式，全部在 `lib/features/blog/`；另 1 处 `withAlpha(0)` 是复位、不计入 |
| `Icon(size:)` 字面量 | **8** | blog(5)、user(3) |
| `NoWaveAvatar(size:)` 字面量 | **3** | messages(1)、user(2) |
| `Size(48,48)` | 2 | `article_tag_label`、`article_category_label` |
| `math.max(48.0, …)` 下限 | 1 | `core/common/widgets/theme_toggle_button.dart:36` |
| `Divider(height/thickness)` | **11** | 10 处 `height: 1`（9 在 features、1 在 `core/common/widgets`）+ 1 处 `thickness: 1` |
| `lib/features/**` 顶层 `const int`/`const double` | **27** | blog(23)、user(4)；其中 **26 个**是限制类常量、1 个是宽度常量（`editor_app_bar.dart:20`）。另 1 个在 `lib/core/utils/diagnostics_report.dart` |

#### 应该收敛到哪里

| 现在的值 | 建议归宿 |
| --- | --- |
| `Size(48,48)`、`math.max(48.0, …)` | `NoWaveSizes.tapTarget`（已存在） |
| `withAlpha(55/25/100)` | `NoWaveOpacity.focusAlpha/hoverAlpha/dividerAlpha`（已存在） |
| `withAlpha(0)` | 保持复位语义（守卫显式例外） |
| `withAlpha(130)` | `NoWaveOpacity` 新增语义化名称 |
| `withAlpha(38)` | `NoWaveOpacity` 新增语义化名称 |
| `withAlpha((0.x*255))` ×13 | `NoWaveOpacity` 新增 3–4 档（chip 描边 / chip 底色 / 遮罩 / 强遮罩） |
| `Icon(size: 18/20)` | `NoWaveIconSize.inline/row`（已存在） |
| `Icon(size: 16/55/60)`、`NoWaveAvatar(size: 40/48)` | 新增 1–2 档（行内小图标 / 头像直径） |
| `Divider(thickness: 1)` | `NoWaveStroke.hairline`（已存在） |
| `Divider(height: 1)` | `NoWaveSizes` 新增 `dividerSlot`（**需设计确认**） |
| 26 个分页/上限 | `lib/core/config/app_limits.dart`（`AGENTS.md` 已指定） |

#### 「改一处就要改很多处」的高风险点

| 高风险点 | 漏改后果 |
| --- | --- |
| `kCategoryPageSize` / `kTagPageSize` / `kAuthorPageSize` 三个「一页多少」各自定义 | 服务端改口径时，分类页 / 标签页 / 作者页的「还有更多」判据不一致 |
| `withAlpha(130)` 出现在 `blog_card.dart` 与 `offline_library_article_tile.dart` | 文章卡片的顶边线与离线书库的边框会一个变一个不变 |
| `withAlpha((0.7/0.6/0.4))` 在 `editor_category_selector` 与 `editor_tag_selector` 各写一遍 | 编辑器里分类 chip 与标签 chip 的描边/底色会漂移 |
| `kMaxSearchQueryLength=50`（bloc）与 `maxAuthorSearchQueryLength=100`（domain） | 两个搜索框的长度上限口径不一致（**这一点是合理的差异**，但需要写明原因，否则会被误当成重复） |
| `kListLimit=100` 同时服务作者页、标签页、收藏页 | 改一处会让三类列表的「上限」提示不同步 |

---

### 三、重复逻辑实现

#### 现状结论

仓库**有**明确的「先查公共模块」约定（`AGENTS.md`）与已收敛的历史重复
（`docs/code-audit.md` 记载：9 处「空名字兜底」收敛到
`display_name_l10n.dart`、4 份 `_dartFiles()` 收敛到 `test/support/source_files.dart`、
12 份 try/catch 收敛到 `_guard()`）。**但仍有两类重复没被收敛**：

1. **同一用户动作的两套平行实现**（tag / category）。
2. **同一技术骨架的两个拷贝**（两个角标 cubit、两个 Notion 读取器组）。

#### 重复逻辑清单

| 位置 A | 位置 B | 相似度（14-gram 相同窗口） | 行为差异 | 建议 |
| --- | --- | --- | --- | --- |
| `pages/tag_articles_page.dart` (248) | `pages/category_articles_page.dart` (260) | **463**（占较小文件 77%） | 标题回退（分类有 `knownName`，标签没有）、未找到态文案、失败码 | 抽共享视图内核（F-011） |
| `blocs/tag_articles/…_bloc.dart` (152) | `blocs/category_articles/…_bloc.dart` (153) | **179** | 寻址方式（`ResolveTag` vs `GetCategory`）、失败码 `tag.notFound` vs `category.notFound` | 抽共享状态机（F-011） |
| `bloc/message_unread_badge_cubit.dart` (~80) | `bloc/notification_badge_cubit.dart` (~80) | **69**（占较小文件 22%） | **一个是近似值、一个是精确值** | 抽基类 + 解决语义（F-012） |
| `editor/editor_tag_selector.dart` (88) | `editor/editor_category_selector.dart` (197) | 7 | 分类侧多了加载/失败/重试/未知 id 计数 | 抽共享 chip 视觉（F-006 顺带） |
| `widgets/article_tag_label.dart` (96) | `widgets/article_category_label.dart` (101) | 113 | 分类是实心角标 + w700，标签是描边 chip + w500 | 抽共享可点外壳（F-004） |
| `notion_csv` / `notion_import_source` / `notion_markdown` / `notion_zip` | 彼此 | — | — | 4 文件环，拆（F-013） |
| `data/repositories/message_repository_impl.dart` (501) | `data/repositories/notification_repository_impl.dart` | 183 | 端点、分页语义、幂等键 | **建议保留**：两者的协议差异大于骨架差异 |
| `pages/featured_shelf_page.dart` (533) | `pages/taxonomy_admin_page.dart` (502) | 619 | **页面完全不同** | **建议保留**：这是「长列表 + 表单」的相似，不是逻辑重复 |
| `pages/change_email_page.dart` | `pages/change_password_page.dart` | 523 | 字段与校验不同 | **建议保留** |
| `pages/author_relationships_page.dart` | `pages/author_search_page.dart` | 248 | 分页与空态不同 | **建议保留** |

> **方法说明**：相似度 = 把除关键字外的标识符统一替换为 `ID`、字符串替换为
> `STR`、数字替换为 `NUM`，再按 **14 个 token 一窗**做 md5 分桶，跨文件统计
> 相同窗口数（并给出占较小文件窗口数的比例）。它给的是**候选**，不是结论——
> 上面表里最后 4 行经人工核对后判定为「相似但不该合并」。这正是
> 「自动检测 + 人工判断」必须成对使用的原因。

#### 行为分歧（真正要紧的部分）

| 分歧 | 表现 |
| --- | --- |
| **角标的含义不同** | 私信角标 = 最近 `MessageInboxCubit.pageLimit` 个会话的未读和（**偏小**）；通知角标 = 服务端精确值。界面上一样 |
| **分类页有标题回退，标签页没有** | 同一入口深链进来，分类页先出标题，标签页先转圈 |
| **失败码不同** | `tag.notFound` / `category.notFound`，各自在 `failure_l10n.dart` 里各有一句 |
| **分页判据各写各的** | `more.length >= kTagPageSize` vs `>= kCategoryPageSize` |
| **透明度阶梯各写各的** | `editor_tag_selector` 与 `editor_category_selector` 的 0.7/0.6/0.4 完全相同但分写 |

#### 建议的合并方案

1. **F-011**：`TaxonomyArticlesBloc`（抽象寻址方式 + 共享状态机）
   + `TaxonomyArticlesView`（共享视图，标题回退作为参数）。
2. **F-012**：`AccountScopedCountCubit<T>`（放在 `lib/core/common/cubits/`）
   + 解决「近似值冒充精确值」的语义问题。
3. **F-004 / F-006**：抽 `NoWaveInlineAction` 与 `NoWaveOpacity` 新档位。
4. **F-013 / F-014**：把 `NotionBundle` 抽成独立文件，拆 4 文件环。

#### 防止再次重复的机制

| 机制 | 现状 | 建议 |
| --- | --- | --- |
| 公共模块索引 | **不存在** | 新建（`docs/architecture.md` 的「公共模块索引」一节，B-005） |
| 目录约定 | 部分（`AGENTS.md` 讲了层，没讲目录名） | 补一份封闭的目录清单（F-003） |
| PR 前检索清单 | 无 | 写入 PR 模板与 `docs/agent-development.md`（B-005） |
| `AGENTS.md`「开发前先查」 | 有「Reuse an existing `NoWave*` component or theme token」 | 扩写为「先查索引的 10 个公共能力」 |
| 自动检测 | 无（只有人工评审发现） | 可选：把 14-gram 检测做成报告型 CI 步骤，人工判断 |

---

### 四、冗余代码与残留

#### 现状结论

**清理做得很勤**：全仓 0 个 `TODO` / `FIXME` / `HACK`；无 `build_runner`、
无 `*.g.dart`、无 Isar 残留；`.gitignore` 精细（逐条解释为什么），
`env.json` / `.env` / 签名材料 / `lib/l10n/*.dart` 生成物 / `coverage/` 都已忽略；
`docs/assets-source/` 明确记录了 3 张不进包的图片（1.3 MiB）。

**仍有 3 处可清理的残留**，都很小。

| # | 残留 | 判断 | 依据 | 要问开发者的问题 |
| --- | --- | --- | --- | --- |
| F-016 | `AppThemeModePresentation` 扩展只有测试在用 | **可安全删除**（或改为私有） | 全仓检索只有 `theme_bloc.dart:9` 的声明与 `test/unit/theme/app_theme_mode_test.dart:29-31` | 是否计划做主题设置页？若做就保留并写明「只有 ThemeBloc 转换」 |
| F-015 | 两条未使用的 `import 'package:belog/router/app_router.dart'` | **可安全删除** | 两个文件都用 `RoutePaths`；`app_router.dart` 的全部顶层符号逐个核对后无一被用 | 无需确认 |
| F-017 | `docs/troubleshooting.md` 里指向从未存在的 workflow 的段落 | **需确认后删除/改写**（内容有参考价值，但事实错误） | `git log --all --diff-filter=A -- ".github/workflows/*"` 全历史证明该文件从未存在 | 无需确认，直接按现行 job 名改写 |

**不可删 / 需保留的「看起来像残留」的东西**（避免误判）：

| 东西 | 为什么不能删 |
| --- | --- |
| `belog` 包名 / `BELOG_*` / `belog.sqlite` | 改了会破坏构建或让本机数据变孤儿（README 明确说明） |
| `lib/core/nowave/session_store_migration.dart`（legacy SQLite → 安全存储迁移） | 会话令牌的迁移垫片，删了老用户会掉登录 |
| `lib/core/nowave/sqlite_nowave_session_store.dart` | 上面那个迁移的**来源**与降级路径 |
| `AppDatabase.importLegacyIfNeeded` / `legacy_isar_removed` 元数据行 | Isar 一次性导入器已删，但老设备的 `default.isar` 还在，需要这条路径告知用户 |
| `docs/archive/*`（2 份） | 有意归档，状态头已标 `archived`，`check_doc_claims.sh` 会校验 |
| `docs/assets-source/*`（3 张图） | 有意保留的来源图，不进包；`docs/assets-source/README.md` 有说明 |

#### 定期清理机制建议

| 项 | 现状 | 建议 |
| --- | --- | --- |
| 周期 | 不定期（Agent 顺手做） | 每月一次「残留巡检」任务，固定检查项 |
| 负责人 | 随任务 | 指定一位 owner，或交给一个专门的 issue |
| 未使用导出检测 | 无 | 加一条报告型 CI（只报告不失败），每月看一次 |
| 未使用 import 检测 | 无 | 从 `flutter analyze --machine` 里单列 `UNUSED_IMPORT`（F-022） |
| 循环依赖检测 | 无 | SCC 检查（F-022） |
| 依赖漏洞扫描 | `.github/dependabot.yml` 有 | 保留；建议加 `pip-audit` / `osv-scanner` 对 `tool/`、`scripts/` 的 Python 依赖 |

---

### 五、文档堆积、过期与混乱

#### 现状结论

**62 份文档、7,368 行，每份都有状态头（`active` / `draft` / `archived`）
与「最后核对：日期 @ commit」**。索引 `docs/README.md` 覆盖全部文档。
`check_doc_claims.sh` 在 CI 里检查状态头、索引完整性、事实断言、
依赖 pin 对账与 `lib/`+`docs/` 路径存在性。

**但有三类缺口**：

1. **路径检查范围太窄**：`.github/`、`tool/`、`scripts/`、`test/`、`assets/`
   不检查 —— 于是 F-017 活了下来。
2. **「活文档」只有 4 份**：`docs_contract_test.dart` 的引用检查只覆盖
   `design-system` / `accessibility` / `startup` / `visual-acceptance`，
   其余 50+ 份无人校验。
3. **索引描述与正文打架**：`docs/README.md:64` 说「为什么没有导入」，
   而被索引的文档标题是「导出与导入」且有专章。

#### 文档审计表

| 文件 | 用途 | 状态 | 依据 | 建议动作 |
| --- | --- | --- | --- | --- |
| `README.md` | 仓库入口：功能表、快速开始、架构、CI | **部分过期** | 功能表缺「本机文章库」；其余与代码一致（逐行核对） | **补一行**（F-019） |
| `docs/README.md` | 文档索引 | **部分过期** | 第 64 行「为什么没有导入」与被索引文档矛盾 | **改写**（F-018） |
| `docs/architecture.md` | 分层、数据流、Failure 契约 | 有效 | 与代码一致 | 加「公共模块索引」（B-005） |
| `docs/design-system.md` | 色板 / 令牌 / 组件目录 | 有效但不全 | 9 个 `common/widgets` 控件漏 3 个 | 补 3 行（F-002） |
| `docs/accessibility.md` | 无障碍契约与人工验收清单 | 有效 | 与 `a11y_text_scale_test.dart`、`persona_sweep.dart` 一致 | 补真机验收结果（#365） |
| `docs/startup.md` | 冷启动顺序与幕布时序 | 有效 | 与 `lib/boot/` 一致 | 保持 |
| `docs/visual-acceptance.md` | 五屏视觉验收策略 | 有效 | 双向断言（golden 与文档一致） | 保持 |
| `docs/troubleshooting.md` | 新人排障 | **已过期（局部）** | 引用从未存在的 workflow 与 3 个不存在的 job 名 | **改写**（F-017） |
| `docs/features.md` | 功能清单详细版 | **部分过期** | 缺「本机文章库」 | 补一段（F-019） |
| `docs/local-library-export.md` | 本机库导出 + 导入 | 有效 | 与 `lib/features/local_library/` 一致 | 修索引（F-018） |
| `docs/code-audit.md` | 2026-11 审计快照 | 有效（历史） | 内容为历史记录 | 标注为 snapshot 类 |
| `docs/roadmap.md` | 已落地阶段 | 有效（历史） | 明说「不维护开放 issue 实时状态」 | 保持 |
| `docs/backend-gaps.md` | 客户端视角的后端差距 | 有效 | 与 #364/#367 一致 | 保持 |
| `docs/nowave-api-gap-audit.md` | 指定快照的接口审计 | 有效（快照） | 自称审计快照 | 标注为 snapshot 类 |
| `docs/supabase-to-nowave-migration.md` | 迁移历史 | 有效（历史） | 自称历史背景 | 标注为 snapshot 类 |
| `docs/adr/0001`–`0012` | 12 条架构决策 | 有效 | 状态头齐全（accepted/proposed） | 保持；新增决策继续写 |
| `docs/adr/README.md` | ADR 索引 | 有效 | 12 条全列 | 保持 |
| `docs/archive/*`（2 份） | 历史快照 | 有意归档 | 状态头 `archived`，CI 校验 | 保持 |
| `docs/multi-source-program.md` | 多来源计划 | **draft**（已标） | 状态头 `draft` | 保持 |
| `docs/notion-content-source-assessment.md` | Notion 内容源评估 | **draft**（已标） | 状态头 `draft` | 保持 |
| `docs/privacy-policy-draft.md` | 隐私政策草案 | **draft**（已标） | 状态头 `draft` | 需要运营主体审阅 |
| `docs/agent-testers.md` | 人设巡检与真机测试员 | 有效 | 引用外部工具产物（误报可接受） | 保持 |
| 其余 33 份专题文档 | 各功能边界 | 有效 | 逐份核对路径引用，仅历史性引用失效 | 保持 |

#### 过期文档的误导风险与 token 消耗

- **风险最高的三处**（本次评审实证）：`docs/troubleshooting.md`（新人第一站）、
  `docs/README.md` 的索引行（所有人第一站）、README 功能表（产品范围的第一站）。
- **token 消耗**：62 份文档 7,368 行 ≈ 2.5 万 token。Agent 若全量读入，
  会挤掉真正的代码上下文。**索引已经是分组且带日期的**（做得好），
  建议再加「类别」标签，让 Agent 能跳过 snapshot 类。

#### 建议的文档体系

| 类别 | 含义 | 规则 | 本仓库应归入的文档 |
| --- | --- | --- | --- |
| `contract` | 描述当前行为 | 引用必须有效；改代码必须同 PR 更新 | design-system、accessibility、startup、visual-acceptance、architecture、features、troubleshooting、local-development、sqlite-storage、session-lifecycle… |
| `snapshot` | 记录某时点 | 引用允许失效，但须标注失效点 | code-audit、roadmap、nowave-api-gap-audit、supabase-to-nowave-migration、archive/* |
| `draft` | 尚未实现的方案 | 不承诺 | multi-source-program、notion-content-source-assessment、privacy-policy-draft |

**每份文档的归属与触发条件**：状态头统一为
`> 状态：active ｜ 类别：contract ｜ 最后核对：YYYY-MM-DD @ <commit>`。

**PR 约束**：`AGENTS.md` 增加一条「改动 `lib/` 下某目录的行为时，同一 PR 必须
更新对应 contract 文档的状态头」；`check_doc_claims.sh` 增加
「状态头里的 commit 必须存在」与「contract 类文档的引用必须有效」。

---

## 常规评审维度

### 功能实现

- **核心功能完整度**：读 / 写 / 发 / 评 / 离线 / 编辑台，均有实现与测试。
- **与文档相符**：逐条核对 README 功能表 14 行，除「本机文章库」缺失外均相符。
- **半成品**：没有发现半成品页面或「点了没反应」的入口。
- **关键流程走得通**：从代码看是通的；但**没有在真实后端验证过**
  （#364 的范围）。
- **缺失**：举报 / 屏蔽（等后端）、通用链接（等域名）、生产签名（等 owner）。

### 正确性与健壮性

做得好的地方（都有代码证据）：

| 项 | 证据 |
| --- | --- |
| 账号围栏 | `NowaveSessionFence(userId, generation)`；`lib/core/nowave/nowave_session_fence.dart` |
| 幂等 | 发布队列用 `Idempotency-Key`；`lib/features/blog/data/publish/publish_queue_runner.dart` |
| 条件写 | 编辑器带 `version` 写入，冲突走「版本冲突复核」面板 |
| 超时 | 每段 30 秒；媒体上传 90 秒（按 1 Mbit/s 弱上行链路算出）；Notion 导入 2 分钟 |
| 单飞 | refresh 单飞（`lib/core/nowave/session/single_flight.dart`）；重试退避一处定义 |
| 离线诚实 | 「离线书库」是有界检索且按后端/语言隔离；不假装有全文索引 |
| 失败可读 | `Failure` 带稳定 `code`，`failure_l10n.dart` 按 code 本地化；原文异常不直接展示 |
| 启动不卡死 | 幕布最长 4.5 秒 bail；存储占用有重试与快速失败策略 |
| 资源释放 | `close_sinks` / `cancel_subscriptions` / `unawaited_futures` 三条 lint 全开 |

需要关注的：

- **私信角标的近似语义**（F-012）——唯一一处「界面上的数字可能小于真相」。
- **视频/图片解码尺寸**已有约束（8 处 `memCacheWidth`/`cacheWidth`）✅。

### 可维护性

| 维度 | 评估 | 证据 |
| --- | --- | --- |
| 模块划分 | 好 | feature-first + core；core 不反向依赖 feature（双门禁） |
| 命名 | **中** | 3 组同义词两种拼法（F-003） |
| 文件规模 | 好 | 最大 957 行（`article_markdown.dart`），无 3000 行「上帝文件」 |
| 类型约束 | 好 | `strict-casts: true`；`Either<Failure,T>` 贯穿 |
| 测试覆盖 | 好 | 319 个测试文件 / 84,200 行；行覆盖率门槛 85% |
| 测试质量 | 好 | 大量测试断言「负例」（不该出现的必须不出现） |
| 构建发布 | 好 | 6 关 CI；release 门禁完整 |
| 依赖管理 | 好 | 25 个直接依赖；sqlite3/drift 精确钉住并写明理由 |
| 上手难度 | 中 | 对 AI Agent 极友好（AGENTS.md + agent-development.md + ADR + 守卫），对**人**偏陡（无 `ARCHITECTURE.md`，无公共模块索引） |
| 循环依赖 | **中** | 3 组（F-013/14/15），无门禁 |

### 可观测性

| 维度 | 评估 | 证据 |
| --- | --- | --- |
| 日志 | 好 | `AppLogger`：debug 构建才打控制台，release 只进内存缓冲；**不记 token/邮箱/正文/查询串** |
| 指标 / 追踪 | 无（**有意为之**：无遥测） | `AGENTS.md` 明确「The app has no telemetry」 |
| 错误上报 | 无（**有意为之**） | 诊断信息只由用户主动查看/复制/导出 |
| 健康检查 | 有 | `ApiConnectionChecker` / `connectivity_evidence.dart`；有探针超时与「不确定」态 |
| 排障手段 | 好 | 诊断页 + 脱敏导出（`diagnostics_file_export.dart`）+ `docs/api-connectivity-evidence.md` |
| 日志泄露敏感信息 | **未见风险** | 缓冲只记类别、状态码、路径（无查询串）、耗时、错误类型 |

**唯一短板**：没有遥测意味着「多少人遇到这个问题」永远未知，
这是隐私换来的确定代价，不算缺陷，但要意识到它让 #364/#365 这类
「真实环境验收」更加必要。

### 安全与隐私

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 密钥管理 | ✅ | `lib/core/secrets/app_secrets.dart` 只有 2 个公开 origin；`env.json` 被 gitignore；`check_env_asset_contract.sh` 断言没有 `.env` 入库或进包 |
| 会话令牌存储 | ✅ | `flutter_secure_storage`；`secure_nowave_session_store.dart`；有 SQLite → 安全存储的**先写后读再删**迁移 |
| 外部链接 | ✅ | **全仓只有 1 处 `launchUrl(`**（`article_resource_opener.dart:84`），外加「关于」页的编译期常量 `mailto:`；有 `external_link_guard_test.dart` 断言 |
| URL 白名单 | ✅ | `isValidArticleResourceUrl`：仅 http(s)、禁内嵌凭据、禁控制字符、站点相对值只对可信 `WEB_BASE_URL` 解析、**不从 API origin 猜** |
| 重定向 | ✅ | 客户端默认拒绝一切重定向；`api_redirect_policy.md` + 测试 |
| 备份泄露 | ✅ | `allowBackup=false` + `backup_rules.xml` / `data_extraction_rules.xml` 显式排除 |
| 注入 | ✅ | 客户端只做 REST，没有拼接 SQL（Drift 参数化） |
| 越权 | ✅（客户端侧） | 权限由服务端判；客户端只做 `403` 的文案区分 |
| 依赖漏洞 | 未审计 | 本次未联网扫描依赖漏洞；仓库有 dependabot |
| 本地备份文件 | ⚠️ | 本机文章库导出的是**明文 Markdown/JSON**，落在临时目录后交分享面板；用户需自行注意 |

**未发现 P0/P1 安全问题。**

### 性能与成本

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 图片内存 | ✅ | 8 处 `memCacheWidth`/`cacheWidth`；`no_wave_image_decode_size.dart` 统一算解码尺寸 |
| 封面裁剪 | ✅ | 在后台 isolate 做纯 Dart 裁剪，不卡 UI |
| 列表 | ✅ | 全部分页（cursor 或 offset + 去重）；缓存上限 500 行 |
| 请求量 | ✅ | 无轮询（通知/私信「打开时读取」）；`ApiConnectionChecker` 有合并与去重（#247 的修复在树内） |
| 本地检索 | ⚠️ | 离线书库是**有界** substring 检索，不是 FTS；文档已如实说明 |
| 冷启动 | ✅ | 幕布有 bail 上限；存储打开有重试 |
| LLM 成本 | **不适用** | 本项目不调用任何 LLM / 外部 AI API |
| Token 成本 | ⚠️（对 Agent） | 62 份文档全量入上下文 ≈ 2.5 万 token；建议按类别过滤 |

### 工程流程

| 维度 | 结论 |
| --- | --- |
| CI/CD | ✅ 6 关：agent-contract、environment-contract、format、analyze、test、android-release；另有 5 个辅助 workflow |
| 代码规范 | ✅ `dart format`（改动文件强制 + 全仓审计）、`flutter analyze --fatal-infos` 零容忍 |
| 质量门禁 | ✅ 行覆盖率 ≥85%（只升不降）；`tool/ci/coverage_threshold.json` |
| 守卫文化 | ✅ 约 30 个扫描式守卫测试，每道门都有「扫描能看到自己」的反向断言 |
| 分支与提交 | ✅ `fix|feat|chore/issue-N-<描述>`；`AGENTS.md` 明确「不直接推 main、不 force-push、不擅自合并」 |
| 协作约定 | ✅ `AGENTS.md`（工程合同）+ `docs/agent-development.md`（流程）+ `.github/pull_request_template.md` |
| Issue 模板 | ✅ `bug_report.yml` + `tech_debt.yml` + `config.yml` |
| **门禁盲区** | ❌ 路径检查范围窄（F-020）、无循环依赖检查（F-022）、令牌守卫扫描面窄（F-010）、无「仅测试使用的公开符号」检查（F-016） |

### 面向 AI Agent 协作的友好度

**总体：优秀，全仓库少见。**

加分项：

1. `AGENTS.md` 是一份**真正可执行的合同**：命令、门槛、禁令、PR 证据要求
   都写死，且解释了「为什么」。
2. `docs/agent-development.md` 把合同落到流程，并**点名了两个真实踩过的坑**
   （`dart format` 的折行口径、`--fatal-infos` 抓到非 raw 字符串里的 `\s`）。
3. 12 条 ADR 把「为什么这样设计」固化下来，Agent 不会反复重新决策。
4. 守卫测试让「规范」变成机器可验证的事实，而不是文档里的祈使句。
5. `docs/agent-testers.md` 提供 6 人设 × 17 界面的巡检方法。

扣分项（即本次评审的主要发现）：

| 风险 | 说明 |
| --- | --- |
| **先例压过规则** | 26 个散落的分页常量、20 处 `withAlpha` 字面量、75 处原生按钮——Agent 看到先例会跟着先例写，**哪怕 AGENTS.md 写了相反的** |
| **守门人只在门框里站岗** | 守卫的正则只覆盖 5 种写法，其它写法畅通无阻（F-010） |
| **公共模块找不到** | 没有「已有的公共模块索引」，Agent 容易重造 `NoWavePressable` / `showSnackBar` 这类东西（F-004、F-006） |
| **文档索引会骗人** | `docs/README.md` 说「为什么没有导入」，而导入已实现（F-018） |
| **ACR 的状态头是人维护的** | 「最后核对」日期可以骗人（F-017 的文件标着 2026-12-03，内容却是 2026-12-01 起就错的） |

---

## 全部问题清单（22 条）

> 编号在 issue 预填链接、逐条 Markdown 与本节之间保持一致。每条都有对应的
> GitHub 预填链接与可直接复制的正文（见 [issues/](issues/README.md)）。

| 编号 | 标题 | 严重程度 | 类别 | 类型 | 置信度 | 建议标签 |
| --- | --- | --- | --- | --- | --- | --- |
| F-001 | lib/features 仍有 75 处原生 Material 行动组件 | P2 | 一致性 | 重构 | 已确认 | ui-consistency, tech-debt, P2 |
| F-002 | 共享组件目录一分为二，3 个控件未进设计系统清单 | P2 | 一致性 | 重构 | 已确认 | ui-consistency, documentation, P2 |
| F-003 | 目录命名与层级不统一（usecase/usecases 等） | P3 | 一致性 | 重构 | 已确认 | tech-debt, P3 |
| F-004 | 标签与分类标签手写点击区与焦点洗色 | P3 | 一致性 | 重构 | 已确认 | ui-consistency, tech-debt, P3 |
| F-005 | 3 处固定点击区尺寸表达式绕过 tapTarget | P2 | 硬编码 | 隐患 | 已确认 | tech-debt, P2 |
| F-006 | 20 处透明度字面量绕过 NoWaveOpacity | P2 | 硬编码 | 隐患 | 已确认 | tech-debt, P2 |
| F-007 | 8 处图标尺寸 + 3 处头像尺寸字面量 | P3 | 硬编码 | 隐患 | 已确认 | tech-debt, P3 |
| F-008 | 26 个页大小/上限常量散落在 features | P2 | 硬编码 | 遗留清理 | 已确认 | tech-debt, P2 |
| F-009 | 11 处分隔线字面量绕过 NoWaveStroke.hairline | P3 | 硬编码 | 隐患 | 已确认 | tech-debt, P3 |
| F-010 | 设计令牌守卫的扫描面比规则窄（根因） | **P1** | 硬编码 | 最佳实践建议 | 已确认 | ci, tests, tech-debt, P1 |
| F-011 | 标签页与分类页两套平行实现，行为已分歧 | P2 | 重复逻辑 | 重构 | 已确认 | tech-debt, P2 |
| F-012 | 两个角标 cubit 近乎相同，但一个是近似值 | P2 | 重复逻辑 | 重构 | 已确认 | tech-debt, P2 |
| F-013 | Notion 导入域内 4 文件循环 import | P2 | 重复逻辑 | 重构 | 已确认 | tech-debt, P2 |
| F-014 | notion_import ↔ notion_import_plan 2 文件环 | P3 | 重复逻辑 | 重构 | 已确认 | tech-debt, P3 |
| F-015 | 2 处未使用的 app_router import 造成路由层循环 | P3 | 冗余残留 | 遗留清理 | 已确认 | cleanup, tech-debt, P3 |
| F-016 | AppThemeModePresentation 只有测试在用 | P3 | 冗余残留 | 遗留清理 | 已确认 | cleanup, P3 |
| F-017 | troubleshooting.md 引用从未存在的 workflow 与 job | P2 | 文档 | 遗留清理 | 已确认 | documentation, P2 |
| F-018 | docs/README.md 把本机文章库说成「没有导入」 | P2 | 文档 | 遗留清理 | 已确认 | documentation, P2 |
| F-019 | 本机文章库未进 README 功能表与 features.md | P2 | 文档 | 遗留清理 | 已确认 | documentation, P2 |
| F-020 | check_doc_claims.sh 路径检查只覆盖 lib/ 与 docs/ | P2 | 文档 / 流程 | 最佳实践建议 | 已确认 | ci, documentation, P2 |
| F-021 | docs_contract_test 只把 4 份文档当活文档 | P3 | 文档 | 优化建议 | 已确认 | documentation, tests, P3 |
| F-022 | 缺少循环依赖与未使用 import 的自动守卫 | P2 | 流程 | 最佳实践建议 | 已确认 | ci, tests, tech-debt, P2 |

### 未来优化方向与最佳实践建议（与上面严格区分）

| 编号 | 标题 | 严重程度 | 投入 | 产出比 |
| --- | --- | --- | --- | --- |
| B-001 | CI 加「事实一致性」检查（作业名 / 脚本路径 / 产物名 / 版本号） | P3 | M | 高 |
| B-002 | 文档「最后核对日期 vs 代码变更」的漂移检测 | P3 | M–L | 中 |
| B-003 | 为 75 处冻结预算排分批迁移计划 | P3 | 每批 S–M | 高 |
| B-004 | 引入 golden 视觉回归（配方已在文档里） | P3 | 结构级 M / 像素级 L | 中 |
| B-005 | 建可检索的「公共模块索引」 | P3 | S | **很高** |
| B-006 | 为「事实锚点型文档」建立锚点失效提示 | P3 | S–M | 中 |

---

## 已有 issue 核查结果

> 通过 `gh issue list` 拉取：6 条 open + 100 条 closed（近 3 个月）。
> 逐条对照当前代码判断状态。

### 建议关闭 / 部分完成

| issue | 状态 | 依据 | 建议 |
| --- | --- | --- | --- |
| **#381** 接入编辑端的分类维护 | **部分完成** | 8 项验收里 7 项已 `[x]`；代码全部落地（`taxonomy_admin_repository_impl.dart`、`taxonomy_admin_page.dart`、`editorial_capacity_cubit.dart`、路由 `taxonomy-admin`、3 个测试文件）。只剩「owner 在真实部署上点一次」 | 保留 open，补一条进度评论（见下） |
| **#377** 客户端丢弃 `isEditor`，精选书架只能读 | **部分完成** | 8 项验收里 7 项已 `[x]`；`isEditor` 三态已接（`account_editorial_repository_impl.dart:70-72`）、`PUT /featured` 已接（`featured_shelf_repository.dart:99`）、书架页已做（533 行）、路由已加、4 个测试文件在树内 | 保留 open，补一条进度评论（见下） |

### 仍有效

| issue | 状态 | 依据 |
| --- | --- | --- |
| **#368** 生产 Android 签名与受控发布预演 | **仍有效** | 4 条验收全部未勾选，全部是 owner 侧动作。仓库侧准备齐备：`tool/release/` 的 16 个测试本次实跑全过 |
| **#367** HTTPS App Links / Universal Links | **仍有效** | 仓库侧负向约束已钉住（`scripts/tests/test_platform_configs.py` 的 34 项本次实跑全过）。剩下 4 条全需 owner 提供 origin、身份与服务器托管 |
| **#365** 真机读屏 / 最大字号 / 关键屏幕验收 | **仍有效** | 6 条验收全部未勾选，需真机与人工。自动化侧已有 `persona_sweep.dart` 等可作起点 |
| **#364** no-wave 部署的文章发布与媒体生命周期集成验收 | **仍有效** | 6 条验收全部未勾选，全部依赖一个「明确版本的 staging 后端」。客户端侧的幂等键、退避一处定义、封面 URL 持久化顺序都已在树内 |

### 重复或过时

| issue | 判断 | 说明 |
| --- | --- | --- |
| #295（页大小/上限/超时/路由分散） | **已关闭但只完成了一半** | 它的验收是「新增值只能从 `core/config` 引用」——**规则**落地了；**存量**没搬（26 个上限常量仍在 features）。本评审的 F-008 是它的尾巴，建议新 issue 里引用它 |
| #294（18 处圆角 + 16 处字号字面量） | 已关闭，与本次不重复 | 本次的 F-005 ~ F-009 是**图标尺寸 / 透明度 / 点击区 / 分隔线 / 上限常量**，属不同类别 |
| #373（业务按钮规范没有守卫） | 已关闭，与本次不重复 | 它建立的是**守卫**；本次 F-001 是它遗留的**存量迁移**，且该 issue 正文明确「若要把迁移单独立项，直接从预算表取即可」 |
| #290（把文档与代码对齐变成 CI 门禁） | 已关闭，但门禁有覆盖面缺口 | F-020 / F-021 指出的是这道门**没盖到的地方**（路径前缀范围、活文档范围） |
| #366（把 UI 清单纳入 Agent 与 PR 工作流） | 已关闭 | 与本次 F-002 相关但不重复：#366 把清单写进合同，F-002 是清单本身漏了 3 个控件 |

---

## 优先级路线图

```
立即处理（S，1–2 天）
├─ F-010（P1）补齐令牌守卫的扫描面 —— 先立冻结预算，再逐条扩规则
├─ F-017（P2）修 troubleshooting.md 的 workflow 引用（新人第一站）
├─ F-018（P2）修 docs/README.md 的索引行
├─ F-015（P3）删两条未使用 import（零风险，顺手消除一条环）
└─ F-019（P2）README 功能表 + features.md 补「本机文章库」
   └─ 依赖：无

短期（M，1–2 周）
├─ F-020（P2）check_doc_claims.sh 路径规则扩展 + workflow 作业名检查
│   └─ 依赖：F-017（先有正确文本再上规则）
├─ F-005 / F-006 / F-007 / F-009（P2/P3）收敛字面量
│   └─ 依赖：F-010（规则先立，否则改完还会长回来）
├─ F-008（P2）26 个上限常量搬家 + 冻结预算
├─ F-022（P2）循环依赖 / 未使用 import 守卫
│   └─ 依赖：F-013 / F-014 / F-015 的拆分结果
└─ B-005（P3）公共模块索引
   └─ 依赖：无（但能显著降低 F-004 / F-006 / F-012 的复发率）

中期（M–L，1 个月）
├─ F-011（P2）tag / category 合并（页面 + bloc）
│   └─ 依赖：F-008（分页常量归一后再合并）
├─ F-012（P2）角标 cubit 合并 + 解决近似语义
│   └─ 依赖：产品决定「近似值要不要在界面上说明」
├─ F-013 / F-014（P2/P3）Notion 导入环拆分
├─ F-002（P2）共享控件目录归一 + 清单补全
├─ F-003（P3）目录命名一次性归一
├─ F-001（P2）75 处原生组件分 3 批迁移
│   └─ 依赖：B-003 的分批表
├─ F-004 / F-016（P3）标签外壳抽取 + 死代码清理
└─ B-001 / B-006（P3）事实一致性检查 + 锚点提示

长期（L，一个季度）
├─ B-004（P3）结构级 / 像素级 golden 视觉回归
├─ B-002（P3）文档漂移检测
├─ F-021（P3）文档三分类 + 引用检查扩面
└─ #364 / #365 / #367 / #368 —— 四条真机/真部署验收
    └─ 依赖：owner 提供 staging 后端、域名、设备与签名材料
    └─ 这些不是代码任务，但它们决定能否交付给真实用户
```

---

## 预防机制建议

### 规范（写进 `AGENTS.md`）

1. **一条一句的令牌规则也要写清边界**：现在写的是「页面不写数字」，
   但没写「守卫只查 5 种写法」——Agent 会以为所有数字都会被拦。
2. **目录封闭清单**：`usecase(s)`、`bloc(s)`、`repositor(y|ies)` 各选一个。
3. **「公共模块索引」作为开发第一步**（B-005）。
4. **「改行为就改文档」的触发条件写具体**：改了 `lib/features/<f>/domain/`
   下的契约 → 必须更新 `docs/features.md` 对应条目与状态头。

### 自动化检查（按投入产出排序）

| 检查 | 成本 | 收益 | 现状 |
| --- | --- | --- | --- |
| 令牌守卫扫描面扩展（F-010） | S | **很高** | 缺 |
| 循环依赖 SCC 检查（F-022） | S | 高 | 缺 |
| 未使用 import 单独判定（F-022） | S | 中 | 缺（混在 analyze 日志里） |
| 文档路径规则扩展（F-020） | S | 高 | 部分 |
| 文档类别与引用扩面（F-021） | M | 中 | 缺 |
| workflow 作业名检查（B-001） | S | 中 | 缺 |
| 「仅测试使用的公开符号」报告（B-005 相关） | S | 低 | 缺 |
| 文档漂移检测（B-002） | M–L | 中 | 缺 |
| 依赖漏洞扫描（tool/、scripts/ 的 Python 依赖） | S | 中 | 缺（dependabot 只管 Dart） |

### PR 清单（可直接复制到 `.github/pull_request_template.md`）

```markdown
- [ ] 没有在页面里写数字（间距/圆角/字号/图标尺寸/透明度/点击区）
- [ ] 业务动作用了 NoWaveButton，确认框用了 showNoWaveConfirmDialog
- [ ] 文案进了 lib/l10n/app_zh.arb 与 app_en.arb 两个目录
- [ ] 地址走了 RoutePaths，没有 context.push('/…')
- [ ] 新增的共享组件进了 docs/design-system.md 的组件表
- [ ] 先检索过公共模块索引，没有重造已有的东西
- [ ] 行为变了的话，对应文档和状态头在同一 PR 里更新了
- [ ] 跑了什么命令、结果是什么、什么没跑，写在 PR 描述里
```

### 定期审计节奏

| 周期 | 做什么 | 谁 |
| --- | --- | --- |
| 每周 | 看 CI 红绿与新 issue；抽查 1 份文档与代码的一致性 | Agent / 值班人 |
| 每月 | 「残留巡检」：未使用导出、未使用 import、循环依赖、依赖漏洞、冻结预算的下降情况 | 值班人 |
| 每季 | 完整文档审计（62 份逐份比对）+ 技术栈升级评估（Flutter / 依赖） | owner 参与 |
| 每次发版 | 真机冒烟 + 至少 5 屏的结构级 golden（若已建立，B-004） | owner |

---

## 局限与假设

### 本评审的局限

1. **没有运行任何 Dart 代码**（沙箱无 Flutter SDK）。所有关于 Dart 代码的结论
   来自静态阅读与文本扫描；「这个测试会通过吗」这类问题无法回答。
2. **没有构建任何产物**。Android / iOS / 桌面均未构建，因此「能打包」这件事
   只按 CI 配置推断。
3. **没有连过后端**。所有关于 no-wave 行为的说法来自客户端代码与
   `docs/nowave-api-gap-audit.md` 的记载。
4. **没有真机 / 模拟器验证**。读屏、字号、键盘、视觉均未验证。
5. **没有做像素级视觉审查**（仓库无 golden）。
6. **没有做依赖漏洞扫描**（未联网拉取漏洞库）。
7. **Git 历史是补拉的**（初始克隆为 shallow，`git fetch --unshallow` 后恢复
   1101 个提交）。历史判断基于恢复后的完整 `main`。
8. **重复度算法是启发式的**：14-gram 窗口 + md5 分桶。它给候选，不给结论；
   本文中每一条被列为「建议合并」的重复都经过人工核对，而被列为
   「建议保留」的 4 组高相似度页面也经过人工核对并**明确排除**。

### 全部假设

1. 评审对象是 `main`（`274cdf74`）在 `arena/cecaa323-flutter-blog` 分支上的状态，
   与 `main` 内容一致（该分支只比 main 多一次合并提交）。
2. GitHub issues 状态取自 2026-12-06 的 `gh issue list`；此后会变化。
3. 「CI 全绿」按仓库的 CI 记录与工作流定义推断——**本次未运行 CI**。
4. 本次实跑的 Python 门禁（136 项）与 3 个 shell 脚本的结果是真实观察到的；
   Dart 侧的一切结论都是静态的。
5. 设计意图上，「本机文章库的导入是整库替换、只认 backup」是**有意为之**
   （`docs/local-library-export.md` 有明确论证），不是缺陷。
6. 「私信角标是近似值」是**有意为之**（cubit 的文档注释写明），缺陷在于
   **界面没有表达这一点**，而非数值本身算错。
7. 75 处原生 Material 组件是**已知冻结预算**（#373 的设计），缺陷在于
   **没有排期**，而不是守卫失效。

---

*本评审由 Arena.ai 的 Agent Mode 生成。所有结论都标注了文件路径、行号与
事实依据；无法确认的部分在正文中标为「待确认」并写明了需要开发者回答的问题。*
