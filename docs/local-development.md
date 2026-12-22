# 本地开发

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-01 @ ba13882

> 从根 README 移出（#298）。根 README 只保留「快速开始」；常见启动阻塞见
> [本地启动排障](troubleshooting.md)。

本项目固定使用 **Flutter 3.47.8**（版本写在 `tool/flutter_version.txt`，CI 与
发布构建严格校验）。本地调试脚本只要求本机 SDK 的 Dart 版本满足 `pubspec.yaml`：
版本不一致时打印警告后继续启动，版本过低则给出升级步骤。需要精确匹配时可设置
`BELOG_STRICT_FLUTTER_VERSION=1`（PowerShell 也可加 `-StrictFlutterVersion`）；
iOS IPA 打包脚本始终要求精确版本。
Android 需要 Android Studio、Android SDK 的 emulator/platform-tools、已创建的
AVD 和 JDK 17（支持 17–20）。iOS 需要 macOS、完整 Xcode、iOS Simulator runtime、
CocoaPods 以及 Xcode 命令行工具。脚本只检查并使用现有工具，不安装 SDK、修改 AVD、
关闭模拟器或清除数据。

## 初始配置（每台机器一次）

从仓库根目录复制 `env.example.json` 为 `env.json`（Windows 用
`copy env.example.json env.json`，macOS 用 `cp env.example.json env.json`），
将 `API_BASE_URL` 改成 **设备/模拟器可访问的真实 no-wave API origin**。
`WEB_BASE_URL` 是可选的 no-wave Web origin，未使用时保持空字符串，分享入口
会隐藏，站点相对的正文图片、链接和头像（`/avatars/...`）也无法加载或打开；
它与 API origin 不能互相推导。
地址不要附加 `/api/v1`、路径、查询或
凭据，客户端会添加 `/api/v1`。模板的 `example.com` 是占位符，不可直接使用。

`API_ORIGINS` 是可选的**运行时切换白名单**（ADR 0012）：逗号分隔的 origin 列表，
只填发布方审核过的地址。留空表示这个构建只连 `API_BASE_URL` 一个后端，也不显示
切换入口；填了多个 origin 时，应用内的切换只会在这份列表里选，不会接受自由输入
（[多来源程序 §三 B.8](multi-source-program.md)）。列表里必须包含 `API_BASE_URL`：
连自己默认后端都做不到的构建是配置错误，不是模式。

只想跑**纯离线**（本地文章库，不连任何后端）就把这一步整个跳过：运行
`./scripts/debug_ios.sh --local-only`、`.\scripts\debug_android.cmd -LocalOnly`，
或直接 `flutter run --debug` 不带 `--dart-define-from-file`，`API_BASE_URL` 编译期就是空，
启动进 `localOnly` 模式（ADR 0004）——没有网络客户端、没有会话、没有 no-wave 路由，
本地库照常读写。`scripts/validate_config.py` 与 IPA 打包脚本仍然要求一个非空 origin。

首次运行 Android 或 iOS 调试脚本时不必手工复制：`scripts\debug_android.ps1`（及
`debug_android.cmd`）和 `scripts/debug_ios.sh` 发现默认 `env.json` 不存在时，会在交互终端里
提示输入 `API_BASE_URL` 或直接回车以离线 `local-only` 模式启动；Android 脚本也可直接传入
`-ApiBaseUrl http://10.0.2.2:端口` 或 `-LocalOnly`，或设置 `BELOG_NO_PROMPT=1` 让脚本改为只打印
创建命令而不提问。脚本只写入公开字段，不会猜测或验证你的后端地址。

`env.json` 和根目录下的 `env.*.json` 被 Git 忽略；传给 Flutter 的所有定义会
编译进应用，**不要放密码、API key、token、证书或其他秘密**，即使文件已忽略。
脚本只接受上述三个公开配置字段，不会输出文件内容。也可以用 `--config`/
`-Config` 指向其他本地 JSON（相对路径从仓库根目录解析）。

