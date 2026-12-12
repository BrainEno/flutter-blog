# 本机文章库的导出与导入

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 1e555c27

「本机文章库」（`lib/features/local_library/`）是**只属于这台设备**的写作区：不登录也能用，
内容不进 no-wave 后端，也不参与任何同步。本页讲它的**导出**（把整库写成一个文件、交给系统
分享面板）与**导入**（读回这样一个文件）。文件名仍叫 `local-library-export.md`：ADR 与
程序文档都用这个路径引它，改名字会让那些引用一起烂掉，所以留名改题。
库本身的读写与冲突语义在 [ADR 0005](adr/0005-local-write-atomicity-and-conflict-reporting.md)
和 [SQLite 存储](sqlite-storage.md)。

## 能做什么

- 列表页右上角两个图标：`ios_share` 一次导出**整个库**，`file_download` 从一个文件**整库导入**
  ——两者都不是选中若干篇，也不问「要哪几篇」。
- 问一次格式，写一个文件：
  | 格式 | 文件 | 装了什么 | 能不能读回来 |
  | --- | --- | --- | --- |
  | `backup` | `belog-local-backup-<YYYYMMDD>-<HHMMSS>.json` | `LocalArticleCodec.encodeBackup` 的全部字段（含 `revision`、时间戳、目录），外面套 `format`/`version: 2`/`exportedAt`/`checksum` | 能，列表页那个 `file_download` 就是它：`decodeBackup` 是它的逆 |
  | `markdown` | `belog-local-markdown-….md` | 每篇一段 `---` 头部（`title`/`summary`/`tags`/`folder`，空的省略）+ 正文 | 半能：`decodeMarkdown` 存在，但**没有导入入口**——导入只认 backup |
  | `text` | `belog-local-text-….txt` | 只有「标题 / 空行 / 正文」 | 半能，同上 |
  | `docx` | `belog-local-docx-….docx` | 整库一个 Word 文档：每篇从 `Title` 段起，标题/列表/引用/代码/表格/链接映射到 `styles.xml` 里**已定义**的样式 | **不能**——写得出、读不回，选到这种文件时导入侧会明说（见「导入这一侧」） |
- 名字里的时间是**本地**时间，因为它是作者在分享面板里认文件的依据。
- 文件写在应用临时目录，落哪儿由分享面板决定；导出前会先删掉**自己**留下的旧文件
  （前缀 + 格式名 + 扩展名都对上才算「自己的」，清单从 `LocalLibraryExportFormat.values` 推出来，
  所以加一个格式不会漏清理；别的导出器的草稿一概不碰）。
- `docx` 是四个格式里唯一**不是文本**的：`LocalExportFile.contents` 因此是 `Uint8List`
  （`backup`/`markdown`/`text` 读它时用 `.text`），落盘走 `writeAsBytes`。

### 映射到 Word 时的三条硬规矩

Markdown 的结构必须映射成 Word 里同形的结构，不能只是「看起来像」：

- **列表的层级声明在 `numbering.xml` 的每一级上。** 有序列表九级的记号分别是 `%1.`…`%9.`，
  无序列表按 `Symbol` 的实心圆、`Courier New` 的 `o`、`Wingdings` 的方框三级循环，
  每级都声明 `<w:start w:val="1"/>`、自己的缩进与画这个记号所需的字体
  （`w:ascii`/`w:hAnsi`/`w:cs`/`w:hint`），外层再声明 `<w:multiLevelType w:val="multilevel"/>`。
  九级共用一个 `%1.` 等于没有层级——Word 不会替你区分嵌套。
  有序套无序再套有序都不会打断编号；回到父层，编号从断处接着走。
  两个图形记号写的是**私有区码位** `U+F0B7`/`U+F0A7`，不是看得见的 `•`/`▪`：
  符号字体是按 `U+F000 + 字形码` 寻址的，Word 自己的编号模板与 pandoc 的 DOCX writer
  写的都是这两个值，而 `U+2022` 要等阅读器自己去替换。
- **表头行按表头写。** 认得出表头（`thead` 里的行，或整行都是 `th`）就把该行单元格加粗，
  并在行上写 `<w:trPr><w:tblHeader/></w:trPr>`，让它在跨页时重复；正文行不加粗——
  「表头只有一种视觉」是把作者的意图丢掉。某行少给一列不算丢失：按声明的网格补成空单元格，
  与 Markdown 自己的渲染一致，因此**不**报 `ConversionNote`（报一次没有发生的损失同样是说谎）。
