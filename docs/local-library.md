# 本机文章库（Local-first 写作）

> 状态：active ｜ 最后核对：2026-11-29 @ abc03e3 ｜ 范围：本地内容源的启动、存储、编辑器与守卫

一句话：**不登录 no-wave、不联网，也能把本 App 当作一个完整的写作工具用**。
本页写的是这条链路已经成立的部分、它以什么方式成立、以及**尚未做的部分**——
后者与前者的篇幅一样重要，因为「本地库」这个词很容易被读成「已经能替代云端」。

相关的决定记录在 [ADR-0004 本机库与缓存分表](adr/0004-local-library-own-table.md)与
[ADR-0005 启动模式按配置区分](adr/0005-startup-modes.md)；本页只写现状。

## 能做什么

- 在没有配置 `API_BASE_URL` 的构建里启动应用，直接进入本机文章库（不是错误页、不是登录页）。
- 创建、改标题、改正文、加标签、删除；删除前会确认。
- 输入停下 2 秒自动保存一次，状态写在编辑区上方那一行里；手动「保存到本机」也在。
- 搜索标题与正文（300ms 去抖，`%`、`_` 按字面处理，不打断输入）。
- 重启、退出账户、no-wave token 过期或刷新失败，都不影响上面任何一条。

## 不能做什么（当前）

- **不做**导出（Markdown/JSON/TXT/DOCX）、导入、批量备份恢复：本轮只打通「写进去、读回来」。
- **不做**把本机文章发布到 no-wave，也没有跨源同步；本机文章与发布队列是两套东西，
  队列仍然只服务 no-wave（见[发布队列](publish-queue.md)）。
- **不做**回收站：本机文章删了就没了，所以确认框必须存在。
- **不**把 `local_articles` 纳入任何备份策略。Android 侧备份是整库关闭的（见
  [SQLite 存储](sqlite-storage.md)），换机/恢复**不会**把本机文章带过去——这是已知代价，
  不是遗漏，导入导出做完之前请自行复制文件。
- 移动端真机上的表现**未验证**：本仓库的 CI 只有 `flutter test`（含 drift 的内存/临时文件 SQLite），
  没有 Android/iOS 设备安装后重启应用、杀进程、系统字号等实测。

## 启动模式

模式在启动时解析一次，来自编译期注入的值本身，不来自运行时的猜测
（`lib/boot/boot_plan.dart`）：

| `API_BASE_URL` | 模式 | 容器里有什么 | 为什么 |
| --- | --- | --- | --- |
| 未设置 / 空 | `localOnly` | 存储、主题、语言、身份占位、本机库；**没有** HTTP 客户端、没有会话管理器、没有连接探测、没有 `AuthBloc` | 「这个安装不连后端」是配置，不是故障 |
| 合法 HTTP(S) origin | `noWave` | 全部现有注册，外加本机库 | 现状不变 |
| 有值但不合法 | 启动失败页 | —— | 拼错的地址必须说出来；悄悄退回「没有远端」会让部署的人查半天 |

三条实现约束：

- `lib/init_dependencies.dart` 的 `initDependencies({BootPlan? plan})`：本机模式下走
  `registerDeviceLocalState` + `registerLocalLibraryStorage` 两条注册，**不构造**任何网络对象；
- `lib/boot/boot_sequence.dart` 在没有远端时于语言恢复之后直接返回：会话恢复、
  `AuthSessionSync`、发布队列、朗读字号都不跑——不是 try/catch 吞掉，是这些对象不存在；
- 现有的 origin 校验（`lib/di/api_base_url_setting.dart`）与
  `tool/ci/check_env_asset_contract.sh` 的契约一字未动。

## 守卫

`lib/router/app_router.dart` 的 `createAppRouter` 多了一个 `localOnly` 参数：

- 本机路由（`/local-library`、`/local-article`、`/local-article/<id>`）**不在**
  `RoutePaths.protectedPrefixes` 里，任何模式下都不需要登录；
- `localOnly` 为真时，重定向把**所有**位置都改写到本机库：no-wave 的页面不是被
  「关掉守卫」暴露出来，而是根本没有可达的入口（它们要解析的协作者没被注册）；
- `localOnly` 为假时，`/saved`、`/profile`、`/editor` 的既有行为逐字不变——
  「本机路由放开」与「远端路由照常」在同一张测试表里（`test/widget/local_source_routing_test.dart`）。

`AppUserCubit` 变回未登录（刷新失败的正常后果）不会把正在写本机文章的人弹出去：
本机路由不触发登录重定向，`lib/boot/no_wave_boot_app.dart` 也没有会话时不再提供 `AuthBloc`。

## 数据

表 `local_articles`（schema v23）：`id`（本机 UUID，主键）、`title`、`content`、
`tags`（JSON 数组）、`is_draft`、`created_at`、`updated_at`、`revision`。
两个索引分别服务「按更新时间倒序」与「草稿筛选」，都以 `id ASC` 收尾做同刻并列的定序。

- **没有** `backend` 列、**没有** `source` 列：表本身就是命名空间（ADR-0004）。
- `revision` 每次被接受的写入 +1。保存带着「我改的是第几版」，数据库写不中就返回失败——
  自动保存因此不是靠 UI 状态自证成功（`test/unit/blog/local_article_autosave_test.dart`）。
- 身份：`LocalArticleId` 只接受本机生成的 UUID 形态；no-wave 的公开 id 是 slug，
  两者不会互相寻址。`LocalArticle → Blog` 是**只读视图**，映射出来的
  `authoringArticleId` / `authoringRevision` 恒为 null，所以它无法被拿去授权一次云端写
  （`test/unit/blog/local_article_mapper_test.dart` 把这条钉住）。

## 自动保存的语义

`lib/features/blog/presentation/editor/local_article_autosave.dart`：

- 键入不落库；静默 `AppDurations.editorAutoSave`（2 秒）后落一次，覆盖这期间所有改动。
- 写进行中又改了：不并发第二次写，而是排队再写一次 → 库里最终等于最后一次输入。
- 状态只有三种说法：`saving` / `saved`（数据库回读了行之后）/ `failed`。没有「大概成功」。
- 行已被删除或已被别处推进 → 存储**拒绝**，控制器停止自动保存并在屏幕上说明
  （`l10n.localEditorRefused`）。复活一篇被删的文章比留下一个可见的失败更糟。
- 返回前一帧 `flushBeforeExit()` 等待落库；dispose 路径 `flushAfterExit()` 尽力补一次，
  控制器已销毁时读不到文本就放弃，不把异常抛给 Timer。

## 怎么自己验

```bash
flutter test test/unit/storage/local_article_store_test.dart \
             test/unit/storage/local_article_migration_test.dart \
             test/unit/blog/local_article_repository_test.dart \
             test/unit/blog/local_article_autosave_test.dart \
             test/unit/blog/local_article_mapper_test.dart \
             test/unit/boot/boot_plan_test.dart \
             test/unit/di/local_only_container_test.dart \
             test/widget/local_first_flow_test.dart \
             test/widget/local_source_routing_test.dart
flutter test --dart-define-from-file=env.example.json   # 原有 no-wave 回归
```

要在真机上看本机模式：`flutter run` 时**不要**传 `--dart-define-from-file`，
应用应当直接落在「本机文章库」，日志里有一行
`booting local-only; skipping the no-wave session restore`。这一步需要一台设备与
人工操作，CI 里没有做（见上「不能做什么」最后一条）。
