# 已有 issue 的核查结果

仓库里已存在的 6 条 open issue，本次评审逐条对照当前代码给出
状态判断与建议。GitHub 无法用链接预填评论，也无法自动关闭 issue，因此这里
只提供**文本**：判断依据与建议评论各一个代码块，复制即可。

判断摘要见 [REVIEW.md](REVIEW.md) 的「已有 issue 核查结果」一节。

## #381 · 接入编辑端的分类维护（POST /taxonomies、DELETE /taxonomies/:id）

| 字段 | 值 |
| --- | --- |
| 状态 | 部分完成 |
| 链接 | https://github.com/BrainEno/flutter-blog/issues/381 |
| 建议标签 | （无） |

### 对照代码的判断依据

```
验收清单 8 项里 7 项已勾选 `[x]`，最后一项「真实部署上由 owner 点一次」仍是 `[ ]`。

代码侧证据（均在当前 main 上）：
- `lib/features/blog/data/repositories/taxonomy_admin_repository_impl.dart` 与
  `lib/features/blog/domain/repositories/taxonomy_admin_repository.dart`
  —— 新建（`POST /taxonomies`，body 只有 `{kind, slug, name, description}`）
  与删除（`DELETE /taxonomies/:id`）都接上了；
- `lib/features/blog/presentation/pages/taxonomy_admin_page.dart`（502 行）——
  维护页，且无条件显示「这是目录的一页，不是目录的全部」；
- `lib/router/route_paths.dart:75` `RouteSegments.taxonomyAdmin` +
  `app_router.dart:462` 的路由；
- `lib/features/auth/presentation/bloc/editorial_capacity_cubit.dart` —— 入口
  只在 `granted`/`unknown` 出现、`denied` 不出现；
- `test/widget/taxonomy_admin_page_test.dart` 与
  `test/unit/blog/taxonomy_admin_repository_test.dart`。

**未完成**：只剩「owner 在真实部署上新建/挂载/删除一个分类并回填」这一条，
仓库内无法验证（没有可连的 no-wave 部署）。
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
进展同步（自动核查，未在本沙箱执行任何真机或部署验证）：

代码侧验收清单 8 项中 7 项已在仓库里落地，对应实现与测试如下：

- 目录读走读者在用的 `CategoryRepository`（同一个 `_parseCategory`、同一个
  `kCategoryListLimit`），页面无条件显示「这是目录的一页，不是目录的全部」，
  满页时补「这一页已经满了…」——
  `lib/features/blog/presentation/pages/taxonomy_admin_page.dart`、
  `lib/features/blog/data/repositories/category_repository_impl.dart`；
- 新建只发 `{kind, slug, name, description}`（连可选的 `locale` 也不发）——
  `lib/features/blog/data/repositories/taxonomy_admin_repository_impl.dart`；
- 删除先过 `showNoWaveConfirmDialog`，确认前不发任何请求；`deleted:false`
  说成「服务端没有删掉它」，不谎报成功——
  `lib/features/blog/presentation/pages/taxonomy_admin_page.dart`；
- 403 / 404 / 405 / 网络失败 / 读不懂的 2xx 各有各的说法，写请求不自动重试；
- 入口只按 `EditorialCapacityCubit` 的 `granted`/`unknown` 出现，`denied` 不出现
  —— `lib/features/auth/presentation/bloc/editorial_capacity_cubit.dart`；
- 双语 l10n 与 320dp / 2× 字号 / 读屏可达由
  `test/widget/taxonomy_admin_page_test.dart` 钉住。

仍未完成、且只有 owner 能做的最后一条：真实部署上新建一个分类、挂到一篇
文章、再删掉它，并回填「未核对」1/2/3 条的实际行为。本仓库没有可连的
no-wave 部署，代码不能替代这一步。

建议：本条在 owner 完成最后一次真机/真部署验证后关闭；如果希望先把代码侧
的部分归档，可以先按上面的勾选状态更新清单。

```

## #377 · [P2][Feature] 客户端丢弃 GET /me 的 isEditor，因此没有编辑台入口：精选书架（PUT /featured）只能读

| 字段 | 值 |
| --- | --- |
| 状态 | 部分完成 |
| 链接 | https://github.com/BrainEno/flutter-blog/issues/377 |
| 建议标签 | （无） |

### 对照代码的判断依据