- 以上每一条都只有**把包读回来**才看得出来，所以测试是把 zip 解开、读 `word/document.xml`
  与 `word/numbering.xml` 的部件内容，按元素结构断言（含子元素顺序），不断言生成的字符串。

`|:---:|` 这类**列对齐**也写进去了：解析器把对齐标在每个单元格上，映射成该格段落的
`<w:jc w:val="center|right|left"/>`，没声明的列就不写——「居中对齐」与「什么都没说」
是两件事。至于单元格里手写的 `<table>`/`<ul>`：本片用的语法集把行内 HTML 当**纯文本**
（`InlineHtmlSyntax` 继承 `TextSyntax`），于是标签原样落进文档，与站内渲染看到的是同一件东西，
不是导出额外造成的损失，所以不为它报 note。

## 容器要自己说得通

一个 `.docx` 同时是两样东西，而这两样会各自坏掉，所以需要两道各自独立的守卫。

**第一道：它得是一个合法的 ZIP。** 由 `test/unit/local_library/local_docx_test.dart` 管，
那里用一个只认这一位生产者（stored + raw deflate，无 ZIP64、无 data descriptor）的回读器逐条
校验 CRC 与字段——刻意不调 `lib/core/archive/` 那个生产读取器，否则 `zipCrc32` 写错也能靠自己
圆过去。

**第二道：里面的部件要能互相找到。** 一个 ZIP 可以完美无缺而 Word 仍报「内容有问题」，因为原因
藏在部件之间：某个部件没有任何内容类型指向它，文档正文里的 `r:id` 在旁边的 `.rels` 里没人声明，
或者根关系压根没指向一个文档。这一道此前**没有守卫**——下一个加部件的人（最可能的场景是图片：
`.rels` + `[Content_Types].xml` 两处都要改）可以写出一个打不开的文件而 CI 全绿。
现在有了：`test/support/opc_contract.dart` 是那段结构判定，`test/unit/local_library/local_docx_opc_test.dart`
先用它审本应用写出的每一种形状（单篇、含表格/列表/链接的富文本、八篇多链接），再逐条喂给它
故意写坏的包，证明每条规则真的会响（一个不会抱怨的审计等于一个没有审计）。

规则是 ECMA-376 Part 2 里真正承重的那几条，且**对着别人的包核过**：一个 Word 自己存下的包
（17 个部件，包里的部件 docProps/app.xml 自称 Microsoft Macintosh Word）与 14 个 pandoc 写出的包
全部判定为干净。这一步不是走过场——它当场逮到镜像
自己两处过严：

- Word 在 `word/_rels/document.xml.rels` 里写 `../customXml/item1.xml`。`Target` 是**相对该部件
  所在目录**的，所以 `..` 要先弹出 `word/` 这一步；只从目标里划掉 `..` 的回判器会把真包说成坏的。
- `TargetMode="External"` 的 `Target` 可以是相对路径（`[下一篇](next.docx)` 就是这个形状）：
  「包外」不等于「绝对 URI」。原来的判定要求它有 scheme，会误报本应用自己的导出。
  现在只报真正矛盾的那种：标了 External，指的名字却是包里的一个部件。

**仍然没验的**：这两道都只证明包**自洽**，不证明它在桌面 Word / LibreOffice 里排版如预期
（§三 C.16，本仓库没有那些环境）。自洽是必要条件，不是充分条件，这一格照旧写未验证。

## 丢了什么，写在哪儿

`text` 是有损转换，损失不靠界面文案兜，靠 codec 报：`encodeText` 每篇返回
`ConversionResult<String>`，其 `notes` 用 `ConversionNoteCode` 说明丢的是哪一类。导出器把整库
的 note 按 code **去重后**汇总，库页把它们列在搜索框上方的 `NoWaveNotice` 里，而不是塞进会自己
消失的 snackbar——那份说明描述的文件此刻可能还在分享。

