# 本地启动排障

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-13 @ c34f7f4f

> 从根 README 移出（#298）。配置与脚本用法见 [本地开发](local-development.md)，
> 连通性证据的边界见 [API 连通性证据](api-connectivity-evidence.md)。

- **Flutter 版本不符**：脚本会打印实际版本与固定版本。若 Dart 版本仍满足
  `pubspec.yaml`（当前 `>=3.10.0`），调试会继续，只是与 CI 结果可能有差异。
  需要与 CI 完全一致时执行 `flutter upgrade`（或安装 3.47.8 并放在 PATH 最前），
  也可以设置 `BELOG_STRICT_FLUTTER_VERSION=1` 让漂移直接失败。
- **`flutter upgrade` 报 `upstream branch 'refs/heads/stable' not stored as a
  remote-tracking branch`**：这是 Flutter SDK 自身 Git 克隆缺少上游跟踪，不是
  本项目的问题。先修复 SDK，再升级：

  ```bash
  git -C "<Flutter SDK 目录>" fetch origin stable
  git -C "<Flutter SDK 目录>" branch --set-upstream-to=origin/stable stable
  flutter upgrade
  ```

- **`flutter pub get` 提示 `Downloaded archive ... had wrong content-hash`**：这是 Pub
  镜像返回的归档内容与 `pubspec.lock` 的 SHA-256 不符，不是 Flutter 版本问题。不要改锁文件
  哈希或关闭校验；`debug_android.cmd` 会在明确的哈希不符时向官方 `https://pub.dev`
  重试一次，继续使用 Pub 的锁文件完整性校验，随后以 `flutter run --no-pub` 启动，
  避免再次访问坏镜像。若机器无法访问 `pub.dev`，需要恢复官方源连通性，或换用能返回
  锁定原始归档的可信镜像：`PUB_HOSTED_URL`（包下载镜像）与 `FLUTTER_STORAGE_BASE_URL`
  （Flutter SDK/引擎下载源）都只是开发机上的环境变量，仓库不给它们设默认值。别把
  「CI 也是这样配的」当成前提：仓库里没有任何一个 workflow 设置 `PUB_HOSTED_URL`
  或 `FLUTTER_STORAGE_BASE_URL`，`.github/workflows/ci.yml` 的 7 个作业
  （`agent-contract`、`environment-contract`、`format`、`analyze`、`test`、
  `structural-goldens`、`android-release`）全部直连官方源。也就是说 PR 的红/绿与你本地用哪个镜像无关，
  反过来也一样——不要把自己机器上的 `PUB_HOSTED_URL` 顺手写进 PR 的 workflow，
  那会让「CI 绿」不再等价于「官方源可用」。真正会替你校验「镜像覆盖是否生效」的
  是 `scripts/debug_android.cmd`：它在哈希不符时向官方源重试一次。
- **`flutter pub get` 版本求解失败（`sqlite3` / `hooks` / `record_use` / `meta`）**：
  `sqlite3 >=3.6.0` 经 `hooks` → `record_use` 要求 `meta ^1.19.0`。dev-only 的
  `sqlite3` 下限现在就是 `^3.9.3`，与 `pubspec.lock` 锁定的那一个版本相同——这是 2026-12
  起有意的选择（#397 定下限，#478 把它跟着 dependabot 的补丁号往上挪了一格）。在此之前它被压到 `^3.5.2`，只是为了让更旧的本地 SDK 也能求解，
  代价是换来一个 CI 从来没跑过的组合。上限这条不会挡任何人：`sqlite3` 3.9.2 要求
  `sdk >=3.10.0`，而本仓库的 `environment.sdk` 下限也是 `>=3.10.0`，能构建这个 app 的
  SDK 就能装它。所以遇到求解失败请升级 Flutter/Dart SDK，**不要**把下限改回去。
  另一条不用动的理由：pub 只解析出一个 `sqlite3` 版本，Drift 的运行期与它共用，而
  `sqlite3 >=3.6.0` 的原生库由 build hook（native assets）提供——也就是说这个 dev
  依赖同样影响移动端产物，验证它的不是只有 `flutter test`，还有 Android/iOS 作业。
  若在 CI 里看到 `Target build_hooks failed: Building native assets failed`，先去日志里找
  `Unexpected response code: 618 jwt:expired`，或同一句告示配着
  `Original cause: SocketException: Failed host lookup: 'github.com'`：build hook 是用 runner 的
  GitHub 令牌去 `github.com/simolus3/sqlite3.dart/releases` 取预编译的 `libsqlite3.*.dylib/.so`，
  令牌中途过期、或 runner 那一刻没有域名解析，都会这样失败。原生构建步骤都包在
  `tool/ci/with_build_retry.sh` 里，**这两种写法它都认，会自己重试一次**；只有预算用完还是红，
  才需要人去看一眼 GitHub Releases 是否可用。要改的是签名清单，不是版本、不是超时，
  也不是把作业设成 `continue-on-error`（3.9.1 只是把这条下载失败的报错信息写清楚了，改不了网络本身）。本地若被旧 lock 卡住，跑一次
  `flutter pub get`（不是 `pub upgrade`，锁文件已是真相）。