```
验收清单 8 项里 7 项已勾选 `[x]`，最后一项「真实部署上由 owner 点一次」仍是 `[ ]`。

代码侧证据（均在当前 main 上）：
- `lib/features/auth/data/repositories/account_editorial_repository_impl.dart:70-72`
  —— `GET /me` 的 `isEditor` 被读成三态 `granted`/`denied`/`unknown`，非布尔
  归 `unknown`；
- `lib/features/auth/domain/account_editorial_capacity.dart`、
  `lib/features/auth/presentation/bloc/editorial_capacity_cubit.dart`；
- `lib/features/blog/domain/repositories/featured_shelf_repository.dart:99`
  `save(...)` + `lib/features/blog/data/repositories/featured_shelf_repository_impl.dart`
  —— `PUT /featured` 整份覆盖；
- `lib/features/blog/presentation/pages/featured_shelf_page.dart`（533 行）——
  读当前书架、增删、上下移、一次保存；无条件显示「算法回退」说明；
- `lib/router/route_paths.dart:69-71,203` `RouteSegments.featuredShelf` /
  `RoutePaths.featuredShelf`；
- `test/unit/blog/featured_shelf_repository_test.dart`、
  `test/unit/blog/featured_shelf_write_guard_test.dart`、
  `test/widget/featured_shelf_page_test.dart`。

**未完成**：只剩 owner 在真实部署上确认 `isEditor` 可用并保存一次。
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
进展同步（自动核查，未在本沙箱执行任何真机或部署验证）：

代码侧验收清单 8 项中 7 项已在仓库里落地：

- `GET /me` 的 `isEditor` 读成三态，非布尔 / 404 / 405 都归 `unknown`
  —— `lib/features/auth/data/repositories/account_editorial_repository_impl.dart:70-72`
  （`test/unit/auth/account_editorial_repository_test.dart` 11 例）；
- `PUT /featured` 接入、只发 `{"articleIds": [...]}`、本地对 20 上限收口
  —— `lib/features/blog/data/repositories/featured_shelf_repository_impl.dart`
  （`featured_shelf_repository_test.dart` 13 例 +
  `featured_shelf_write_guard_test.dart` 5 例）；
- 精选书架页可读可写，按内容语言读写，保存前二次确认，页面无条件显示
  「算法回退」说明 —— `lib/features/blog/presentation/pages/featured_shelf_page.dart`；
- 入口在 `granted`/`unknown` 出现、`denied` 不出现
  —— `lib/features/user/presentation/pages/profile_page.dart`
  （`test/widget/profile_page_test.dart` 2 例）；
- 双语 l10n、亮/暗、320dp、2× 字号、读屏可完成「删一条 + 上移 + 保存」
  —— `test/widget/featured_shelf_page_test.dart` 3 例。

仍未完成、且只有 owner 能做的最后一条：在真实部署上确认该部署的
`isEditor` 是否可用，再保存一次并回读验证顺序。本仓库没有可连的 no-wave
部署，代码不能替代这一步。

建议：本条在 owner 完成这一次真部署验证后关闭。

```

## #368 · [P2][Release] 完成生产 Android 签名配置与受控发布预演

| 字段 | 值 |
| --- | --- |
| 状态 | 仍有效 |
| 链接 | https://github.com/BrainEno/flutter-blog/issues/368 |
| 建议标签 | `P2`, `ci` |

### 对照代码的判断依据

```
4 条验收标准全部未勾选，且都属于 owner 侧动作，本次评审无法推进。

仓库侧的准备是齐的：
- `.github/workflows/release.yml` 有 tag / production environment / 身份 /
  版本 / 证书 / API origin 的门禁；
- `tool/release/validate_release.py` 与 `tool/release/verify_apk.sh` 存在，
  且 `python3 -m unittest discover -s tool/release -p 'test_*.py'` 本次评审
  实跑 **16 项全过**；
- `tool/release/test_android_signing.sh` 在 CI 的 android-release 作业里跑。

CI 的 QA APK 仍然用 debug key + `https://example.invalid`
（`.github/workflows/ci.yml` 的 env fixture），确实不能证明生产安装与后端连接。
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
状态复核（2026-12-06 评审）：

本条仍然有效，四条验收标准均未勾选，且全部属于 owner 侧的凭据与环境动作，
Agent 无法代为完成。

