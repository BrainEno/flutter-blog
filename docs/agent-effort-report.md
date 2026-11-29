# 统一内容源：本次 agent 工作与验证报告

> 状态：draft ｜ 最后核对：2026-11-29 @ bd202d0 ｜ 分支 `arena/1c7873b9-flutter-blog`

这份报告只记**实际做过什么、实际验证到哪一步**。凡是没跑过的命令，下面都写「未运行」，
不写「通过」。

## 1. 时间与规模

| 项 | 值 |
| --- | --- |
| 开始 | 2026-11-29T03:21:48+00:00 |
| 结束 | 2026-11-29T03:44:33+00:00 |
| 时长 | 约 23 分钟（不含用户等待） |
| 改动文件 | 59（其中 44 个新增 Dart 文件，12 个新增/修改测试文件，5 个文档） |
| 行数 | +14 971 / −12（未跟踪文件按整文件行数计入） |
| 新增测试文件 | 12（含 1 个 widget 测试目录下的页面测试） |
| 新增测试用例 | 117 个 `test` / `testWidgets`（`grep -c` 实测；未执行，见 §1 命令表） |

命令与门禁的实际结果：

| 检查 | 结果 |
| --- | --- |
| `flutter pub get` | **未运行**（沙箱无 Flutter SDK，`pub.dev` 不可达） |
| `dart format --set-exit-if-changed` | **未运行** |
| `flutter analyze --fatal-infos` | **未运行** |
| `flutter test --coverage` | **未运行** |
| `flutter build apk --release` | **未运行** |
| CI | **未运行**（本地无 runner，且不能推送跑远端 CI） |
| Dart 语法检查（自建 tree-sitter 检查器） | **已运行**：765 个文件，仅 6 个已知误报（4 个裸 `library;`、2 个 `setUp(() async {…})`），新增/改动文件 0 错误 |
| `tool/ci/check_core_dependencies.py` | **已运行**：通过 |
| `tool/ci/check_env_asset_contract.sh` | **已运行**：通过 |
| `tool/ci/check_doc_claims.sh` + `test_check_doc_claims.py` | **已运行**：通过（8 个测试） |
| `tool/ci/test_check_localizations.py` | **已运行**：通过（4 个测试）；另自查 ARB 键集 en/zh 各 1218 个、完全一致、占位符声明一致 |

## 2. 已完成并且有测试证据（代码级）

> 这里的「有测试证据」指**写了对应的测试**。因为 SDK 不可用，这些测试一次都没有执行，
> 所以它们目前等于「可审查的验收规格」，不等于「已验证的行为」。真正的证据要等 §4。

1. **领域契约**：`Article` / `ArticleRef` / `ArticleCopy` / `ContentLoss` / `ArticleRemoteLink` /
   `ArticleSyncState`、`ArticleSource` 端口、能力声明。
   → `test/unit/sources/article_source_manager_test.dart`（切换、持久化、失败隔离、默认回退）
2. **本机源**：`SqliteLocalArticleStore` 的增删改查、串行写、搜索、标签/文件夹、发布链接、
   `findByRemote`、`lastPublishedMicros`。
   → `test/unit/sources/local_article_store_test.dart`（12 例）
3. **本机编辑器**：2 秒静默后落盘、无标题不写、显式保存报错、切文章不串写、flush、删除、
   标签/文件夹。
   → `test/unit/blocs/local_editor_cubit_test.dart`（12 例）
4. **文件格式**：MD/TXT/DOCX/JSON 的往返、front matter、BOM、H1 提为标题、DOCX `Title` 样式、
   损坏 ZIP、DOCX 归档里有 `word/numbering.xml`、损失报告。
   → `test/unit/files/article_file_codec_test.dart`（17 例）
5. **Notion schema / 映射**：按类型找标题属性、建议映射、只读属性、`remap` 的三种结果、
   `signature` 变化、JSON 往返。
   → `test/unit/notion/notion_schema_test.dart`（9 例）
6. **Notion 块**：读（标题/列表/任务/代码/表格压平/未知块计数/不完整/过期图片）与写
   （2000 字符拆分、表格与 HTML 拒绝、空正文、往返）。
   → `test/unit/notion/notion_blocks_test.dart`（14 例）
7. **Notion 传输**：固定版本头、搜索数据源、schema、分页与 `page_size` 上限、401/404/429、
   空 token 不发请求、建页 parent 是 `data_source_id`、子块分页、坏 JSON。
   → `test/unit/notion/notion_api_client_test.dart`（13 例 + 5 个连接管理器例）
