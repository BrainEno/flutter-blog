# 0004 本地优先启动与认证隔离

> 状态：active ｜ 最后核对：2026-11-29 @ abc03e3

本决策：proposed ｜ 日期：2026-11-29 ｜ 相关：[0002 本地存储按「来源」命名空间隔离](0002-source-namespaced-local-storage.md)、
[多来源程序评估](../multi-source-program.md)

## 背景

本地文章库（Local 来源）要求：没有 no-wave 账号、没有网络时，应用也能启动、写作、
保存，重启后数据仍在。原启动流程里 `initDependencies` 在 `API_BASE_URL` 缺失或无效时
直接抛错，`runBootSequence` 把它渲染成全屏失败页，因此一个没有后端配置的构建根本
进不了本地库。

## 决定

1. **启动模式是显式的。** `lib/boot/startup_mode.dart` 只根据编译期的 `API_BASE_URL`
   选择模式：缺失或空白 → `localOnly`；存在 → `nowave`。模式注册到容器里，各层读同
   一个答案。
2. **存在但无效的地址不降级。** 格式错误的地址仍走 `parseApiBaseUrlSetting` 并抛错，
   由启动失败页说明原因。缺失是一种合法模式，格式错误是故障，二者不能混为一谈。
3. **Local-only 容器不接触 no-wave。** `lib/di/local_only_modules.dart` 只注册数据库、
   设备偏好（主题与语言，与完整模式共用 `lib/di/app_preferences_module.dart`）和本地
   文章库。它不注册 API 客户端、会话管理器与认证 BLoC；解析这些类型会直接失败。
4. **路由按来源分组，不改全局 guard。** `/local`、`/local/new`、`/local/article/:id` 不在
   `RoutePaths.protectedPrefixes` 中。no-wave 的私有路由保持原有守卫。过期或被拒绝的
   no-wave 登录态不会把用户踢出本地编辑器。
5. **本地数据与账号无关。** 本地仓储只接收数据库，不接收 API 客户端或会话。登出、
   401、刷新失败与账号切换都不删除本地文章或草稿。

## 否决的方案

- **吞掉启动异常，继续以离线模式启动。** 这样会把「配置坏了」伪装成「正常」，违背
  「不吞启动异常」的要求。
- **在所有 no-wave 模块里判断「是否有 API」。** 每个模块都要分支，改动面大，而且
  容易漏掉。模式在组合根决定、由容器的注册内容体现，更简单也更可测。
- **把 `/editor` 从受保护前缀里移除。** 会放开 no-wave 的草稿与发布路由，影响范围远超
  本地编辑器。
- **为本地文章单独建 `source` 列或单独的表。** 与 ADR 0002 冲突。

## 后果

- 缺少 `API_BASE_URL` 的构建可以启动并使用本地文章库；配置正确的构建行为不变。
- 本地模式下访问 no-wave 类型会在解析时失败，而不是静默联网。
- 模式分支集中在 `init_dependencies.dart`、`boot_sequence.dart`、`app.dart` 与
  `no_wave_boot_app.dart`。
- 尚未覆盖：本地来源的设置页（JSON 备份/恢复的界面）、真机上的进程被杀后恢复、
  以及 no-wave 私有缓存的跨账号隔离的完整 `WriteScope` 改造（见多来源程序评估）。