仓库侧的准备已就位，本次评审实跑通过：
- `python3 -m unittest discover -s tool/release -p 'test_*.py'` → 16 项全过；
- `tool/release/validate_release.py`、`tool/release/verify_apk.sh`、
  `tool/release/test_android_signing.sh` 均在树内，且 release 作业会跑签名
  守卫的测试；
- `.github/workflows/release.yml` 已包含 tag 必须在 main、production
  environment、application ID / 证书指纹 / API origin 的前置门禁。

仍然缺的只有 owner 侧动作：
1. 在受保护的 `production` environment 里配置 required reviewers、签名
   secrets / 变量与真实 HTTPS API origin；
2. 独立核验证书指纹、application ID 与版本号；
3. 跑一次受控 build + verify，并在受控设备上安装、连接目标服务；
4. 记录升级路径与数据迁移结果。

在第 3 步之前，请继续保持 `docs/releasing.md` 里「尚未实际发布」的措辞，
不要把 CI 的 QA APK 当作可分发安装包。

```

## #367 · [P2][Product] 配置并验证 no-wave HTTPS App Links 与 iOS Universal Links

| 字段 | 值 |
| --- | --- |
| 状态 | 仍有效 |
| 链接 | https://github.com/BrainEno/flutter-blog/issues/367 |
| 建议标签 | `enhancement`, `P2` |

### 对照代码的判断依据

```
仓库侧的负向约束已经钉住（issue 正文自己也标了 `[x]` 的那一条）：

- `scripts/tests/test_platform_configs.py` 的 `ArticleDeepLinkSurfaceTests`
  断言 Android 的 VIEW 过滤器恰为 `[{scheme: nowave, host: article}]`、
  全 manifest 无 `autoVerify` / 无 `"*"` / 无 `pathPrefix`，iOS 两个 plist 的
  `CFBundleURLTypes` 逐字等于现状且不存在 `com.apple.developer.associated-domains`
  与任何 `.entitlements`。
- 本次评审实跑 `python3 -m unittest discover -s scripts/tests -p 'test_*.py'`
  → **34 项全过**（含上述断言）。

未完成的 4 条全部依赖 owner 提供的 canonical HTTPS origin、正式
bundle/application ID 与签名身份，以及 web 侧托管
`/.well-known/assetlinks.json` 与 `/.well-known/apple-app-site-association`。
issue 正文已明确：这一条要的是「与**批准**的清单一致」，而批准哪个 origin
是 owner 的决定。
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
状态复核（2026-12-06 评审）：

本条仍然有效。仓库侧的负向约束确实已经钉住，本次评审实跑
`python3 -m unittest discover -s scripts/tests -p 'test_*.py'` → 34 项全过，
其中 `ArticleDeepLinkSurfaceTests` 覆盖：

- Android 的 VIEW 过滤器恰为 `[{scheme: nowave, host: article}]`，全 manifest
  无 `autoVerify`、无 `"*"`、无 `pathPrefix`；
- iOS 两个 plist 的 `CFBundleURLTypes` 逐字等于现状，且不存在
  `com.apple.developer.associated-domains` 与任何 `.entitlements`；
- 三处与 Dart 常量 `kArticleDeepLinkScheme` / `kArticleDeepLinkHost` 对齐
  （改任一处即红）。

也就是说「今天这一面没有写宽」是有机器证据的，缺的只是 owner 的批准清单。
剩余四条都要 owner 侧动作：

1. 定下 canonical HTTPS origin（含是否带 `www`、是否带端口），与
   `WEB_BASE_URL` 完全一致；
2. 在 web origin 上公开托管 `/.well-known/assetlinks.json` 与
   `/.well-known/apple-app-site-association`；
3. 把批准值写进 `scripts/tests/test_platform_configs.py` 的同一条断言
   （这需要 origin 定了才能做）；
4. 真机验证冷启动 / 热启动 × 普通 slug、编码与非 ASCII slug、非文章 URL、
   malformed URL，以及未安装 App 时回退 web。

第 1 条定下来之后，第 3 条可以在本仓库内独立完成；第 2、4 条需要域名与
web owner 配合。

```

## #365 · [P2][UI/UX] 完成 Android 与 iOS 真机读屏、最大字号和关键屏幕验收

| 字段 | 值 |
| --- | --- |
| 状态 | 仍有效 |
| 链接 | https://github.com/BrainEno/flutter-blog/issues/365 |
| 建议标签 | `P2`, `ui-consistency` |

### 对照代码的判断依据

```
6 条验收标准全部未勾选，全部需要真机/模拟器与人工读屏。