8. **no-wave 适配器**：无会话时零请求、列表过滤、发布带 `NowaveSessionFence`、无 revision
   拒绝更新、`refresh` 强制 fresh、删除、认证失败识别。
   → `test/unit/sources/nowave_article_source_test.dart`（10 例）
9. **跨源发布**：首次发布记链接、重复发布更新、复制不记链接、失败不改本机、远端变更需确认、
   远端被删可重发、非本机文章拒绝、目标列表、复制到本机幂等。
   → `test/unit/sources/article_publisher_test.dart`（12 例）
10. **冲突检测与解决**：upToDate / remoteOnly / localOnly / conflict，三种解决分支的文本与
    链接一致性，无链接与远端消失的情况。
    → `test/unit/sources/article_sync_service_test.dart`（9 例）
11. **依赖注入**：新模块 `lib/di/sources_module.dart` 注册的类型进了 `app_modules_test.dart`
    的对照表（缺表会失败），并加了 `NowaveSessionIdentity` 别名以保持模块顺序无关。
12. **本机书库页面**：空态、列文章、点开编辑器、删除先确认、搜索。
    → `test/widget/local_library_page_test.dart`（4 例）

## 3. 已完成但**没有**真实环境验证

- **Notion 的全部网络行为**：端点、`Notion-Version: 2026-03-11`、`data_sources` 系列路径、
  分页、限流与 `Retry-After`、`in_trash`，全部按官方文档实现，只用 `MockClient` 测过协议形状，
  从未访问过真实工作区。
- **Notion 设置页 / 内容源页 / 本机编辑器页的视觉与交互**：写了 widget 测试的只有本机书库；
  另外三屏没有任何运行时验证（连 golden 都没有，因为跑不了）。
- **DOCX 在 Word / WPS / Google Docs 里能否打开**：编号部件是按 OOXML 写的，未用真实
  办公软件打开过。
- **Android/iOS 的分享面板、文件选择器**：走既有的 `share_plus` / `file_selector`，本机没有
  设备可验证。
- **迁移 v22 → v23 在真实数据库上**：只在 `NativeDatabase.memory()` 上跑过建表逻辑（还是
  跑不了的状态）。

## 4. 部分完成（明确没做完）

1. **编辑器内发布**：发布入口目前在本机文章列表的行菜单里（`local_library_tile.dart`），
   没有并入编辑器表单。`docs/unified-content-sources.md` §12 已列为后续。
2. **Notion OAuth**：没有实现，也没有假装实现。需要外部提供的凭据在文档 §10 明确列出。
3. **Notion → no-wave 的正文写入**：`ArticlePublisher` 支持 Notion → 本机；直接
   Notion → no-wave 需要先落到本机（两跳），这是刻意的最小实现，文档里写了。
4. **后台同步 / webhook**：没有。冲突只在作者主动查看或发布时发现，文档与 UI 文案都不声称
   实时。
5. **发布队列与新发布的关系**：既有的 no-wave 发布队列（失败重试、幂等键）没有接入
   `ArticlePublisher`。两者现在井水不犯河水，但作者可能期望「失败的发布自动进队列」。

## 5. 没做（本次范围外）

- 真机/模拟器验收、外网 Notion 联调、CI 运行、覆盖率实测。
- 把 `docs/notion-content-source-assessment.md` 推进为「已验收」。
- 任何新依赖（`pubspec.yaml` 未改）。

## 6. 技术债

| 债 | 位置 | 影响 |
| --- | --- | --- |
| 编辑器分页只做了第一页（`LocalLibraryState.nextCursor` 有值但页面不取下一页） | `local_library_page.dart` | 超过 50 篇时列表只显示前 50 篇，界面用 `NoWaveListNote` 明说而不是假装完整 |
| `NotionArticleSource._readBody` 每层容器多一次请求（深度上限 3） | `notion_article_source.dart` | 大文档读取代价高，需要按真实限流再评估 |
| `nowave.*` 元数据字段靠字符串键维护 | `nowave_article_source.dart` | 改数据层字段名时容易漏改 |
| 本机文章设备级、不跟账号 | `app_database.dart` v23 | 换设备要靠 JSON 备份；已写进文档与限制 |
| 新增代码没有实测覆盖率 | 全部 | `coverage_threshold.json` 的门禁现在对新代码是盲的 |

## 7. 架构风险

