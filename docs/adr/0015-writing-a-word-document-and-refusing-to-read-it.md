# 0015 写 Word 文档，但拒绝读它：导出侧自建 OPC 包，导入侧等下一片

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ ee140301

本决策：proposed ｜ 日期：2026-12-06 ｜ 相关：[0008 本机库导出：整库一个文件，损失必须由文件自己说出来](0008-local-library-export-shape-and-loss-reporting.md)、
[0014 跨源复制：副本是本机的一篇普通文章](0014-copying-across-sources-into-the-device-library.md)、[本机库导出](../local-library-export.md)、
[多来源程序评估](../multi-source-program.md)（§四 P4）

## 背景

[多来源程序评估](../multi-source-program.md) §四 的 P4 写着「DOCX 最小集：真解析 OOXML 子集 + 用最小 OOXML writer 导出」，
并把这一片列为「P1 的教训决定它最后做」。现在到了这一片，先要答的不是「怎么解析」，而是两件更前面的事：

1. **写侧要不要引入一个 ZIP 库。** 本机库导出（ADR 0008）现在只发文本：JSON 备份、Markdown、纯文本，
   `LocalExportFile.contents` 是 `String`，落盘走 `writeAsString`。一个 `.docx` 是一个 OPC 包——
   ZIP 容器里装若干 XML part——所以写 DOCX 必须先能写 ZIP。
   仓库里没有直接的 ZIP 依赖：`pubspec.lock` 里有 `archive 4.5.2`，但它是**传递依赖**
   （被 `nextcloud` 与 `file_picker` 拖进来的），`pubspec.yaml` 没有声明它。
2. **读侧要不要接着假装看不见。** `data/local_library_import.dart` 的读通道是一条
   `(XFile) → Future<Uint8List>` 的注入式缝，`utf8.decode` 之后交给 `LocalArticleCodec.decodeBackup`。
   今天选中 `.docx` 的结果是：要么解不出 UTF-8 报「不是备份」，要么更糟——凑巧解出半个东西。**而这台设备现在
   能自己产出 `.docx` 了**：导出 sheet 里点一次就有了。作者拿自己刚导出的文件去喂导入，是本片之后最先会发生的误用。

还有一条压着整片的约束：ADR 0007 说本机库**存 Markdown 与图片文件、元数据进 SQLite**，本机存储是唯一真源。
DOCX 是**给别的软件看的形状**，不是另一种存储；它不能变成第二个真源，也不能反过来让读侧把 Word 的
XML 当成可以信任的输入。

## 决定

**本片交付「写」，并对「读」给出诚实的拒绝；两边都不新增依赖。**

1. **`LocalExportFile.contents` 从 `String` 改成 `Uint8List`，真源仍是本机库。**
   加一个 `text` getter 给文本形状用（`backup` / `markdown` / `text`），落盘改用 `writeAsBytes`。
   改类型而不是加一个 `byteContents` 字段，是因为四个形状共用同一条 `LocalExporter` 契约；
   类型变了，编译器就把每一个读 `contents` 的地方指出来：生产侧一处（`writeAsBytes`），
   测试与夹具四处（导出单测、导入单测、`recording_local_exporter`、库页 widget 测试）。

2. **OPC 包在本仓库里手写，而不是把 `archive` 声明成直接依赖。**（`domain/local_docx_package.dart`，281 行，其中大半是「为什么这样写」的注释）
   三条理由，按分量排：
   - 写 ZIP 的必需部分只有本地文件头、中央目录、EOCD、CRC-32、MS-DOS 时间戳，而压缩来自
     `dart:io` 的 `ZLibCodec(raw: true)`——**不声明 `archive` 就不需要它**；
   - 声明一个直接依赖等于把它从「别人拖进来的」升级为「本仓库承诺的」，`pubspec.lock` 一动，
     5 处 `flutter pub get` 的 CI 作业与所有平台插件都可能受影响；
   - 包的条目在写出第一个字节之前就已全部已知（我们只打包自己生成的 XML），
     所以不需要流式写入、不需要 ZIP64、不需要 data descriptor。
   格式自己的数字（版本号、压缩方法、头长度）与「可调的策略」是两类东西：前者住在 writer 里的
   `_ZipField`，后者（读多少陌生文件）进 `AppLimits.localLibrarySniffBytes`——把 ZIP 的字段值
   写进 `AppLimits` 会说出一句假话，好像客户端可以调它。
   代价：正确性归本仓库负责。因此 `test/unit/local_library/local_docx_test.dart` 里带一个**测试侧的包读取器**，
   按中央目录逐条回读：校验 CRC、比对本地头与目录字段、把 deflated 的流真的 inflate 回来。
   它只认本片 writer 会发出的那几种形态，不做通用归档读取器——通用归档读取器的位置在下一片的
   `notion_zip.dart` 泛化里（见否决的方案 3）。