## Windows：一键启动 Android 调试

在仓库目录双击 `scripts\debug_android.cmd`，或者在 PowerShell/命令提示符运行：

```powershell
.\scripts\debug_android.cmd
.\scripts\debug_android.cmd -LocalOnly
.\scripts\debug_android.cmd -ApiBaseUrl http://10.0.2.2:3000
.\scripts\debug_android.cmd -Avd Pixel_8_API_35 -Config env.android.json -BootTimeoutSeconds 600
.\scripts\debug_android.cmd -ListAvds
```

首次运行且没有 `env.json` 时，脚本会提示输入 API origin 并生成该文件（直接回车可进入
离线 `local-only` 模式，HTTPS 也可直接传 `-ApiBaseUrl`）；已有的 `env.json` 不会被参数覆盖，
需要换地址请直接编辑文件或用 `-Config` 指向另一份。生成的 JSON 不带 BOM，只含公开字段。

脚本会先执行 `adb start-server` 启动 ADB 服务，然后优先复用已运行的模拟器；指定 `-Avd`
时只使用该 AVD，未指定且存在多个本地 AVD 时在交互终端中提供 `↑`/`↓` + `空格` + `Enter`
选择器（非交互环境默认按名称排序选择第一个可用 AVD）。它等待 `adb` 报告开机完成，执行
`flutter pub get` 并以指定模拟器启动 `flutter run --debug --no-pub`。如果检测到
Pub 镜像归档哈希与 lockfile 不符，会仅重试一次官方 `pub.dev`；失败时提示而不
自动安装、删除或杀掉任何模拟器。若没有 AVD，请先在 Android Studio 的
Device Manager 创建；如找不到 SDK，设置 `ANDROID_SDK_ROOT` 或将 emulator 和
platform-tools 加入 PATH。可用 `.\scripts\debug_android.cmd -ListAvds` 或
`emulator -list-avds` 查看 AVD 名称。

Android 模拟器中的 `localhost` 是模拟器自身，访问宿主机本地 API 通常使用
`http://10.0.2.2:端口`。一键脚本也支持已有配置使用 `localhost`、`127.0.0.1`
或 `::1`：开机后会自动执行 `adb reverse tcp:端口 tcp:端口`，把模拟器回环端口
转发到主机；手动运行 `flutter run` 时则需自行设置转发或改用 `10.0.2.2`。映射
保留到设备断开或手动移除；例如 `adb -s emulator-5554 reverse --remove tcp:4000`。
真机或其他模拟器必须使用它们能访问的地址。后端须自行启动，脚本不会启动或验证生产服务。

## macOS：iOS 真机 / 模拟器交互调试与 IPA

在 Terminal 中运行：

```bash
./scripts/debug_ios.sh
./scripts/debug_ios.sh --local-only
./scripts/debug_ios.sh --list-devices
./scripts/debug_ios.sh --device '<device ID or simulator UDID>' --config env.ios.json --boot-timeout 600
```

脚本会自动检测当前已连接的 **iOS 真机**（通过 `flutter devices --machine`）与可用的
**iOS Simulator**（通过 `xcrun simctl list devices available -j`），在交互终端中弹出设备
选择菜单：使用 `↑`/`↓` 移动、`空格` 选中、`Enter` 确认（`Esc` 或 `q` 取消）。若选中
真机，直接对该设备运行 `flutter run --debug`；若选中未启动的模拟器，自动开机并等待就绪后
运行，不会擦除或关闭模拟器。Mac 上的 iOS 模拟器访问宿主机本地后端通常用
`http://localhost:端口`。

打包本地 IPA：

```bash
./scripts/build_ios_ipa.sh --config env.release.json
# 可选：仅在本机已配置团队、证书与 provisioning 时使用真实 Xcode 导出设置
./scripts/build_ios_ipa.sh --mode signed --export-options /path/to/ExportOptions.plist --config env.release.json
```