1. **两套文章模型并存**（`Blog` 与 `Article`）。`NowaveArticleSource` 是唯一的桥，任何一端加字段
   都要过桥。这是「不重写」的代价，比一次性迁移风险低，但需要持续维护。
2. **「同步状态」的语义容易被误读**。`ArticleSyncState` 只描述与上次发布的关系；若后续有人
   加后台轮询，必须同时改 UI 文案，否则会变成假的实时。
3. **本机文章的账号归属**是一个产品决策，不是技术缺陷。若产品要求「跟账号走」，v23 的表结构
   需要加 owner 列并做数据归属迁移，届时要重新评估。
4. **文档与代码同步**。`check_doc_claims.sh` 只校验索引、状态头与路径存在性，不校验行为描述。
   这次的文档刻意只用「已实现 / 未验证 / 未实现」三种措辞，靠人来守。

## 8. 判据对照（A–J）

| 场景 | 代码是否覆盖 | 测试是否写了 | 是否实跑 |
| --- | --- | --- | --- |
| A 仅本机、不登录 | 是 | 是（书库页 widget 测试、源管理器） | 否 |
| B 飞行模式写文章 | 是（自动保存全在本机路径） | 是（编辑器 cubit） | 否 |
| C 本机 → Notion（授权后创建） | 是 | 是（publisher + notion client mock） | 否 |
| D Notion → no-wave（no-wave token 过期） | 部分（经本机两跳，no-wave 侧需重新登录） | 是（publisher + nowave 适配器） | 否 |
| E no-wave 离线 → 本机 | 是（`copyToLocal` 先读正文） | 是 | 否 |
| F 发布 Notion 失败、本机不变 | 是 | 是 | 否 |
| G 防重复发布 | 是 | 是 | 否 |
| H Notion / 本机冲突检测 | 是 | 是 | 否 |
| I DOCX 导入 → 编辑 → 导出 | 是 | 是（编解码往返） | 否 |
| J 切换账号后看不到别的账号草稿 | 是（no-wave 侧沿用既有分区；本机文章是设备级、与账号无关） | 部分（本机侧有测试，跨账号场景未写 widget 测试） | 否 |

## 9. 第二轮补充：没有后端时也能启动（本次）

`9ab57bd` 让「本机是一等源」在数据层成立，但启动仍要求 `API_BASE_URL` 存在，否则 `initDependencies`
抛错、`StartupFailureApp` 占满整屏——数据层成立、启动层不成立。本轮补上这个缺口：

| 改动 | 位置 | 测试（**写了，未运行**） |
| --- | --- | --- |
| 启动形态二分：缺/空 ⇒ 本地模式，存在但非法 ⇒ 仍抛错 | `lib/boot/boot_mode.dart`、`lib/init_dependencies.dart` | `test/unit/boot/boot_mode_test.dart` |
| 只注册不需要后端的模块；no-wave 成员读取即抛 | `lib/di/dependency_context.dart`、9 个 `*_module.dart`、`lib/di/sources_module.dart`、`lib/di/core_module.dart`（阅读历史随 origin 一起 gated） | `test/unit/di/local_only_boot_test.dart`、`app_modules_test.dart` 新增本地模式用例 |
| 路由树：无 shell、`/` → 内容源中心、无认证路由 | `lib/router/app_router.dart`、`lib/app.dart` | `test/widget/local_only_router_test.dart`、`route_paths_test.dart` |
| 根 provider 不再无条件放 `AuthBloc` | `lib/boot/no_wave_boot_app.dart` | 既有 `no_wave_boot_app_test.dart` 用的是 `appBuilder`，不受影响 |
| boot 序列：只读文本大小偏好，其余 no-wave 步骤整段跳过 | `lib/boot/boot_sequence.dart` | — |
| 文档：两种 boot 形态、ADR 0017 补充决定、README 本地模式入口 | `docs/startup.md`、`docs/unified-content-sources.md`、`docs/architecture-decisions/0017-*`、`README.md` | `check_doc_claims.sh` **已运行**：通过 |

实际跑过的检查（本轮）：改动/新增 72 个 Dart 文件过 tree-sitter 语法检查 **0 错误**；
`tool/ci` 四个 Python 套件 **OK**；`check_core_dependencies.py`、`check_env_asset_contract.sh`、
`validate_agent_contract.sh`、`check_doc_claims.sh` **通过**。`flutter analyze` / `flutter test`
/ `dart format` / 构建 **仍未运行**（沙箱无 Flutter SDK），所以以上测试同样只是可审查的规格。
