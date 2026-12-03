# 0008 本机库导出：整库一个文件，损失必须由文件自己说出来

> 状态：active ｜ 最后核对：2026-12-06 @ e61d3df

本决策：proposed ｜ 日期：2026-12-01 ｜ 相关：
[0002 本地存储按来源命名空间隔离](0002-source-namespaced-local-storage.md)、
[0005 本地写入的原子性与「为什么被拒」的区分](0005-local-write-atomicity-and-conflict-reporting.md)、
[本机文章库的导出](../local-library-export.md)

## 背景

`LocalArticleCodec`（`lib/features/local_library/domain/local_article_codec.dart`）写出来三轮，
`lib/` 里没有任何调用者：备份的编码、Markdown 的头部、纯文本的降级全部只有测试在用。功能是存在的，
只是没接通。同时 `docs/multi-source-program.md` 把「JSON 备份/恢复与 TXT 导入导出」列为 P1-2 的
待办，评估表里还有一行「DOCX 导入/导出｜不存在」。

要接的时候有三个决定不是实现细节：

1. **一次导出是整库还是一篇。** `encodeBackup(List<LocalArticle>, DateTime)` 天生是整库的，
   一篇文章的「备份」是个自相矛盾的产物。
2. **有损转换怎么让作者知道丢了东西。** 界面上写死「TXT 不含标签」是一句承诺，
   codec 才是知道某篇**有没有**标签的那个地方——两者会漂移。
3. **文件怎么交出去。** 本机库的唯一价值是「它就在这台设备上」，所以导出失败不能说反了。

## 决定

- **一个入口，整库，一个文件。** 列表页 AppBar 上一个 `ios_share` 图标 →
  `showLocalLibraryExportSheet()` 问格式（`backup` / `markdown` / `text`）→ 写
  `belog-local-<format>-<本地 YYYYMMDD-HHMMSS>.<ext>` → 把**这一个** `XFile` 交给
  `SharePlus.instance.share`。空库直接回一句话，不弹格式表：写一个空文件再让作者打开看，是把
  「没有内容」伪装成故障。
- **端口在 domain，实现留在 data。** `LocalArticleExporter` 是
  `domain/local_article_export.dart` 里的 `abstract interface class`，
  `data/local_library_export.dart` 的 `LocalLibraryExporter` 实现它；页面接的是端口
  （`LocalLibraryPage({required this.repository, required this.exporter})`），
  路由和两个容器（`registerLocalLibraryModule` / `registerLocalLibraryFromContext`）负责注入。
  理由和 `LocalArticleRepository` 是同一个：本机库必须在登出、离线、`local_only` 容器里可用，
  所以它不能依赖任何 client；顺带让 widget 测试能用一个记录用的假导出器，一个字节都不写。
- **损失从文件里报，不从文案里猜。** `text` 走 `encodeText` 的 `ConversionResult.notes`；整库
  汇总时按 `ConversionNoteCode` **去重**——「两篇都丢了标签」是一件事的两个例证，不是两个问题。
  结果列在搜索框上方的 `NoWaveNotice` 里（不是 snackbar：那份说明描述的文件此刻可能还在分享），
  并把 codec 的英文 `detail` 挡在界面外。
- **失败一律抛回调用方。** 不重试、不静默改写、不在作者背后重命名。库页记日志带原因，
  snackbar 不带原因——文件系统的话里全是路径，而这屏是在手机上读的。
- **只清自己的草稿。** 导出前删除临时目录里前缀、格式名、扩展名三者都对得上的旧文件；
  `nowave-diagnostics-*.txt` 与 `belog-export-*.json` 是别的导出器的，一概不碰。
- **进行中就禁用按钮。** 同秒的两个名字相同，第二次点击会盖掉第一次正在分享的文件。

## 否决的方案

- **导入（含 `decodeBackup` 接回库页）。** `decodeBackup` 撞上一条已有文章时该覆盖、并存还是逐条
  比对，就是冲突 UI 本身，而那块在 0005 里仍未决。所以 `decodeBackup`/`decodeMarkdown`/
  `decodeText` 这轮**继续没有 `lib/` 调用者**——「codec 不再是死代码」只对编码那半边成立，
  这是本轮的上限，不写成「备份恢复已可用」。
- **每篇一个「导出这一篇」。** 会逼出第二处损失提示（编辑器里没有列表上方那块位置），也让
  「备份」这个词在两种范围之间摇摆。列表页一个入口说清「整库」，比两处各说一半好读。
- **一篇一个文件的批量分享。** 多文件分享是对「每个接收方都会取走全部附件」的承诺，而它的失败
  方式是安静地只拿第一篇——正好丢掉作者最不能接受的那部分。合并成一个文件后，Markdown 每篇一段
  由 `---` 开头分隔，`text` 之间空行分隔，读的人一眼能分段。