自动化侧已经有的：
- `test/widget/a11y_text_scale_test.dart`（Flutter 测试环境的字号缩放）；
- `test/widget/persona_sweep.dart` + `persona_sweep_fonts_test.dart`
  （6 人设 × 17 界面的结构级巡检）；
- `test/widget/no_wave_design_test.dart`、`design_components_test.dart`
  （亮/暗与组件级断言）。

本次评审未能执行任何 widget 测试：沙箱里没有 Flutter/Dart SDK
（`which flutter dart` 无输出，`tool/flutter_version.txt` 固定 3.47.8），
因此这些测试的当前状态**未验证**，只能按仓库的 CI 记录采信。
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
状态复核（2026-12-06 评审）：

本条仍然有效，六条验收标准均未勾选，全部需要 Android / iOS 真机或模拟器
与人工读屏，Agent 无法代为完成。

仓库侧的自动化部分已具备，可作为走查的起点：
- `test/widget/persona_sweep.dart`（6 人设 × 17 界面）与
  `persona_sweep_fonts_test.dart`——结构级巡检，可复现；
- `test/widget/a11y_text_scale_test.dart`——测试环境里的字号缩放；
- `test/widget/no_wave_design_test.dart`、`design_components_test.dart`
  ——亮/暗与组件级断言。

建议的走查顺序（按 `docs/accessibility.md` 的清单，Feed → Reader → 评论 →
Editor → Profile），每一步记录：机型、OS 版本、系统字号、亮/暗、步骤、结果。

需要说明的一点：本仓库没有 pixel golden 测试（`docs/visual-acceptance.md`
写明「当前状态：未启用」），因此「视觉」这一项只能靠人眼判断，建议在走查
记录里对每张截图标注「是否可接受」，以便后续决定要不要引入 golden。

```

## #364 · [P1][Testing] 为 no-wave 部署补齐文章发布与媒体生命周期集成验收

| 字段 | 值 |
| --- | --- |
| 状态 | 仍有效 |
| 链接 | https://github.com/BrainEno/flutter-blog/issues/364 |
| 建议标签 | `P1`, `tests` |

### 对照代码的判断依据

```
6 条验收标准全部未勾选，全部依赖一个「明确版本的 staging / test
后端」。

客户端侧已有的（本次评审已核对存在）：
- `lib/features/blog/data/publish/publish_queue_runner.dart` 与
  `test/unit/publish/publish_queue_runner_test.dart`——本地幂等与重试有测试；
- `lib/core/config/app_durations.dart` 的 `publishRetrySchedule` /
  `publishRetryAfter`——重试退避是一处配置；
- `docs/publish-queue.md` 记录了封面先上传并持久化 `cover_url`、文章失败后
  不重复上传封面的顺序。

但这些都只证明客户端自己的行为，无法证明目标部署的 `POST /articles` 是否
真的支持 `Idempotency-Key`、以及媒体 orphan 的清理策略。
```

### 建议的评论文本（复制后手动粘贴；GitHub 不能用链接预填评论）

```
状态复核（2026-12-06 评审）：

本条仍然有效，六条验收标准均未勾选，全部依赖一个「明确版本的 staging / test
后端」，这是 owner 侧的前置输入。

客户端侧能自己做的部分已经就位，本次评审已核对存在：
- `lib/features/blog/data/publish/publish_queue_runner.dart` +
  `test/unit/publish/publish_queue_runner_test.dart`——队列、幂等键与重试有
  本地测试；
- `lib/core/config/app_durations.dart` 的 `publishRetrySchedule` /
  `publishRetryAfter`——重试退避只有一处定义；
- `docs/publish-queue.md` 记录了「先单独上传封面并把 `cover_url` 持久化、
  之后重建文章不再重复上传」的顺序。

仍需 owner / 服务端提供的前置：
1. 一个明确版本的 staging 或 test 后端（不连生产）；
2. 该部署对 `POST /articles` 的 `Idempotency-Key` 的实际行为的答复；
3. 媒体 orphan 的清理/保留策略。

拿到前置后，建议的验证矩阵（按 issue 正文的「受控复现」）：
成功响应丢弃 → 用同一个幂等键重放 → 最终只有一篇文章；账号隔离；队列恢复；
封面上传成功但文章失败后重放不重复上传。

```