- **启动后白屏**：现在不会再白屏。首帧要么是可用的 app，要么是一张说清原因的屏，
  三种标题对应三种做法（`docs/startup.md` 有整张表）：
  - **“存储暂时繁忙 · Storage is busy”**：本地数据文件被另一个连接占着（常见于还有一次
    升级没跑完）。屏上有 `重试 · Retry`，等一等按一次就行，**不用改任何配置**。
  - **“API 地址不可用 · API origin unusable”**：`API_BASE_URL` 有值但不是可用的 origin
    （带查询、带 `#`、scheme 不对、没主机名）。改 `env.json` 里的**值**，然后重新构建；
    带路径是可以的。
  - **“无法启动 · Unable to start”**：上面两种之外的一切。原始错误就是全部线索，
    这一支**不**再让你去复制 `env.example.json`——那种建议曾经被套在每一种失败上。
  “没配 `API_BASE_URL`”不在列表里：那是 local-only 启动（ADR 0004），一个能离线读写
  本地文章库的正常 app。VS Code 的默认 `No Wave` 调试配置已带上
  `--dart-define-from-file=env.json`；启动脚本首次会提示/接受 `-ApiBaseUrl` 并自己
  生成 `env.json`。
- **env.json 填对了仍提示 API base URL not configured**：旧提交把
  `String.fromEnvironment('API_BASE_URL')` 写在普通 getter 里，而不是 `const`
  字段；Dart 只在 const 上下文保证读到 `--dart-define`/`--dart-define-from-file`
  的值，Android 上会静默回落成空字符串，于是启动脚本已经打印
  `Public client configuration OK.`，App 却读不到后端。**今天这个回落更安静**：空串在
  门禁那里是 `localOnly` 模式，app 会正常启动、只是没有 no-wave 那一半，所以它不再报错
  而是少功能。挡住它的只有 `test/unit/core/app_secrets_define_test.dart`——这也是那个
  测试值得存在的真正原因。现在
  `AppSecrets` 用 `static const` 字段读取，这两个值只在 const 上下文求值；
  CI 增加了一步用 `--dart-define-from-file=env.json` 运行的
  `test/unit/core/app_secrets_define_test.dart`，防止再次退化成非 const 读取。
  拉取最新代码重新 `flutter run` 即可，不需要改 `env.json` 或启动脚本。
- **登录/点赞时提示“无法连接到网络”**：这条提示有两个来源，先分清再看。
  一是**前置探测**（任何请求发出之前）：**所有构建模式、所有 origin** 都直接用
  `GET /api/v1/health` 探测配置的后端本身（不带 Authorization/Cookie），公网探测
  不参与任何判定——公网探测在机器或模拟器连不上自己的公共端点时会把可达的后端
  判成离线，release/profile 里甚至会让真实请求一次都没发出（#105：私网部署、
  离线演示、公网受限但 API 可达的网络）。`BELOG_DEV_BACKEND_CHECK` 启动脚本仍会
  传，但已不改变行为。探测**只在明确的传输失败**
  （`SocketException`/`ClientException`：拒绝连接、无路由、明文被拦）时判离线；
  **探测超时（`TimeoutException`）不再等于离线**——冷启动的开发服务器、断点暂停或
  慢代理都可能超过 3 秒探测预算却仍能响应真实请求（真实请求的预算长得多），
  所以超时按“无法判定”处理，交给请求自己报错。二是**真实请求的传输错误**，
  说明配置的 origin 连不上。两种情况都会留下证据：登录页底部、登录失败提示条上的
  「查看诊断信息」按钮，以及「我的 → 关于我们」（按钮或长按版本号）都会打开诊断弹窗，
  也可直接访问 `/about?diagnostics=1`。弹窗内可复制、分享，或「导出日志文件」——把应用版本、
  构建、API origin 与最近至多 100 条脱敏记录写成文本文件交给系统分享面板，仅由用户
  主动触发，不自动上传（缓冲最多保留 24 小时，见 `lib/core/utils/diagnostics_file_export.dart`）；探测与请求记录形如
  `probe GET /api/v1/health inconclusive (TimeoutException after 3001ms, budget 3000ms)`
  或 `request POST /api/v1/auth/login unreachable (SocketException)`，debug 控制台里
  也会打印实际探测的 origin。本机先自查 `curl http://localhost:4000/api/v1/health`；
  连不上时重点看后端监听地址：Node/Express 里 `listen(4000, 'localhost')` 在 Windows
  上只绑定 `::1`，而模拟器的 `10.0.2.2` 走 IPv4 回环，可能被直接拒绝——改成监听
  `0.0.0.0`（或 `::`）。不改绑定时，`adb reverse tcp:4000 tcp:4000` 可将模拟器
  `localhost:4000` 转回主机；一键脚本检测到 `localhost` / `127.0.0.1` / `::1`
  配置会自动执行。手动运行 Flutter 时仍需自己执行 reverse，或改用
  `http://10.0.2.2:4000`。