- **DOCX。** 依赖表里没有 docx 读写包，加一个就违反本轮「不加依赖」的约束；而 codec 文件注释已经
  记了改名不是转换（ADR 0001 的 P2 判断），所以本轮也**不**在格式枚举里放一个会失败的占位项。
- **把导出结果写进 `local_articles` 表或缓存导出文件。** 导出是一次性的交付，作者留存的副本在
  分享面板那头；在库里留一行「已导出」等于宣称知道作者后来把文件放到了哪里。

## 后果

- 编码侧三个方法（`encodeBackup`/`encodeMarkdown`/`encodeText`）有了 `lib/` 调用者，并且被一条
  真路径驱动：`buildLocalLibraryExport` 是纯函数，`LocalLibraryExporter` 只做「写 + 交出去」，
  所以格式形状可以在没有文件系统的单测里钉住，落盘与分享面在同一个单测的注入缝里验。
- `ConversionNoteCode` 现在是**界面可见**的枚举：新加一种损失，必须同时给 `localLibraryExportNote`
  的穷尽 switch 补文案（两个 ARB 都要），否则编译不过——这正是想要的耦合方向。
- 往返测试第一次跑就抓到一个不属于本轮但会被导入继承的坑：`DateTime.==` 只在两边同为 UTC
  或同为本地时才成立，同一瞬间的「本地一个、UTC 一个」判为**不相等**，而 codec 写盘时统一
  `toUtc()`。 fixture 用本地时刻就会让备份往返测试无故变红；真做导入时，「这一行和文件里那一行
  是不是同一份」必须比瞬间（或先把两侧都归一到 UTC），不能直接 `==`。测试里留了注释，
  免得被当成冗余改动「简化」回去。
- 「临时目录」意味着文件不是持久的：有些分享面板只把 URI 交给接收方，接收方读得晚就可能读不到。
  本轮保留**最新一次**导出直到下一次覆盖它，就是为了不把这段窗口缩到 0，同时也写明它不是备份。
- 文档义务跟着来了：`docs/local-library-export.md` 的格式表是这份实现唯一的对外说法，
  「能不能读回来」那一列必须在导入真的存在时改掉；本轮把 P1-2 在
  `docs/multi-source-program.md` 里改成「导出一半已完成」，而不是留着它继续被当成整条待办。

## 补记：备份文件从 v1 到 v2，以及导入策略的答案（2026-12-06）

这一片把本页留下的两个「将来」变成文件形态与一段可测的代码，界面仍欠着。

- **`version` 升到 2，只多了一个字段。** `checksum: "fnv1a32:<8 hex>"`，摘要的输入是文章数组重新
  编码出的紧凑 JSON（与写入用的同一个 `canonicalBackupArticles`），不是美化后的整个文件。选紧凑
  形式而不是「文件自身的字节」，是因为分享面板与接收方会重新折行；选「重新编码」而不是「抄一遍字节」，
  是因为读的一侧只有再编码一次才拿得到可比的东西。`exportedAt` 在摘要之外。
- **为什么不叫签名。** 一个能验它的 app 也能造它。这份校验和回答的只有「文件完整吗、被人动过吗」，
  不回答「是谁写的」，所以字段名与文档都不许把它抬成来源证明；纯 Dart 的 FNV-1a32 因此够用，
  `pubspec.yaml` 不必为它添一个直接依赖。
- **v1 与 v2 的不对称是定的，不是漏的。** v1 文件照读，`checksumState` 报 `absent`——那时没有这个
  字段，把它说成损坏是一句假话；v2 对不上则**整份拒绝**，不「先导入读得懂的行」。
  `absent` 不是失败而是一种必须说出来的保留：导入界面有权继续，但它得把这句话带上。
- **相撞怎么办，这轮答了。** 上一版把「没有导入」写成选择，理由是策略未定；策略现在定了，就落在
  `buildLocalArticleImportPlan` / `applyLocalArticleImport` 这两个纯函数里：按 id 比（标题同不是同一篇），
  只比作者写的字段，落库时新增走 `create`、改动走带 `expectedRevision` 的 `commit`，被拒的行留在报告里
  而不重试。ADR 0005 的写语义因此被复用而不是新造一套——导入不是特权路径，它是一次普通的写。
- **上一版那条 `DateTime.==` 的后果，落地方式是不进比较。** 时间戳与 `revision` 描述的是这台设备上
  这一行的历史，把它们算进「同一份吗」会让每次导入都显示成有改动；真正要比的只有作者写下的字段。
  坑没有被绕过，是被取消了一个前提。