默认生成 **ad-hoc 签名的 AltStore IPA**，位于 `build/ios/local-ipa/`，保留旧
产物、不覆盖；必须由 AltStore 用用户自己的 Apple ID 重新签名，**不是**
App Store/TestFlight 分发包。`signed` 模式调用 Xcode/Flutter 导出并要求本机
提供正确 Team、证书、provisioning 和 ExportOptions，不会创建或上传凭据。
两种模式均构建 release，要求 API（若配置 Web 也包括 Web）使用有效 HTTPS；
自签名证书还须被设备信任。仅结构/本地签名检查不代表已在真机安装或验证
分发资质，发布策略详见 [docs/releasing.md](releasing.md)。

## 调试网络与手动命令

Android `debug` 和 iOS `Debug` **仅开发构建**允许明文 HTTP（包括非本地地址）；
profile/release 不放宽平台安全策略。HTTP 会明文传输密码和会话，请仅在受信任
的隔离开发环境使用测试账号，生产及 IPA 使用 HTTPS。前置探测在所有构建模式
都请求配置后端的 `/api/v1/health`（无凭据），使没有公网的本地后端、私网部署和
离线演示环境仍可使用；HTTP 错误响应表示服务器可达，具体错误由真实 API 请求
报告。每次检查多一次短请求，不做任何公网探测；`BELOG_DEV_BACKEND_CHECK`
仍可传入但已无作用。

```bash
flutter pub get
flutter gen-l10n
flutter run --debug --dart-define-from-file=env.json --dart-define=BELOG_DEV_BACKEND_CHECK=true
flutter analyze --fatal-infos
flutter test
dart format lib test
```

如 Android JDK 冲突，可用 `flutter config --jdk-dir=<JDK_DIRECTORY>` 指向 JDK 17。
应用图标仍由 `flutter_launcher_icons` 管理（`dart run flutter_launcher_icons`）。
脚本控制流测试使用模拟工具：`python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v`；
Windows PowerShell mock 测试为 `powershell -File scripts/tests/test_android.ps1`。
它们不等同于真实模拟器、后端、IPA 安装或签名验收。代码审查的修复与剩余
风险见 [docs/code-audit.md](code-audit.md)。

## 依赖升级

`pubspec.lock` 已入库，但 CI 与所有脚本只跑 `flutter pub get`（没有
`--enforce-lockfile`），所以改约束不会被锁死，也不会自动升级。升级目标包前先确认
它与固定的 Flutter 3.47.8 兼容：

```bash
flutter pub outdated                 # 需要能访问 pub.dev
flutter pub upgrade --major-versions # 或逐个改 pubspec.yaml
flutter pub get
```

`drift`（当前精确锁定，见 `docs/sqlite-storage.md`）和 `sqlite3` 的约束都有原因：后者
的下限是 `^3.9.3`（#478 起；#397 定的那一版是 `^3.9.2`），与 CI 锁定的那一版相同。之前它压到 `^3.5.2` 去迁就更旧的
本地 SDK，理由与影响面见 `pubspec.yaml` 注释与 [本地启动排障](troubleshooting.md)——
要支持更旧的 SDK 请升 SDK，别把下限降回去。`flutter_lints` 没有这类限制：2026-11 已升到 6
（`lints` 6.1），新规则 `use_null_aware_elements`（`if (x != null) x` 写成 `?x`）与
`unnecessary_underscores`（`__` 写成 `_`）已在全仓库修完。`go_router` 同月从 14 升到 18：
路径从 15 起区分大小写（应用内路径都是小写常量，深链统一改写成 `/view/<slug>`，
所以没有可达的变化）；17 起 shell 路由默认把标签内的跳转也通知根 observer，
`lib/router/app_router.dart` 显式设 `notifyRootObserver: false`，保持升级前
「根 observer 只看根 navigator」的行为（`test/widget/router_test.dart` 守护）。大版本升级后至少跑
`flutter analyze --fatal-infos`、`flutter test` 与
`python3 -m unittest discover -s scripts/tests`，再交给 CI 判定。