- **先看这一行**：`API_BASE_URL` 是**编译期**注入的（`AppSecrets`），所以「连不上」先要确认
  手上这个包到底指向哪个后端。debug 控制台启动时会打印
  `api origin: http://10.0.2.2:4000 (http, debug build allows cleartext)`；同一个头部
  行也出现在诊断信息里（登录页底部 / 「我的 → 关于我们 → 查看诊断信息」，或
  `/about?diagnostics=1`），装好的包也能直接看到。读法：
  - origin 是 `https://example.invalid` → 这是 CI 编出来的 QA 包（CI 固定用不可达的
    假地址，见发布文档），它永远连不上你的后端，换成本地构建；
  - 结尾是 `(http, release/profile builds block cleartext on Android and iOS)` →
    这个包是 release/profile，系统会直接拦掉明文 HTTP，只能用 debug 构建或让后端走 HTTPS；
  - origin 里是 `localhost`/`127.0.0.1` → 模拟器里那是模拟器自己，见下一条；
  - 改过 `env.json` 后必须**重新构建**，热重启不会重新读取编译期常量。
- **后端没有启动**：App 仍可正常启动，不会崩溃或卡死。首帧会话恢复最多等待
  3 秒；首页在没有缓存时显示本地化网络错误与“重试”，有缓存时先显示缓存并
  标注来源；登录、发布等操作以同样的本地化错误反馈。前置探测（所有构建模式）
  只请求配置后端的 `/api/v1/health`：拒绝连接会立即判离线并提示，
  超时则视为无法判定、放行真实请求（最多 30 秒后按请求自身的结果报错，
  诊断里会留下 `timeout POST /api/v1/auth/login (budget 30000ms)`）。把后端地址改成
  模拟器可访问的 origin（宿主机本地服务用 `http://10.0.2.2:端口`），或在后端启动后
  重试即可；模拟器里也可用 `adb shell "toybox wget -O - http://10.0.2.2:4000/api/v1/health"`
  直接验证连通性。

## 结构级 golden 红了

`structural-goldens` 作业红了，先分清是「基线跟屏幕不一致」还是「基线不见了」。

- **基线跟屏幕不一致**：这次改动确实动了屏幕的结构（多了一个控件、改了一处措辞、
  换了个字号）。报错里给出了逐行的差异，捕获的文件在 `structural-goldens` 产物里
  （`build/reports/structural-goldens/<name>.structure.txt`），可以与仓库里的基线
  并排看。
  - 改动是**有意的**：录一份新的基线并提交，或手动触发
    `.github/workflows/update-goldens.yml`（见下）。
  - 改动**不是**有意的：那是回归，改代码，别改基线。
- **基线不见了**（`there is no structural golden for "…"`）：严格模式把缺一份当成失败，
  而不是当成「还没录过」。用同一个更新工作流重录。
- **在本地重录**：`flutter test --dart-define=GOLDEN_UPDATE=true test/widget/structural_golden_test.dart`，
  然后把 `test/goldens/` 下的变化一起提交。本地没有 Flutter SDK 时，用
  `.github/workflows/update-goldens.yml`：`goldens / record` 录并上传，
  `goldens / update` 写回分支（仓库里唯一持有 `contents: write` 的阶段），
  `goldens / verify` 再按新提交跑一次 `ci.yml` 并等它的结果。
  **不要**去给 `ci.yml` 的 `structural-goldens` 作业加写权限——判定基线的那个东西
  不该有权改写基线。