3. **写出的 OOXML 只覆盖 Markdown 已有的一切，且被命名的样式都在 `styles.xml` 里定义。**
   `domain/local_docx_document.dart` 用 `notion_markdown.dart:293` **同一套语法**解析
   （`md.ExtensionSet.gitHubFlavored` + `encodeHtml: false`）：标题 → `Heading1..6`（带 `w:outlineLvl`，
   这样 Word 的导航窗格能看到结构）、列表 → `numbering.xml` 的两条 multilevel abstract numbering
   （九级各有各的 `w:lvlText`：十进制是 `%1.`…`%9.`，项目符号按 Word 自己的三级循环
   （`Symbol` 的 U+F0B7、`Courier New` 的 `o`、`Wingdings` 的 U+F0A7）并写明字体，
   `w:ilvl` 承载嵌套）、引用块 → `Quote`（左边框）、代码块 → `CodeBlock`（Consolas + 灰底）、
   分隔线 → 下边框段落、表格 → 真 `w:tbl`（`TableGrid`，表头行加粗并 `tblHeader` 重复）、链接 → `word/_rels/document.xml.rels` 里的
   `TargetMode="External"` 关系（同一 target 复用同一个 `rId`）+ `Hyperlink` 字符样式。
   **样式必须定义**：一个没有定义的 `w:pStyle` 在非 Word 的阅读器里会掉回正文形状，
   那是「导出成功但内容是错的」一类最难发现的失败。

4. **支持子集写进文档，并且损失照 ADR 0008 的形状报。**
   三类损失，每类一条（**按类别汇总，不按篇**——20 篇丢图是一条说明，不是 20 条）：
   - `mediaDropped`：图片引用指向另一台服务器，**本片不取图**（服务端图片代理是另一件事，另立编号）；
   - `formatFlattened`：Word 没有对应形状的结构（任务清单勾选框、`#` 站内锚点），写成纯文本；
   - `metadataDropped`：`folder` 无处存放，`tags` 只能作为一行文字保留。
   这些说明在写盘/分享**之前**呈现给作者（复用导出 sheet 已有的 `ConversionNote` 列表），
   与复制功能里「先说损失再落库」是同一条规矩。

5. **读侧拒绝，理由是内容而不是文件名。**
   `looksLikeLocalDocx(bytes)` 问的是一个**名字**问题，所以 12-12 起它先走中央目录：条目里真有
   `word/document.xml` 或 `[Content_Types].xml` 才算 Word 文件。目录读不动（截断、ZIP64、分片）才退回
   旧的那条粗判——ZIP 签名 + 开头若干字节里出现这两个名字。退回粗判是为了不把一个真的 Word 文件说成
   「不是」：粗判可能宽，但它宽的只在这一种情形，而认错文件的代价是作者拿一个读不回来的容器去撞文本解码器。
   命中就抛 `LocalArticleFormatIssue.wordDocument`，界面给出「这是 Word 文件，导入暂不支持，下一片会做」。
   按内容判定有两处必要：作者改了扩展名也拦不住（真实事故面），而一个非 DOCX 的 ZIP
   （比如误选的 Notion 导出包）仍然走到它自己的 `notABackup` 消息。同时 `utf8.decode` 失败也被归到
   `notABackup`——之前那条路径会把异常抛成 UI 层的未知错误。

6. **DOCX 的范围是一库一文件**，与 `backup` / `markdown` 相同（ADR 0008 的形状约定）：一篇文章一个 `.docx`
   会让导出变成打包任务，而打包不是本片要解决的问题。

## 否决的方案

1. **把 `archive` 声明成直接依赖。** 少写约 240 行，换来 `pubspec.yaml`/`pubspec.lock` 变更与一次全 CI 影响面；
   而本片真正需要的只有「把已知字节放进容器」这一步，`dart:io` 已经覆盖。
   （12-12 补充：读侧后来确实需要遍历不可信归档，而它同样没有声明依赖——`dart:io` 的 `ZLibDecoder`
   搬到了 `lib/core/archive/zip_archive.dart`，方案 1 担心的那笔 `pubspec.yaml` 影响面始终没有发生。）