`docx` 另外用 `mediaDropped` 报「正文指向的图片没有写入」——导出什么都不抓取，
所以图片引用只能留在文件外面。现在有三条文案：`metadataDropped`、`formatFlattened`、
`mediaDropped`。`titleInferred` 与 `unknownKey` 是读
`markdown`/`text` 时才会产生的 note，而导入只读 backup——backup 的 codec 不产生任何 note，
所以这两个仍然没有屏幕，`localLibraryExportNote()` 对它们照旧返回 `null`：目录里放一句没有
屏幕能显示的文案，比少一句更糟（`test/unit/core/ui_copy_literals_test.dart` 的规矩是整个界面
都走 ARB，`test/unit/core/local_import_copy_test.dart` 则反向要求**导入那 20 句每句都有人引用**）。
switch 保持穷尽，所以哪天真读 `markdown`，编译器会逼着补文案。

## 没做什么（以及为什么）

- **导入只读 backup 文件。** 选到一个 `markdown` 或 `text` 时，界面说的是「这不是本机的文章库
  备份」，而不是想办法读它——`decodeMarkdown`/`decodeText` 依然只有测试调用。理由不是懒：
  那两个格式**不保证**能读回原样（`text` 连标签都不带），把它们接进一个会写库的入口，等于把
  「导出丢了什么」这笔账在导入时悄悄抹掉。
- **导入不能挑篇。** 与导出对称：整库进、整库出，预览里给的是三类数量与会被替换的那几篇的
  标题，不是一排复选框。逐条挑选要的是另一套语义（挑中之后的顺序、只导入一半标签怎么办），
  那些还没有决定。
- **DOCX 写得出来，读不回来。** 这是 [ADR 0015](adr/0015-writing-a-word-document-and-refusing-to-read-it.md)
  的分期，不是缺口：写侧只需要把**已知的**字节装进一个 OPC 包（`domain/local_docx_package.dart` 手写，
  `dart:io` 的 `ZLibCodec(raw: true)` 出 deflate，`pubspec.yaml` 一个依赖都没加）；
  读侧要面对的是别人写的包与 WordprocessingML，而那需要先有一个不属于任何来源的归档读取器——
  12-12 已把它从 `notion_zip.dart` 的 Notion 语义里泛化到 `lib/core/archive/`（`ZipArchive` 读，
  `ZipFields`/`zipCrc32` 是被写侧共用的一份格式数字）。**没有定义清楚「支持的子集」之前不许解析**：尽力抽 `<w:t>` 拼成文本看起来能用，
  实际是静默改写样式、列表、表格与链接，而作者以为拿到了副本。
  导出侧因此先把子集写死在映射里，并让三类损失通过 `ConversionNote` 自己说出口。
- **没有多文件分享。** 12 篇也是 1 个文件。多文件分享是对「平台上每个接收方都会取全部附件」的承诺，
  而它的失败方式是安静地只拿第一篇。
- **按钮不排队。** 导出进行中那个图标禁用而不是允许第二次点击：同秒的两个文件名相同，会互相覆盖。
  导入也一样，而且理由更硬：两次读取对着的是同一个库，后一次的预览会踩在前一次刚写完的版本上。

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
  `LocalArticleBackupChecksum.absent`，导入照做，而界面把「这份文件早于校验和，未经核对」写在
  确认**之前**（它会改变要不要按下去）与确认**之后**（它描述的是留下的是一个没核对过的库）。
  一句假话（把它报成已验证）与一句夸大的话（把它报成损坏）在这里是同一类错误。
  `test/widget/local_library_import_test.dart` 钉的是这两处都在。
- **v2 文件对不上就整份拒绝**，不做「先导入读得懂的行」。这个 app 没有第二个能伪造该值的写入者，
  所以不匹配只有两种解释：文件被改过，或被截断——两种都不值得赌一半。
- 算法是纯 Dart 的 FNV-1a32（`pubspec.yaml` 里没有直接的 `crypto` 依赖），乘法拆成两个半截，
  使中间值不超过 2^53：VM 上是 64 位整数、JS 编译里是 double，一个依赖宿主整数宽度的校验和比没有
  更糟。`backupDigest` 因此是公开的，并被 `local_article_codec_test.dart` 钉在参考实现的已知值上
  （`""`、`"a"`、`"foobar"`），而不是钉在这段代码自己的输出上。

## 导入这一侧

`file_download` → 选一个文件 → 预览 → 确认 → 结果。中间三件事各有各的位置：

