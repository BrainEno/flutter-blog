# 公共模块索引（可检索清单）

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 42cf6a30

「这个仓库里已经有什么」以前只有一份手写的表，在
[架构与约定](architecture.md#公共模块索引) 里。它写对了，但没有挡住它要挡的重复实现：
评审里出现过三次「已知有公共组件，却在页面里又手写了一遍」——标签与分类标签各写了一套
48×48 的点击区（`NoWavePressable` 早就有了），二十处 `withAlpha` 写了字面量
（`NoWaveOpacity` 早就有了），两个角标 cubit 各写了一套账号切换守卫
（`AccountScopedCountCubit` 早就有了）。

这些都不是不知道约定，而是**找不到已经有什么**。所以这份索引不再是给人读的一张表，
而是三样东西：

| 东西 | 在哪里 | 干什么 |
| --- | --- | --- |
| 机器可读目录 | `docs/module-index.json` | 唯一的事实来源；程序能读，页面能校验 |
| 检索入口 | `python3 tool/module_index.py search <词>` | 一条命令回答「有没有现成的」 |
| 守卫 | `tool/ci/check_module_index.py` | 索引与代码不一致就让构建红 |

JSON 是事实来源；[架构与约定](architecture.md#公共模块索引) 里的表和本页底部的「按文件
查看」都是**渲染**出来的，标记之间由 `python3 tool/module_index.py render` 生成。
`tool/ci/check_module_index.py` 会比对磁盘上的渲染结果和 JSON，所以两份渲染不会各自
漂移——也就没有第二份事实来源可以漂移。

## 怎么查

```bash
# 能力、符号、关键词、用法里的字都参与匹配；中文直接写中文
python3 tool/module_index.py search "按压"
python3 tool/module_index.py search snackbar

# 限定类型或文件
python3 tool/module_index.py search "提示" --kind helper
python3 tool/module_index.py search "" --file lib/core/utils

# 机器读：JSON
python3 tool/module_index.py search "角标" --json

# 看全部 / 看一条 / 看与代码是否一致
python3 tool/module_index.py list
python3 tool/module_index.py show NoWaveStatus
python3 tool/module_index.py verify
```

匹配是分词的：默认一个词命中即可，`--all` 要求每个词都命中。命中强度按字段排序——
入口符号最重，然后是关键词、能力名、文件路径、用法说明，所以搜 `NoWaveStatus` 一定排
在搜 `状态` 前面。`--json` 的每一项带 `score` 和 `matched`，方便脚本自己再排序。

## 怎么加一条

1. 先查：`python3 tool/module_index.py search "<能力>"`。找到了就用，别再写一份。
2. 找不到就在 `docs/module-index.json` 的 `entries` 里加一条：
   - `capability`：能力名，用读者会搜的说法（「空态与错误态」，不是「NoWaveStatus」）。
   - `symbol`：入口符号，一个公开顶层名。
   - `file`：它所在的 `lib/` 下的 Dart 文件。
   - `usage`：一句话说清什么时候用、怎么用；这是搜索时唯一会被人读到的说明。
   - `kind`：`widget` / `helper` / `config` / `contract` / `flow` 之一。
   - `group`：按能力分组用的小标题（渲染时按它分节）。
   - `keywords`：中英文都要有——搜「按压」和搜 `pressable` 都得能搜到。
   - `related`：同一个文件里这条能力顺带提供的其它公开名（伴随类型、别名）。
3. 运行 `python3 tool/module_index.py render`，把渲染结果一起提交。
4. `python3 tool/module_index.py verify` 通过，`tool/ci/check_module_index.py` 会绿。

## 覆盖规则

`scanned_directories` 里的目录，每一个公开顶层名都必须被索引认领：作为某一条的
`symbol`，或作为某一条的 `related`。这是这份索引能挡住重复实现的原因——新加一个共用
组件却没人写下来，守卫会当场报出来。

- `lib/core/design/components`：共用 UI 组件（设计系统目录，见
  [界面设计系统](design-system.md)）。
- `lib/core/common/widgets`：共用控件。
- `lib/core/utils`：工具函数——重复实现最常发生在这里（透明度字面量、自己拼日期）。
- `lib/core/config`：配置值的唯一来源（`AppLimits` / `AppDurations`）。

确实不该登记的名字写进 `exemptions`，每条带一句理由。理由不是形式：豁免是决定，
要能被下一个读代码的人看见。例：提示条的时长别名 `kDefaultSnackBarDuration` 被豁免，
因为时长按契约住在 `AppDurations`，能力登记在「时长」那一行。

索引之外的公开名（`lib/core/l10n/`、`lib/core/error/`、`lib/router/` 等）不在覆盖范围
里，但索引里可以登记它们——`Failure`、`localizedFailure`、`RoutePaths`、
`AppSecrets`、`TaxonomyArticlesFlow` 都在里面，因为它们正是「写代码前先查」会用到的东西。

## 按文件查看

同一个问题的另一面：「这个文件已经打开了，里面有什么？」

<!-- module-index:catalogue:start -->
<!-- 由 `tool/module_index.py` 从 `docs/module-index.json` 生成。
     改 JSON，然后运行 `python3 tool/module_index.py render`；
     不要手改这张表 - `tool/ci/check_module_index.py` 会比对。 -->

| 文件 | 公开名 | 能力 | 类型 |
| --- | --- | --- | --- |
| `lib/core/archive/zip_archive.dart` | `ZipArchive`、`ZipArchiveEntry`、`ZipArchiveFormatException`、`ZipArchiveProblem` | 不可信归档读取 | helper |
| `lib/core/archive/zip_format.dart` | `ZipFields`、`zipCrc32` | ZIP 格式常量与校验 | contract |
| `lib/core/common/cubits/account_scoped_count_cubit.dart` | `AccountScopedCountCubit` | 账号级计数角标 | contract |
| `lib/core/common/identity/device_identity.dart` | `AccountChangeListener`、`DeviceIdentity` | 账号变化端口；设备身份 | contract |
| `lib/core/common/widgets/language_menu_button.dart` | `LanguageMenuButton`、`languageLabel` | 语言菜单按钮 | widget |
| `lib/core/common/widgets/no_wave_action_row.dart` | `NoWaveActionRow` | 行动行 | widget |
| `lib/core/common/widgets/no_wave_avatar.dart` | `NoWaveAvatar` | 头像 | widget |
| `lib/core/common/widgets/no_wave_masthead.dart` | `NoWaveMasthead` | 整页报头 | widget |
| `lib/core/common/widgets/no_wave_menu_group.dart` | `NoWaveMenuGroup` | 菜单组 | widget |
| `lib/core/common/widgets/no_wave_section_heading.dart` | `NoWaveSectionHeading`、`NoWaveEyebrow` | 区块标题与眉标 | widget |
| `lib/core/common/widgets/no_wave_status.dart` | `NoWaveStatus` | 空态与错误态 | widget |
| `lib/core/common/widgets/no_wave_wordmark.dart` | `NoWaveWordmark` | 应用字标 | widget |
| `lib/core/common/widgets/theme_toggle_button.dart` | `ThemeToggleButton` | 主题切换按钮 | widget |
| `lib/core/config/app_durations.dart` | `AppDurations` | 时长 | config |
| `lib/core/config/app_limits.dart` | `AppLimits` | 分页与上限 | config |
| `lib/core/content_source/api_origin_allowlist.dart` | `ApiOriginAllowlist` | 后端白名单 | config |
| `lib/core/content_source/article_provenance.dart` | `ArticleProvenance` | 跨源副本溯源 | contract |
| `lib/core/content_source/article_ref.dart` | `ArticleRef` | 文章引用 | contract |
| `lib/core/content_source/backend_switch_service.dart` | `BackendSwitchCoordinator`、`BackendSwitchStage`、`BackendSwitchOutcome`、`BackendSwitchRecord`、`BackendSwitchFailure`、`BackendSwitchService`、`lastBackendSwitchOutcome` | 切换协调；切换结果；切换记录；换后端服务；上次切换结果 | contract |
| `lib/core/content_source/content_source.dart` | `ContentSource`、`ContentSourceCapabilities`、`ContentSourceId`、`ContentSourceTarget`、`contentSourceIdFromWire`、`contentSourceNamespaceFor`、`kNotionApiOrigin`、`kNotionMeProbePath`、`kNowaveHealthProbePath`、`localSourceNamespace`、`notionContentSource`、`notionNamespaceFor`、`nowaveContentSource`、`nowaveNamespaceFor` | 来源描述；来源能力声明；内容源标识；来源目标；来源线名解析；命名空间派生；Notion API origin；Notion 探活路径；探活路径；本机命名空间；Notion 来源派生；Notion 命名空间派生；远端来源派生；远端命名空间派生 | config、contract、helper |
| `lib/core/content_source/content_source_registry.dart` | `ContentSourceRegistry` | 来源注册表 | contract |
| `lib/core/content_source/content_source_scope.dart` | `ContentSourceContext`、`ContentSourceScope`、`activeContentSource`、`activeSourceCapabilities` | 上下文取来源；来源作用域；当前来源；当前来源能力 | helper、widget |
| `lib/core/content_source/content_source_status.dart` | `ContentSourceStatus` | 来源状态行 | contract |
| `lib/core/content_source/content_source_target_store.dart` | `ContentSourceTargetStore` | 来源目标存储 | contract |
| `lib/core/content_source/feed_kind.dart` | `BlogFeedKind`、`allBlogFeedKinds` | 信息流顺序 | contract |
| `lib/core/content_source/pending_buffer_writer.dart` | `PendingBufferWriter`、`PendingBufferWriters` | 待写缓冲条目；待写缓冲登记 | contract |
| `lib/core/content_source/public_article_link.dart` | `PublicArticleLink`、`kNowaveArticlePathSegment`、`kNowaveDeepLinkHost`、`kNowaveDeepLinkScheme`、`parseWebBaseUrl` | 公开链接形状；文章页路径段；深链 host 段；自定义 scheme；网页 origin 解析 | config、contract、helper |
| `lib/core/content_source/source_switch_service.dart` | `SourceSwitchOutcome`、`SourceSwitchRefusal`、`SourceSwitchService`、`lastSourceSwitchOutcome` | 来源切换结果；来源切换拒绝；来源切换服务；上次换源结果 | contract |
| `lib/core/content_source/write_scope.dart` | `WriteScope` | 写入作用域 | contract |
| `lib/core/design/components/no_wave_badge.dart` | `NoWaveBadge`、`NoWaveBadgeTone` | 角标 | widget |
| `lib/core/design/components/no_wave_busy_mark.dart` | `NoWaveBusyMark` | 忙碌指示 | widget |
| `lib/core/design/components/no_wave_button.dart` | `NoWaveButton`、`NoWaveButtonVariant` | 主次按钮 | widget |
| `lib/core/design/components/no_wave_column.dart` | `NoWaveColumn` | 分栏容器 | widget |
| `lib/core/design/components/no_wave_confirm_dialog.dart` | `showNoWaveConfirmDialog` | 确认对话框 | helper |
| `lib/core/design/components/no_wave_end_mark.dart` | `NoWaveEndMark` | 列表末尾标记 | widget |
| `lib/core/design/components/no_wave_entrance.dart` | `NoWaveEntrance`、`NoWaveEntranceScope`、`NoWaveEntranceScopeState` | 页面进入转场 | widget |
| `lib/core/design/components/no_wave_fade_transition.dart` | `NoWaveFadeTransition` | 淡入转场 | widget |
| `lib/core/design/components/no_wave_link_button.dart` | `NoWaveLinkButton` | 文字链接按钮 | widget |
| `lib/core/design/components/no_wave_list_note.dart` | `NoWaveListNote` | 列表注记 | widget |
| `lib/core/design/components/no_wave_loading_label.dart` | `NoWaveLoadingLabel` | 加载文案 | widget |
| `lib/core/design/components/no_wave_notice.dart` | `NoWaveNotice`、`NoWaveNoticeTone` | 提示条 | widget |
| `lib/core/design/components/no_wave_pressable.dart` | `NoWavePressArrow`、`NoWavePressable`、`NoWavePressState` | 按压时的箭头；可按压面 | widget |
| `lib/core/design/components/no_wave_reading_progress.dart` | `NoWaveReadingProgress` | 阅读进度 | widget |
| `lib/core/design/components/no_wave_refresh.dart` | `NoWaveRefresh` | 下拉刷新 | widget |
| `lib/core/design/components/no_wave_return_to_top.dart` | `NoWaveReturnToTop`、`NoWaveReturnToTopState` | 返回顶部 | widget |
| `lib/core/design/components/no_wave_running_head.dart` | `NoWaveRunningHead` | 页内报头 | widget |
| `lib/core/design/components/no_wave_section_head.dart` | `NoWaveSectionHead` | 区块标题 | widget |
| `lib/core/design/components/no_wave_skeleton.dart` | `NoWaveSkeleton`、`NoWaveSkeletonBlock`、`NoWaveSkeletonDivider`、`NoWaveSkeletonLine`、`NoWaveSkeletonList` | 骨架屏 | widget |
| `lib/core/design/components/no_wave_sliding_tabs.dart` | `NoWaveSlidingTabs`、`NoWaveSlidingTab` | 滑动标签页 | widget |
| `lib/core/design/components/no_wave_stamp_switcher.dart` | `NoWaveStampSwitcher` | 印记切换器 | widget |
| `lib/core/design/components/no_wave_tab_bar.dart` | `NoWaveTabBar`、`NoWaveTabDestination` | 底部标签栏 | widget |
| `lib/core/design/design_tokens.dart` | `NoWaveOpacity` | 透明度档位 | config |
| `lib/core/error/failures.dart` | `Failure` | 失败契约 | contract |
| `lib/core/l10n/failure_l10n.dart` | `localizedFailure`、`localizedFailureOr` | 失败文案 | helper |
| `lib/core/l10n/l10n.dart` | `ContextL10n`、`resolveAppLocale` | 界面语言 | helper |
| `lib/core/l10n/tag_l10n.dart` | `localizedTag` | 标签本地化 | helper |
| `lib/core/secrets/app_secrets.dart` | `AppSecrets` | 编译期配置 | config |
| `lib/core/utils/app_logger.dart` | `AppLogger` | 日志 | helper |
| `lib/core/utils/article_deep_link.dart` | `articleLocationFromDeepLink`、`initialLocationForRoute`、`kArticleDeepLinkHost`、`kArticleDeepLinkScheme`、`kArticleWebPathSegment`、`nowaveArticleLink` | 深链解析 | helper |
| `lib/core/utils/article_resource_opener.dart` | `ArticleResourceOpener`、`ArticleResourceLaunch`、`ArticleResourceOutcome` | 外部链接唯一出口 | helper |
| `lib/core/utils/article_resource_url.dart` | `resolveArticleResourceUrl`、`isValidArticleResourceUrl` | 外链白名单 | helper |
| `lib/core/utils/article_share.dart` | `shareArticle`、`articleWebUrl`、`articleWebUrlFor`、`shareArticleText`、`shareSummary` | 分享文章 | helper |
| `lib/core/utils/avatar_url.dart` | `resolveAvatarUrl` | 头像地址 | helper |
| `lib/core/utils/calculate_reading_time.dart` | `calculateReadingTime` | 预计阅读时长 | helper |
| `lib/core/utils/diagnostics_buffer.dart` | `DiagnosticsBuffer`、`DiagnosticsEntry` | 诊断缓冲 | helper |
| `lib/core/utils/diagnostics_file_export.dart` | `DiagnosticsFileExporter`、`DiagnosticsExportAction`、`DiagnosticsFileSharer` | 诊断文件导出 | helper |
| `lib/core/utils/diagnostics_header.dart` | `buildDiagnosticsHeader` | 诊断抬头 | helper |
| `lib/core/utils/diagnostics_report.dart` | `composeDiagnosticsExport`、`describeDiagnosticsWindow`、`kDiagnosticsExportFormat`、`kDiagnosticsExportMaxEntries`、`redactDiagnosticsText` | 诊断导出正文 | helper |
| `lib/core/utils/format_date.dart` | `formatDate`、`formatDateline`、`formatNumber`、`formatPercent`、`formatRecent`、`formatWeekdayShort` | 日期与数字格式 | helper |
| `lib/core/utils/global_snackbar.dart` | `rootScaffoldMessengerKey` | 全局提示条宿主 | helper |
| `lib/core/utils/pick_image.dart` | `pickImage`、`PickImageException`、`PickedImage` | 图片选择 | helper |
| `lib/core/utils/retry_on_connection_closed.dart` | `retryOnConnectionClosed` | 连接中断重试 | helper |
| `lib/core/utils/search_debounce.dart` | `SearchDebounce` | 搜索防抖 | helper |
| `lib/core/utils/show_snackbar.dart` | `showSnackBar`、`NoWaveSnackBarContent` | 提示条出口 | helper |
| `lib/core/utils/stable_hash.dart` | `stableHash32` | 稳定哈希 | helper |
| `lib/features/blog/presentation/bloc/taxonomy_articles/taxonomy_articles_flow.dart` | `TaxonomyArticlesFlow` | 标签与分类浏览 | flow |
| `lib/features/blog/presentation/bloc/taxonomy_articles/taxonomy_paging.dart` | `TaxonomyPaging` | 分类轴分页状态 | contract |
| `lib/features/local_library/domain/article_provenance_store.dart` | `ArticleProvenanceStore` | 溯源存储端口 | contract |
| `lib/features/local_library/domain/local_article.dart` | `LocalArticle`、`LocalArticleIds` | 文章的作者日期；本机文章的身份 | contract、helper |
| `lib/features/local_library/domain/local_article_copy.dart` | `LocalArticleCopier` | 抄进本机库 | contract |
| `lib/features/local_library/domain/local_article_markdown_import.dart` | `readMarkdownImportBatch` | 本机 Markdown 批量导入 | helper |
| `lib/features/local_library/domain/local_docx_document.dart` | `buildLocalLibraryDocx` | 本机库导出为 Word | helper |
| `lib/features/local_library/domain/local_docx_package.dart` | `buildLocalDocxPackage`、`looksLikeLocalDocx` | OPC 包写入；认出 Word 文件 | helper |
| `lib/router/route_paths.dart` | `RoutePaths` | 路由路径 | config |

<!-- module-index:catalogue:end -->