2. **把 `.docx` 当成「改了名的 JSON」。** 即沿用 `contents: String` 假装能存二进制。
   这条在评审里就该死：Base64 后的容器不能直接被 Word 打开，等于交付一个坏文件。
3. **读侧一次做完：把 `notion_zip.dart` 泛化成通用归档读取器 + WordprocessingML 解析。**
   `notion_zip.dart` 现在带着 Notion 的策略（条目上限、路径校验、大小闸门）。把它从那个策略里剥出来
   是一次独立的重构，混进本片会让「写侧正确性」与「不可信输入的防护」两件事同时改；
   按 P1 的教训，前者可以自证（自己写的字节自己回读），后者不能。
   （12-12 补充：被否决的是「一次做完」，不是泛化本身。泛化已单独落地在 `lib/core/archive/`，
   而 WordprocessingML 仍然不解析——被推迟的那一半还欠着一个子集定义，见 §六。）
4. **导入侧尽力解析（抽 `<w:t>` 拼成文本）。** 看起来能用，实际是静默改写：样式、列表、表格、
   链接全丢，而作者以为拿到了副本。**没有子集定义与损失清单就不许读**——这条是本片的红线。
5. **给每篇文章单独报一条损失说明。** ADR 0008 报的是「这次转换的形状」，按类别汇总才读得完。

## 后果

- **正面**：作者现在能把整库交给只用 Word 的人，且知道会丢什么；导出契约统一成字节，
  未来加 `.odt`/`.epub` 不再需要新通道；`.docx` 的识别有了明确的用户语言。
- **规模**：这一片 `+1869/−37`，其中 `lib` 1105 行（writer 281 + 映射 768 + 接线 56）、
  `test` 700 行（新的 `local_docx_test.dart` 628 行）。
- **负面**：
  - ZIP 正确性由本仓库负责（缓解：测试侧回读器逐条校验 CRC 与字段）；
  - 写出的包只保证「Word 与 LibreOffice 认这套最小子集」，**没有在真实 Word 里验证过**——
    本仓库无桌面 Word 环境，这条按 §五 标 **未验证**，不冒充做过；
  - 图片仍是引用（不取图）；导出包不能重新导入，直到下一片；
  - `LocalExportFile.contents` 类型变更波及所有导出形状与 2 个测试。
- **补记（2026-12-06）：包的「结构契约」有了守卫。** 一个 `.docx` 会以两种互不相干的方式坏掉：
  容器不是合法 ZIP（由 `test/unit/local_library/local_docx_test.dart` 那个独立回读器看着），
  以及**部件之间互相找不到**——某个部件没有内容类型、正文里的 `r:id` 没人声明、根关系不指向文档。
  后者原本无人看守：`[Content_Types].xml` 与 `word/_rels/document.xml.rels` 要同时改，而图片那一片
  （本 ADR 否决的方案「现在取图」将来真要做的第一件事就是加部件）一定会漏掉其中一处，
  产出一个打不开的文件与一个全绿的 CI。现在 `test/support/opc_contract.dart` 是那六条判定，
  `test/unit/local_library/local_docx_opc_test.dart` 既审本应用写出的形状，也逐条喂进故意写坏的包
  让每条规则响一次。规则是对着**别人的包**定的：一个 Word 自己存下的包（包内部件 docProps/app.xml 自称
  Microsoft Macintosh Word）与 14 个 pandoc 包全部判定干净，
  且其中两次误报（`..` 要能弹出部件所在目录；`TargetMode="External"` 的 Target 可以是相对路径）
  被写成了断言留在测试里——这一片没有发现现有写出器的缺陷，它买的是下一个人不引入缺陷。
- **对 ADR 0007/0008 的影响**：本机存储仍是真源；ADR 0008 的损失代码表新增 `mediaDropped`，
  形状不变（`ConversionNote(code, detail)`）。
- **编号说明**：本片占 0015。Word 读侧（下一片）与图片代理各自另立编号，从 0016 起按到达顺序取；
  本片不预占尚未决定的编号。

## 状态说明

`proposed`：代码与测试已落地，等 owner 认两处判断——

1. 「写但不读」的分期（决定 5 与否决的方案 3、4）。若 owner 要一次做完，下一片的读侧就并进来，
   但「先定义子集再解析」的顺序不变。
2. 不引入 `archive` 的取舍（决定 2 与否决的方案 1）。
