# 本机文章库的导出

> 状态：active ｜ 最后核对：2026-12-01 @ af1be75

「本机文章库」（`lib/features/local_library/`）是**只属于这台设备**的写作区：不登录也能用，
内容不进 no-wave 后端，也不参与任何同步。本页只讲它的**导出**：把整库写成一个文件、交给系统
分享面板。库本身的读写与冲突语义在 [ADR 0005](adr/0005-local-write-atomicity-and-conflict-reporting.md)
和 [SQLite 存储](sqlite-storage.md)。

## 能做什么

- 列表页右上角一个 `ios_share` 图标，一次导出**整个库**——不是选中若干篇。
- 问一次格式，写一个文件：
  | 格式 | 文件 | 装了什么 | 能不能读回来 |
  | --- | --- | --- | --- |
  | `backup` | `belog-local-backup-<YYYYMMDD>-<HHMMSS>.json` | `LocalArticleCodec.encodeBackup` 的全部字段（含 `revision`、时间戳、目录） | 能，`decodeBackup` 是它的逆 |
  | `markdown` | `belog-local-markdown-….md` | 每篇一段 `---` 头部（`title`/`summary`/`tags`/`folder`，空的省略）+ 正文 | 半能：`decodeMarkdown` 存在，但**没有导入入口** |
  | `text` | `belog-local-text-….txt` | 只有「标题 / 空行 / 正文」 | 半能，同上 |
- 名字里的时间是**本地**时间，因为它是作者在分享面板里认文件的依据。
- 文件写在应用临时目录，落哪儿由分享面板决定；导出前会先删掉**自己**留下的旧文件
  （前缀 + 三个格式名 + 三个扩展名都对上才算「自己的」，别的导出器的草稿一概不碰）。

## 丢了什么，写在哪儿

`text` 是有损转换，损失不靠界面文案兜，靠 codec 报：`encodeText` 每篇返回
`ConversionResult<String>`，其 `notes` 用 `ConversionNoteCode` 说明丢的是哪一类。导出器把整库
的 note 按 code **去重后**汇总，库页把它们列在搜索框上方的 `NoWaveNotice` 里，而不是塞进会自己
消失的 snackbar——那份说明描述的文件此刻可能还在分享。

只有 `metadataDropped` 与 `formatFlattened` 有中文文案。`titleInferred` 与 `unknownKey` 是**读**
文件时才会产生的 note，本机库现在没有导入入口，所以 `localLibraryExportNote()` 对它们返回
`null`：目录里放一句没有屏幕能显示的文案，比少一句更糟（`test/unit/core/ui_copy_literals_test.dart`
的规矩是整个界面都走 ARB）。switch 保持穷尽，所以哪天真加导入，编译器会逼着补文案。

## 没做什么（以及为什么）

- **没有导入。** 读文件的三个 codec（`decodeBackup`/`decodeMarkdown`/`decodeText`）在库里是死代码，
  只有测试调用。这是选择，不是遗漏：`decodeBackup` 与现有行相撞时的策略（覆盖？并存？逐条比对？）
  就是冲突 UI 本身，而那块还没定（见 ADR 0005 未解决项）。
- **没有 DOCX。** `pubspec.yaml` 里没有任何 docx 读写依赖，codec 文件注释也写了：WordprocessingML
  是一个需要自己写出的 zip，把 `.md` 改名不是转换（ADR 0001 的 P2 判断）。
- **没有多文件分享。** 12 篇也是 1 个文件。多文件分享是对「平台上每个接收方都会取全部附件」的承诺，
  而它的失败方式是安静地只拿第一篇。
- **按钮不排队。** 一次导出进行中，图标禁用而不是允许第二次点击：同秒的两个文件名相同，会互相覆盖。

## 时间戳的一个坑

备份文件里的 `createdAt`/`updatedAt`/`exportedAt` 一律是 UTC 字符串，而文件名里的时间是**本地**的。
这两件事不冲突，但会让「写出去再读回来应当相等」这种断言变红：`DateTime.==` 要求两边同为 UTC
或同为本地，同一瞬间的本地值与 UTC 值不算相等。将来做导入时同理——比较库里那一行和文件里那一行
是不是同一份，要比瞬间，不能直接 `==`。

## 接线

`LocalArticleExporter` 是一个端口（`domain/local_article_export.dart`），实现是
`data/local_library_export.dart` 的 `LocalLibraryExporter`，注入点三处都留了缝：
`temporaryDirectory`、`share`、`clock`。跟 `DiagnosticsFileExporter` 与 `UserDataExporter` 同一个
形状，因此也能用同样的方式测：单测给临时目录 + 记录用的 sharer + 定死的钟，widget 测试用
`test/support/recording_local_exporter.dart`，一个字节都不写。
