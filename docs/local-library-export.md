# 本机文章库的导出

> 状态：active ｜ 最后核对：2026-12-06 @ e61d3df

「本机文章库」（`lib/features/local_library/`）是**只属于这台设备**的写作区：不登录也能用，
内容不进 no-wave 后端，也不参与任何同步。本页只讲它的**导出**：把整库写成一个文件、交给系统
分享面板。库本身的读写与冲突语义在 [ADR 0005](adr/0005-local-write-atomicity-and-conflict-reporting.md)
和 [SQLite 存储](sqlite-storage.md)。

## 能做什么

- 列表页右上角一个 `ios_share` 图标，一次导出**整个库**——不是选中若干篇。
- 问一次格式，写一个文件：
  | 格式 | 文件 | 装了什么 | 能不能读回来 |
  | --- | --- | --- | --- |
  | `backup` | `belog-local-backup-<YYYYMMDD>-<HHMMSS>.json` | `LocalArticleCodec.encodeBackup` 的全部字段（含 `revision`、时间戳、目录），外面套 `format`/`version: 2`/`exportedAt`/`checksum` | 能，`decodeBackup` 是它的逆 |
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

- **导入没有屏幕。** 相撞时的策略这一轮定了，界面上还按不了它：`decodeBackup` 读出文件，
  `buildLocalArticleImportPlan` 按 id 把每一行分成 `add`/`update`/`unchanged`，
  `applyLocalArticleImport` 只写计划点名的行——新增走 `create`（id 被占了就是冲突，不覆盖），
  改动走 `commit` 并拿预览时看到的 `revision` 当写条件（作者在确认框开着的时候又改了一次，
  这一行会被**拒**，不会被重试）。这套语义与它的测试都在 `domain/local_article_import.dart` 与
  `test/unit/local_library/local_article_import_test.dart`；缺的是一个把三类数量报给人看、
  并让人按一次的界面（以及 `markdown`/`text` 那两条只写了 codec 的路）。写在这里而不去补那个界面，
  是 ADR 0008 的原顺序：先让「丢了什么」有地方说，再给按钮。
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

导入计划落地时这条坑是这样绕开的：`_sameContent` **不比**时间戳，也不比 `revision`——那两个数
描述的是「这台设备上这一行被写过几次、什么时候写的」，不是作者写下的文字。把它们算进比较，每次
导入都会显示成「有改动」；把它们完全排除，同一个文件倒进来两次就是第二次全灰。落库时写入的是
文件里那一行原样（含它的 `updated_at`），所以列表按「那篇稿子被写下的时间」排序，不按「它被复制
的时间」——一个导入过的库看起来应当像被导入的那样，这是选择，不是默认。

## 校验和：是什么，不是什么

`version` 从 1 升到 2 的唯一原因是文件里多了一个 `checksum` 字段，值是 `fnv1a32:<8 位十六进制>`。

- **它算的是文章数组，重新编码成紧凑形式那一串**：`canonicalBackupArticles` = 写出去与读回来共用的
  同一个函数、同一份字段顺序（`jsonEncode([...])`），而文件里那一段是它美化后的版本。摘要对的是
  这个紧凑串而不是整个文件，所以分享面板重新折行不会让校验失败；`exportedAt` 在摘要之外——它不是
  内容，改它不该让「文件被改过」这句话成立。
- **它证明的是完整性，不是来源。** 所以字段叫 `checksum`，不叫 signature：一个能验它的 app 也能
  伪造它。任何地方都不可以把「校验和相符」读成「这确实是本机写出去的那份」。
- **v1 文件不算故障。** 那时还没有这个字段：`decodeBackup` 返回
  `LocalArticleBackupChecksum.absent`，导入照做，但界面必须说「这份文件早于校验和，未经核对」。
  一句假话（把它报成已验证）与一句夸大的话（把它报成损坏）在这里是同一类错误。
- **v2 文件对不上就整份拒绝**，不做「先导入读得懂的行」。这个 app 没有第二个能伪造该值的写入者，
  所以不匹配只有两种解释：文件被改过，或被截断——两种都不值得赌一半。
- 算法是纯 Dart 的 FNV-1a32（`pubspec.yaml` 里没有直接的 `crypto` 依赖），乘法拆成两个半截，
  使中间值不超过 2^53：VM 上是 64 位整数、JS 编译里是 double，一个依赖宿主整数宽度的校验和比没有
  更糟。`backupDigest` 因此是公开的，并被 `local_article_codec_test.dart` 钉在参考实现的已知值上
  （`""`、`"a"`、`"foobar"`），而不是钉在这段代码自己的输出上。

## 接线

`LocalArticleExporter` 是一个端口（`domain/local_article_export.dart`），实现是
`data/local_library_export.dart` 的 `LocalLibraryExporter`，注入点三处都留了缝：
`temporaryDirectory`、`share`、`clock`。跟 `DiagnosticsFileExporter` 与 `UserDataExporter` 同一个
形状，因此也能用同样的方式测：单测给临时目录 + 记录用的 sharer + 定死的钟，widget 测试用
`test/support/recording_local_exporter.dart`，一个字节都不写。
