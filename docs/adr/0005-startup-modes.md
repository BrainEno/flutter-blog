# 0005 启动模式按配置区分，而不是按异常兜底

> 状态：active ｜ 最后核对：2026-11-29 @ abc03e3

本决策：accepted ｜ 日期：2026-11-29 ｜ 相关：
[本机文章库](../local-library.md)、[多来源程序评估](../multi-source-program.md)

## 背景

`runBootSequence()` 的第一句是 `initDependencies()`，它在缺少 `API_BASE_URL` 时抛
`StateError`，由 `lib/boot/startup_failure_app.dart` 渲染成整屏失败。这个把关是有意的：
origin 编译进包，「连不上」多半就是这里配错了。

但它同时把「我根本不想连任何后端」也当成故障：一台没登录、没联网、只想本机写作的设备
开不起来。要放开，最省事的是在启动路径上 try/catch 掉所有异常——那会把「配错了」和
「没配」混成同一个静默的「好吧」，正是这个仓库最反对的做法。

## 决策

启动时解析一次 `BootPlan`（`lib/boot/boot_plan.dart`），三档：

- 未设置或空白 → `localOnly`：容器里不构造任何网络与会话对象；
- 合法 HTTP(S) origin → `noWave`：与今天完全一致，外加本机文章库；
- 有值但不合法 → 照常失败，错误信息一字不改。

配套的边界：本机模式下 `boot_sequence.dart` 在语言恢复后返回（会话恢复、
`AuthSessionSync`、发布队列、朗读字号都不属于本机源）；`no_wave_boot_app.dart` 只在
`AuthBloc` 真的存在时才提供它；路由用 `localOnly` 把远端位置改写到本机库，
**不是**关掉守卫——`RoutePaths.protectedPrefixes` 与 `isProtected` 一字未动。

## 否决的方案

- **捕获所有启动异常后继续**：静默吞掉配置错误；也意味着容器里存在一半构造好的
  会话对象，之后任何一处 null 检查都可能变成「悄悄不工作」。
- **给本机模式注入一个假 origin（如 `https://local.invalid`）**：ADR-0002 明确否决过
  用假 URL 喂 `backendKeyOf`；假 origin 还会让诊断行、探针、分享地址都以为有一个后端。
- **产出两个构建产物（local / full）**：能解决问题，但把选择推到发布流水线与
  `check_env_asset_contract.sh`、README、CI 矩阵上；今天的配置分支已经足够表达语义，
  等真需要「不同源不同产物」时再提替代提案。
- **运行时可切换模式**：模式决定「哪些协作者存在」，运行时切换等于运行中重建容器；
  本轮不做，跨源切换的形态仍待 `docs/multi-source-program.md` §三 B 的决定。

## 后果

- 「本地模式不会触发 token 刷新」不是一句承诺，而是容器里没有可刷新的对象：
  `test/unit/di/local_only_container_test.dart` 逐类型断言 `isRegistered` 为 false。
- `AppSecrets` 仍是编译期常量：本机模式不需要任何 secret，也没有为它开运行时的口子。
- 未验证：真机/真包上「不传 `--dart-define-from-file` 能起来」这件事，CI 无法执行，
  已在 `docs/local-library.md` 标成人工步骤。