- **读**（`LocalArticleImporter`）只负责「把作者选中的那个文件变成一份
  `LocalArticleBackup`」：取消就是 `null`（不报失败、也不报成功），拒绝就是
  `LocalArticleFormatException`，异常带着 `issue`——`notABackup`、`editedOrTruncated`、
  `newerVersion`、`unknownAlgorithm`、`malformed`、`tooLarge`、`wordDocument` 各有一句界面话，因为它们的
  **处置**不同（换一个文件 / 重新导出一次 / 升级应用）。`wordDocument` 那句是这一节唯一由
  **内容**触发的拒绝：`looksLikeLocalDocx(bytes)` 看的是包里的 part 名（目录读得动就照中央目录点，
  读不动才退回开头字节的粗判），不是文件名——
  应用现在自己能写出 `.docx`，作者拿刚导出的文件去喂导入是最先会发生的误用，而改扩展名拦不住它。
  非文本的字节 `utf8.decode` 失败也归到 `notABackup`，不再抛成界面读不懂的异常。
  嗅探在目录读不动时只看文件开头 `AppLimits.localLibrarySniffBytes`（8 KiB）——这个数字是**看多少
  别人的文件**的策略，所以进 `AppLimits`；而 ZIP 里那些字段值（版本号、压缩方法、头长度）是格式的
  硬性规定，写在 `lib/core/archive/zip_format.dart` 里由写侧与读侧共用，进 `AppLimits` 反而会把
  「客户端可调」这件假话说出口。它们各自的
  **处置**不同（换一个文件 / 重新导出一次 / 升级应用）。文案侧由
  `local_import_copy_test.dart` 要求「每个理由一句、且句句不同」，不许挤成一句。
- **决定**（`buildLocalArticleImportPlan` + `showLocalLibraryImportSheet`）在写之前把三类数量报出来：
  新增几篇、替换几篇、几篇已经一样。`writesAnything` 为假时**不弹确认框**——两个按钮都做同一件事的
  框是噪声；空备份走另一句「这份备份里没有文章」。
- **写**（`applyLocalArticleImport`）只写计划点名的行，被拒的行列进结果、留在库页上方那条
  `NoWaveNotice` 里，而不是塞进会自己消失的 snackbar；被拒的原因（冲突 / 行已删除 / 存储拒绝）
  只有稳定 code，所以进日志不上屏——屏幕上说的是三件事共同的那句：你写的内容没有被覆盖。

两条边界是刻意的：读之前先查文件大小（`AppLimits.localLibraryImportMaxBytes`，32 MiB），
超了就回答「没有打开它」；系统选择器**不按扩展名过滤**，因为一个平台实现不好的过滤器会给出一张
空列表，而空列表是一句都说不出口的失败——认不出文件是 codec 的活，它认得出还会说清楚。

## 接线

`LocalArticleExporter` 是一个端口（`domain/local_article_export.dart`），实现是
`data/local_library_export.dart` 的 `LocalLibraryExporter`，注入点三处都留了缝：
`temporaryDirectory`、`share`、`clock`。跟 `DiagnosticsFileExporter` 与 `UserDataExporter` 同一个
形状，因此也能用同样的方式测：单测给临时目录 + 记录用的 sharer + 定死的钟，widget 测试用
`test/support/recording_local_exporter.dart`，一个字节都不写。

导入是同一形状的另一半：端口 `LocalArticleImporter`（`domain/local_article_import.dart`，与计划、
预览、落库同一个文件），实现 `data/local_library_import.dart` 的 `LocalLibraryImporter`，三个缝是
`pick`、`size`、`read`——把「读多大」「读什么」分开，才可能在没有磁盘的测试里递一个 33 MiB 的文件。
`docx` 的两个文件都在 domain 层：`local_docx_package.dart` 只管 OPC 容器（它不知道 Word），
`local_docx_document.dart` 只管 Markdown→WordprocessingML 的映射（它不知道字节怎么排）。
这条缝让「包写错了」与「内容映射错了」是两类能分开修的故障；容器那一半的正确性由
`test/unit/local_library/local_docx_test.dart` 里的测试侧读取器逐条回读 CRC 与字段来钉。

widget 测试用 `test/support/recording_local_importer.dart`：它只假充选择器，codec、计划、仓储与
SQLite 都是真的——否则「页面把导入做对了」这种断言可以靠伪造计划蒙过去。两个端口都由
`sourceModules` 里 `local` 那一行注册，因此两种启动形状同时有它们（见 ADR 0009 的补记）。
