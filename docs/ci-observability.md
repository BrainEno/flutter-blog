# CI Validation and Observability

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-13 @ 6ea30bfa

## Validation layers

| Workflow/check | Trigger | What it verifies | Failure evidence |
|---|---|---|---|
| Agent contract | Pull request, push to `main`, manual | Required agent docs/templates exist and CI/release workflows retain safety guardrails | Step log and GitHub annotations |
| macOS runner contract | Pull request, push to `main`, manual | `tool/ci/check_macos_runners.py` keeps every macOS job on the approved runner image, bounded by `timeout-minutes`, and able to say that a cancelled job was not a failed one | Step log naming the workflow, the job and the label that broke the contract |
| Environment contract | Pull request, push to `main`, manual | The Flutter asset list does not bundle `.env`; no tracked `.env` is accepted | Explicit diagnostic pointing to Issue #2 |
| Dart format | Pull request, push to `main`, manual | Blocks formatting issues in changed Dart files; separately audits repository-wide formatting drift | `format-audit` artifact and formatter logs |
| Flutter analyze | Pull request, push to `main`, manual | `flutter analyze --fatal-infos` | `flutter-analyze-log` artifact (14 days) |
| Flutter tests | Pull request, push to `main`, manual | `flutter test --coverage` | `flutter-test-evidence` artifact containing test log and LCOV when produced |
| Coverage floor | Pull request, push to `main`, manual | `tool/ci/check_coverage.py` compares LCOV line coverage (generated localizations excluded) with `tool/ci/coverage_threshold.json` | `Line coverage` notice or `Coverage below floor` error annotation, the least-covered files in the job summary, and the same LCOV artifact |
| Dart import graph | Pull request, push to `main`, manual | `tool/ci/check_dart_imports.py` rejects an import cycle and an unused import in `lib/` and `test/` | Step log naming the files in the cycle, or the import no file reads |
| Public module index | Pull request, push to `main`, manual | `tool/ci/check_module_index.py` keeps `docs/module-index.json`, the tables rendered from it and the Dart sources in agreement, and reports a public name in a shared directory that the index never mentions | Step log naming the entry, the file and the symbol that disagree |
| Dart symbol scope | Pull request, push to `main`, manual | `tool/ci/check_dart_symbols.py` rejects a project symbol a file reads but cannot see, across `lib/` and `test/` | Step log naming the file and the symbol that is out of scope |
| Credential-shaped strings | Pull request, push to `main`, manual | `tool/ci/check_no_secrets.py` rejects a string shaped like a Notion integration token or an OAuth client secret anywhere in the tree | Step log naming the file, the line and the shape it found |
| Document anchors | Pull request, push to `main`, manual | `tool/ci/check_doc_anchors.py` compares the issue numbers in the living documents with the state of those issues on GitHub, and reports the lines where the two disagree | Step log listing the lines; a report, not a failure, because the meaning of a number depends on the state of an issue on another site |
| Document freshness | Pull request, push to `main`, manual | `tool/ci/check_doc_freshness.py` compares each `contract` document's checked-at commit with the git history of the files it names, and reports the documents whose code has moved since | Step log naming the document and the files that changed; a report, not a failure, because a document whose code changed may still be right |
| Android release | Pull request, push to `main`, manual | Explicitly debug-signed QA release build, APK permission and alignment checks, isolated signing guard tests, debug build and debug/release cleartext policy | `android-release-evidence` includes build, signing, `apk-asset-audit.log`, `android-debug-check.log` and `gradle-worker-check.log` plus manifest dumps when available |
| CocoaPods integration contract | Pull request, push to `main`, manual | `tool/ci/check_cocoapods_integration.py` keeps a tracked `Podfile` committed together with the integration it implies, and refuses a Pods `#include` with no Podfile behind it | Step log naming the platform directory and the half of the integration that is missing |
| Read-aloud desktop compile | Pull request, push to `main`, manual | macOS and Windows debug native compiles for the read-aloud desktop runners | `read-aloud-<target>-compile-log` artifact (14 days, uploaded only when the compile failed), bounded annotation on failure, cancellation note in the job summary |
| Local scripts and iOS build | Pull request, push to `main`, manual | Shell and PowerShell mock control flow, iOS simulator compile, ad-hoc IPA script run, debug/release network policy | Job log plus a bounded annotation from `tool/ci/annotate_failure.sh`; this workflow uploads no artifact, so build logs are not retained |
| Manual mobile build validation | PR, or manually dispatched | Android QA release build and optionally unsigned iOS compile; it does not publish releases | Platform-specific build artifacts/logs; iOS output is clearly named as unsigned |
| Build personal mobile packages | Relevant PR changes, or manually dispatched on `main` | PR: disposable Android signing key and unreachable API fixture, plus device IPA packaging. Manual: configured public API, iOS AltStore input and/or Android owner-signed or explicitly debug APK | PR fixture logs only; manual artifacts include binaries, SHA-256 and provenance; see [mobile-packages.md](mobile-packages.md) |

## Reproducibility

- Flutter SDK is explicitly pinned to `3.47.8` in `tool/flutter_version.txt`; every workflow must use that value (enforced by `scripts/tests/test_flutter_pin.py`), while local debug scripts warn on drift and release packaging requires the exact version. Java is explicitly pinned to 17. Android builds use Gradle 8.14, AGP 8.11.1, Kotlin 2.2.20, and compile SDK 36. Flutter’s Android dependency validation remains enabled.
- Action references in workflows use full-length commit SHAs with human-readable version comments.
- Pull-request workflows request `contents: read` only. They use `pull_request`, not `pull_request_target`, and have no production credentials.
- CI creates a temporary, non-secret `env.json` fixture with a non-routable URL for compilation. This fixture is not a valid backend configuration and must not be used for online smoke-test claims.
- Diagnostic artifacts are generally retained for 14 days; manually requested personal mobile packages are retained for 30 days, subject to repository/organization limits.

## CI helper scripts

The repository's CI helpers do not run in the Flutter app and do not require Python:

- `tool/ci/check_env_asset_contract.sh` checks for a tracked root `.env` and a literal `.env` entry in `pubspec.yaml`. This is a narrow configuration guard, not a general secret scanner or proof that all assets are safe.
- `tool/ci/validate_agent_contract.sh` checks that the documented agent workflow and existing CI/release guardrails are present. It is a textual guard, not a replacement for branch protection or a full YAML security audit.
- `tool/ci/annotate_failure.sh` selects bounded analyzer/Android failure excerpts for GitHub annotations; full logs remain in the existing artifacts.
- `tool/ci/setup_android_gradle.sh` creates a private, fresh Gradle user home for the main Android CI job and limits it to one worker. This bounds concurrent transformations, does not change developer Gradle settings or other workflows, and can make CI slower.
- `tool/ci/summarize_cancellation.sh` turns a cancelled job into a run-summary note that says the job was cancelled rather than failed, with the two follow-up paths (superseded by a newer commit, or re-run once and file an infrastructure report). It is called from the macOS and Windows jobs under `if: cancelled()`.
- `tool/ci/check_macos_runners.py` (standard-library Python, tested by `tool/ci/test_check_macos_runners.py`) keeps the macOS jobs on a runner that can be scheduled. It refuses `macos-latest` — the alias for the hosted Apple Silicon image, whose pool cancelled queued jobs before their first step ran on 2026-12-07 — and any macOS label that is not on the approved list, and it requires every macOS job to carry both a `timeout-minutes` ceiling and a cancellation summary. The release publish path is the one recorded exception to the timeout, for the reason given above.
- `tool/ci/check_cocoapods_integration.py` (standard-library Python, tested by `tool/ci/test_check_cocoapods_integration.py`) refuses a platform directory that declares CocoaPods without committing it: a tracked `Podfile` has to arrive with its `Podfile.lock` and its `Pods.xcodeproj` workspace reference, and a `Pods/Target Support Files` xcconfig `#include` has to have the Podfile that generates it. `macos/Podfile` was the leftover that made the macOS compile job clone the CocoaPods spec repo on every cold runner and lose, twice, on 2026-12-12; a platform with no Podfile is a platform whose plugins come from Swift Package Manager, which is the shape of the current 3.47.8 macOS template.
- `tool/ci/check_coverage.py` (standard-library Python, tested by `tool/ci/test_check_coverage.py`) merges repeated LCOV records per file, applies the exclusion globs and fails below the configured floor. The coverage floor is **85%** of lines, as `tool/ci/coverage_threshold.json` records it in `minimum_line_coverage`; the generated localizations are excluded from the count. The floor is a ratchet against silent regressions: raise it in a reviewed PR when coverage grows, never lower it to pass an unrelated change.
- `tool/ci/check_no_secrets.py` (standard-library Python, tested by `tool/ci/test_check_no_secrets.py`) rejects a string shaped like a Notion integration token or an OAuth client secret anywhere in the tree. A Notion token can read a whole workspace, and the moment one is written into a file it is in the git history — so the rule is about the *shape*: the prefix plus a long opaque tail. Prose that mentions the prefix is not a finding, and a fixture that wants a fake token uses one that does not look like one. This gate checks the shape only; *where* a token is allowed to live is a design decision, written down in `docs/notion-content-source-assessment.md` and implemented in `lib/core/notion/notion_credential_store.dart` (the platform secure storage).
- `tool/ci/check_android_debug.sh` verifies Gradle reports one worker, stops the previous Gradle daemon and compiles the debug APK with a fresh Gradle heap. It then checks that only debug opts into development cleartext traffic. CI captures output with the non-secret fixture; mocks cover configuration, worker/daemon failures, missing output, failed builds and both policy violations.
- `tool/ci/check_dart_imports.py` (standard-library Python, tested by `tool/ci/test_check_dart_imports.py`) reads the `import` and `export` edges of `lib/` and `test/`, reports an import cycle with the files in it, and reports an import no file reads. `flutter analyze` catches an unused import but says nothing about two files importing each other, which is legal Dart and was the shape of three cycles in this repository (#439). The script is textual, so it reads the source the way a reviewer does rather than the way the analyzer does; it is a guard against the shape, not a replacement for the analyzer's type checks.
- `tool/ci/check_dart_symbols.py` (standard-library Python, tested by `tool/ci/test_check_dart_symbols.py`) reports a name this repository declares that a file reads without being able to see it. Breaking an import cycle means removing an import, and the names that import carried go with it: `notion_csv.dart` read four helpers from `notion_values.dart` by way of `notion_markdown.dart`, and the one edge that connected them was the edge the cycle had to go. The analyzer says "undefined name"; this says which file cannot see it and which name it is looking for, and it reads the source with a scanner rather than a set of regular expressions, so a URL inside a string or an apostrophe inside a comment cannot shift the rest of the file. It only judges names this repository declares, so a Flutter or a package name is never its business, and it is a guard against the shape, not a replacement for the analyzer's type checks.
- `tool/ci/check_module_index.py` (standard-library Python, tested by `tool/ci/test_check_module_index.py`) keeps the public module index true to the code (#444). The index - `docs/module-index.json`, the tables rendered from it and the search entry point in `tool/module_index.py` - answers "does this repository already have that?", and an index that answers wrongly is worse than none: a row pointing at a symbol that no longer exists sends the reader looking and lets them conclude the capability was never built. The gate checks that every entry points at a file that still declares its symbol, that the rendered tables agree with the JSON, and that every public name in the shared directories is claimed by an entry or exempted with a reason. The last rule is the one that does the work: the index was written to stop a page from writing a second copy of something that already existed, and three times the table alone did not stop it. `test/unit/core/module_index_contract_test.dart` says the same things from Dart, so the contract also holds wherever the Flutter tests run.
- `tool/ci/check_doc_anchors.py` (standard-library Python, tested by `tool/ci/test_check_doc_anchors.py`) reads the issue numbers out of the living documents, asks GitHub which of them are closed, and reports the lines where the document and the issue disagree: an issue that is closed but reads as pending work, or an issue that is still open but reads as finished. It found two statements that had gone stale - a document saying a site-relative avatar was "still waiting" on an issue that had been closed for a month, and a roadmap entry calling a share feature pending when the issue behind it had shipped. The output is a report rather than a failure: the state of a number depends on an issue on another site, and a gate that goes red over that is a gate people learn to ignore. `--strict` turns it into a failure, and `--states FILE` reads the states from a file instead of asking GitHub, which is what the self-test does.
- `tool/ci/check_doc_freshness.py` (standard-library Python, tested by `tool/ci/test_check_doc_freshness.py`) reads the commit each `contract` document was last checked at and asks git whether the files that document names have changed since. The date in the header is maintained by hand and can lie - `docs/troubleshooting.md` said 2026-12-03 while the workflow names inside it had been wrong since 2026-12-01 - but the commit can be checked. It reports two things: a header that names a commit this repository does not have (two documents do, so nobody can look at what they were checked against), and a document whose code has moved since it was checked. It is a report rather than a failure: the code may have changed without the claim changing, and failing on every commit that touches a file any document mentions is a gate people turn off. `--strict` turns it into a failure.

CI runs `bash tool/ci/test_ci_scripts.sh` using temporary, non-secret fixtures to exercise both passing and failing cases. These helpers use Bash, Git, grep, sed, and awk on the Linux CI runner; no separate language runtime or third-party package is needed. Run the same command locally on a compatible environment when changing the helpers.

The production release validator (`tool/release/validate_release.py`) and its tests still use Python's standard library. They validate release versions, key types, public IP/URL restrictions and signing configuration, and write a private JSON fixture without exposing secrets. Replacing that security-sensitive parsing without equivalent negative tests could weaken release safeguards; Python is retained for this separate production workflow.

## Cancellation and job ceilings

Three workflows verify a commit that has landed on `main`: `ci.yml`,
`read-aloud-desktop.yml` and `local-scripts.yml`. Each of them cancelled
in-progress runs unconditionally within the ref, so a second merge into `main`
cancelled the run the first merge had just earned: the commit that CI exists to
judge was never judged. A check that cancels its own evidence is not a green or
red signal, it is the absence of one, which is how a healthy merge started
looking like a red `main`.

Those workflows now cancel only `pull_request` runs, where a newer commit really
does supersede an older one:

    concurrency:
      group: <workflow>-${{ github.ref }}
      cancel-in-progress: ${{ github.event_name == 'pull_request' }}

- `push` and `workflow_dispatch` runs on `main` always finish, so a `main` result
  describes that commit even when two merges land back to back. Queued `main`
  runs cost Actions minutes; that is the price of keeping the signal.
- Every job on that path declares `timeout-minutes`, set well above observed
  durations. The ceiling exists to bound a wedged runner, not to trim a slow but
  healthy job.
- A job that builds on a macOS or Windows runner ends with
  `tool/ci/summarize_cancellation.sh` under `if: cancelled()`. GitHub renders a
  cancelled job and a failed one as the same red cross, and the two answers send
  a contributor in opposite directions; the step writes the distinction into the
  run summary. A hard runner loss still bypasses every step, which is why the
  timeout is the backstop rather than the summary step.
- `tool/ci/validate_agent_contract.sh` enforces all three rules for every
  workflow that triggers on `push` to `main`, so a workflow added later inherits
  them instead of rediscovering them.

`release.yml` and the Android job of `dart.yml` keep unbounded publish/compile
jobs on purpose for now: aborting a release that overruns a guessed ceiling is a
worse failure than a slow manual job, and picking that number needs the owner's
data on real release durations. It is a recorded exception, not an oversight.

## The macOS runner pool, and why the label is pinned

On 2026-12-07 two pull-request workflows failed for a reason that had nothing
to do with the diff. `macos-latest` resolves to the hosted **Apple Silicon**
macOS image, and that pool was out of capacity. The jobs were cancelled before
their first step ran: no log, no annotation, no build output. GitHub rendered
them as failures, and the honest reading of a red cross is "the change broke
something".

Two facts made that failure misreadable, and both are now enforced:

**The runner label is a choice, not an alias.** `macos-latest` and
`macos-26-intel` look interchangeable in a diff and are not: the first is the
Apple Silicon image, the second is the Intel one. They also carry the *same*
toolchain — macOS 26.6, Xcode 26.6, the iOS 26 SDK — so moving between them
costs nothing in compiler version. A "latest" label is also a promise about a
moving target: an alias can change hardware under you, and a build that
silently changes hardware is not reproducible. Every macOS job in this
repository now names `macos-26-intel` explicitly, and
`tool/ci/check_macos_runners.py` refuses any other label.

**Host architecture and artifact architecture are different things.** The
runner is where the build happens; the product is what the build produces. The
iOS jobs here produce arm64 *device* binaries, and an Intel host builds those
exactly as well — the target architecture is a property of the build, not of
the machine running it. The same split applies to the desktop job: a debug
compile of the read-aloud runner does not care whether it is compiled on
Intel or on Apple Silicon. What the Apple Silicon pool gave us instead was a
queue that failed to deliver a runner at all.

**A cancellation is not a failure, and the label no longer hides that.** The
macOS jobs now carry `tool/ci/summarize_cancellation.sh` under
`if: cancelled()`, which writes the distinction into the run summary. The
`dart.yml` iOS check, the `mobile-packages.yml` IPA build and the `release.yml`
AltStore publish had no such step and now have one. The one thing a summary
cannot cover is a runner that was never acquired at all — that bypasses every
step, including the summary — which is why the timeout is the backstop.

This was a capacity problem in one runner pool, not a repository-wide failure
of the macOS images: a lightweight macOS job in the same runs succeeded, the
Windows job in the same run succeeded, and the same two workflows later
succeeded on `main`. The migration reduces the chance of a peak-time
cancellation; it is not a claim that the Apple Silicon images are broken.

`tool/ci/check_macos_runners.py` enforces the three rules this section
describes — the approved label, a `timeout-minutes` ceiling, and a
cancellation summary — for every macOS job in `.github/workflows/`, with the
release publish path as the one recorded exception to the timeout.

## The CocoaPods integration that built nothing

On 2026-12-12 the `macos native runner / debug compile` job went red twice in a
row, across two attempts of the same commit, and neither failure had anything to
do with what that commit changed.
One attempt lost the build log to the artifact service
(`Failed to CreateArtifact: Unable to make request: ENOTFOUND`) *after*
`flutter build macos` had succeeded; the other died inside `pod install`:

```
Cloning spec repo `trunk` from `https://cdn.cocoapods.org/`
fatal: repository 'https://cdn.cocoapods.org/' not found
```

Both are network calls, and both were calls this build did not need to make.

**The Podfile, not the plugins, is what makes the call.** Flutter skips pod
work for a macOS build only under one condition — `processPodsIfNeeded` in
`packages/flutter_tools/lib/src/macos/cocoapod_utils.dart`:

```dart
if (xcodeProject.usesSwiftPackageManager &&
    !xcodeProject.podfile.existsSync() &&
    !forceCocoapodsOnly) {
  return;
}
```

Swift Package Manager is on by default in the pinned 3.47.8, and the job's own
log records the tool's verdict on the plugins — "All plugins found for macos
are Swift Packages" — so `usesSwiftPackageManager` is true. The third condition
was not: `macos/Podfile` was tracked. It arrived in `3d6fa5aa` from a template of
an older Flutter, and it had never integrated anything — `macos/Runner.xcworkspace` references only `Runner.xcodeproj`,
`macos/Runner.xcodeproj/project.pbxproj` contains 0 `Pods` references where the
iOS one contains 42, and no `Podfile.lock` was ever committed. So the file's
only effect was to send every cold runner to clone a spec repository that the
build then linked nothing from. The tool had already recommended the opposite
of what it was doing, in the same log: "…but your project still has CocoaPods
integration… Removing CocoaPods integration will improve the project's build
time."

**The current template agrees.** `templates/app/macos.tmpl` in 3.47.8 ships no
`Podfile`, and its `Flutter/Flutter-Debug.xcconfig` and
`Flutter-Release.xcconfig` contain one line each:
`#include "ephemeral/Flutter-Generated.xcconfig"`. Deleting the leftover
`macos/Podfile` and the two `#include? "Pods/Target Support Files/…"` lines
brings the directory back to that shape; `macos/.gitignore` keeps `**/Pods/`
because the template's own still does.

This is not a one-way door: if a plugin that only supports CocoaPods is ever
added, the tool writes a Podfile for it again on its own (`useCocoapods` in
`packages/flutter_tools/lib/src/macos/darwin_dependency_management.dart` is
`swiftPackageCount < totalCount`), and `pod install` becomes a step the build
actually needs. iOS is untouched for the same reason — its integration is committed whole (`ios/Podfile`,
`ios/Podfile.lock`, the `group:Pods/Pods.xcodeproj` workspace reference), so its
`pod install` fetches dependencies it really links.

**Two couplings, both now removed.** `tool/ci/check_cocoapods_integration.py`
refuses a tracked `Podfile` that is not committed with the integration it
implies, and refuses a `Pods/Target Support Files` include with no Podfile to
generate it — a `Podfile` is not a comment, it is what makes a build reach the
network. The upload step in `.github/workflows/read-aloud-desktop.yml` moved
from `if: always()` to `if: failure()`, because nothing downloads that artifact:
it is failure evidence, so on a green compile it was a step that carried no
verdict and could still write one. `continue-on-error: true` is forbidden by
`tool/ci/validate_agent_contract.sh` and would have been the wrong instrument
anyway — it keeps a red cross from ever appearing, including for a real failure.

## Interpreting failures

Previous runs exposed failures tracked by Issues #4 and #5; consult the latest run rather than assuming they still apply. The first workflow run also found legacy formatting drift: 59 Dart files were reported by the repository-wide formatter audit. To avoid turning a small, focused PR into an unrelated 59-file reformat, the blocking format gate checks every Dart file changed by that PR, while the complete repository audit is retained as a diagnostic artifact/warning. A dedicated formatting normalization can later make the whole-repository check blocking.

Analyzer and Android build failures also include a bounded diagnostic excerpt in the check annotations; the full log remains available as an artifact. Failures are signals to investigate, not reasons to weaken the workflow. The separate jobs should still run so the project has independent diagnostics.

For example, [main run 41304337840](https://github.com/BrainEno/flutter-blog/actions/runs/41304337840) failed during debug `JetifyTransform` with `Java heap space` after release/signing succeeded. The CI-only worker limit and fresh Gradle daemon mitigate resource contention without skipping the check or disabling Jetifier; one successful run does not guarantee OOM can never recur. The earlier [PR run 41297353518](https://github.com/BrainEno/flutter-blog/actions/runs/41297353518) failed at the same step but its detailed log was unavailable, so its cause is not established.

Standard CI APKs are debug-signed QA artifacts; the personal-package PR check instead uses a disposable signing key. Neither is an owner-signed release. See [release policy](releasing.md) for the separate signed tag workflow.

No live no-wave login/list query is performed by these jobs: a PR must never use production secrets or production user data. Real-network smoke tests require a dedicated test backend and a separately reviewed, secret-safe design. Android jobs explicitly check APK ZIP/native-library 16 KiB alignment; compilation alone would not establish it, nor does it prove installation or on-device functionality.

## 一条 info 级 lint 与一条文档引用：#471 的两条红（2026-12-13）

同一轮里 CI 报了三型红，都不是产品代码错了，都值得记形状。

**1. `analyze / flutter-analyze` 只报了一个 `info` 就退 1。**

```
info • Use the null-aware marker '?' rather than a null check via an 'if'.
     Try using '?' • lib/…/notion_write_payload.dart:196:9 • use_null_aware_elements
```

`flutter analyze` 在这个仓库里把 info 也当失败——**severity 不是门槛，issue 数是**。所以看到
「只是个 info」时不要争级别，去看树里有没有既有的写法：`notion_client.dart` 早就写着
`'filter': ?filter`，我把 `if (annotations != null) 'annotations': annotations` 换成
`'annotations': ?annotations` 就绿了。**一条 lint 常常是在指一个已经存在的 house 写法**，
而不是在跟你讨论风格。同一处不能照搬的还有 `'link'`：那里的判断是「null 或空」，
null-aware 元素只表达 null，写成它就是在说一件假事。

**2. `docs_contract_test.dart: every file the documents name still exists` 把我的一个例子当成了文件。**

```
Expected: empty
  Actual: ['docs/multi-source-program.md: /uploads/x.png']
```

那条闸扫的是反引号里带扩展名的 token（`.dart`、`.png`、`.yml`… 一整列），而 `resolves()` 是
**按后缀匹配仓库里的路径**——所以裸文件名（`notion_write_blocks.dart`）没问题，一个带前导斜杠的
「运行时站内路径」就成了一句话的文件承诺。修法不是往 `_externalReferences` 里塞一个假路径：那道闸说的
就是**文档不该点名不存在的路径**，而我真正想说的是「以斜杠开头的站内地址」，写清楚就好。
**判别线索**：红里出现的若是 `docs/` 下某文件的某个反引号 token，先问「这句话是在承诺一个文件，
还是在描述一个形状」——后者要改措辞，前者要改代码。

**3. 三条测试红在 `Null check operator used on a null value`，栈停在测试自己的 helper 上。**

```
test/unit/…/notion_write_blocks_test.dart 270:49  main.<fn>.<fn>
```

`bodyOf(child)` 已经做了 `child[child['type']]`，我再 `['image']` 一层，拿到 null 然后 `!`。
**payload 是对的**：同一条测试里 `isClean` 与 `losses` 的断言都过了，只有取形状那行红——
「同一测试的其余断言绿」是「错在读法不是错在写法」的第一个线索。按 `AGENTS.md:71` 的分工，
这属于夹具/断言的 bug，改测试；不要为了它去动产品代码，也不要把 `!` 换成 `?` 让断言变得什么都能过。

---

## Debugging a failure

上一节那三条红的形状（一条 info、一个文档 token、一次双重解包）都在里面：
**先看红落在哪一侧（测试 / 文档 / 产品），再看有没有既有的 house 写法可抄**。

1. Open the failed job and locate the first actionable error, not just the last summary line.
2. Download the corresponding artifact if the job uploaded one.
3. Reproduce locally using the pinned SDK/JDK and the command in the job.
4. Fix the cause in the issue's focused branch; do not relax unrelated checks.
5. After pushing, confirm the new workflow run uses the new head SHA and that the failure is either resolved or explicitly documented as blocked.

For deeper GitHub Actions logs, GitHub supports re-running a failed job with debug logging enabled. Do not enable verbose environment dumps that might expose credentials.

When a Dart test fails with an exception whose code names a subsystem the run was not
using - a `notion.network` failure inside a mocked-client test, for example - the cause was
swallowed before it reached the log. See
[一条「网络失败」的测试红](#一条网络失败的测试红cause-被客户端吃掉了2026-12-13) for the shape
that produced it and the split between what a reader is told and what a debugger is given.

## Owner-side merge enforcement

The repository's `main` branch was reported as unprotected when this foundation PR was prepared. GitHub Actions can report failures, but workflows alone do not prevent a direct push or a merge when branch rules do not require the checks.

After the checks have produced stable results, the repository owner should create a branch ruleset for `main` that:

- Requires changes to arrive through a pull request rather than direct pushes.
- Requires these checks: `agent-contract / guardrails`, `config-contract / no bundled secrets`, `format / changed-Dart-format`, `analyze / flutter-analyze`, `test / flutter-test`, `goldens / structural`, and `android-release / build-and-permission-check`.
- Blocks force pushes and branch deletion.
- Does not permit an administrator/agent shortcut to bypass the selected checks for ordinary changes.

Do not make these checks required while known baseline issues keep them red; resolve the underlying issues first, then enable enforcement. Repository rulesets/branch protection are server-side settings and are not changed by this PR.

GitHub recommends least-privilege workflow permissions and pinning actions to full-length commit SHAs. See [Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use).

## 工作流一览（原 README，#298）

`.github/workflows/ci.yml`（PR / push 到 main 时运行，Flutter 3.47.8 + JDK 17）：

1. **format**：对本次改动的 `.dart` 文件强制 `dart format` 通过
   （全仓库格式审计仅告警，不阻断）。
2. **analyze**：`flutter analyze --fatal-infos`，零告警门禁（`avoid_print`
   已启用，请使用 `AppLogger`）。
3. **test**：`flutter test --coverage --concurrency=1`，随后
   `python3 tool/ci/check_coverage.py` 按 `tool/ci/coverage_threshold.json` 的最低行覆盖率
   门禁（当前为 85%，排除生成的本地化类）；覆盖率增长后再有意上调，不得为通过 PR 而下调。
4. **structural-goldens**：结构级 golden 的门禁（#443）。它**只读**：拿仓库里已有的
   基线严格比对（`--dart-define=GOLDEN_STRICT=true`，缺一份就是失败而不是沉默），并把
   捕获作为产物上传。这个作业只有 `contents: read`——判定基线的东西不该同时有权改写
   基线。录制与写回在另一个工作流里，见下。
5. **android-release**：使用显式 QA debug 签名和不可路由配置构建 Android release APK，
   另编译 debug APK 并检查两者网络策略；不发布、不代表正式签名已验证。

`.github/workflows/update-goldens.yml` 是结构级 golden 的**写回**工作流，手动触发
（`workflow_dispatch`），分三个作业：

- `goldens / record`：录一遍基线，再用严格模式复跑一次确认这次录得可复现，然后把基线
  与捕获作为产物上传。它只有 `contents: read`。
- `goldens / update`：**本仓库唯一持有 `contents: write` 的阶段**。它先确认分支没有在
  录制期间移动过（移动了就硬失败，因为把基线写到没人看过的提交上，比不写更糟），再把
  录到的基线复制到位、提交、推送。推送被拒是错误，不是警告。
- `goldens / verify`：用 `actions: write` 触发一次 `ci.yml`，然后按**新提交**的 SHA
  等那次运行的结果（`tool/ci/check_ci_success.py`）。等的是新提交的那次运行，不是上一
  次——上一次是绿的，说明不了写回去的那次提交是绿的。

这一层为什么分开：往别人的分支上提交是副作用。自动写回意味着贡献者会在自己的分支上
看到一个自己没写、也解释不了的提交；而一次有意的结构改动，本来就该由改动的人在 PR 里
说清楚，而不是让机器替他改证据。

`.github/workflows/local-scripts.yml` 在 Linux/macOS/Windows 上运行本地脚本的
mock 控制流测试，并在 macOS 上编译 iOS debug 模拟器版本、运行默认 ad-hoc IPA
脚本及检查 debug/release 网络策略。`.github/workflows/dart.yml` 的额外 iOS
无签名编译只在手动选择 `include_ios` 时执行。CI 编译/打包不等同于真实模拟器
启动、设备安装、后端或分发签名实测。

单元与 widget 测试覆盖：分页/刷新竞态（BlogBloc）、搜索竞态（BlogSearchBloc）、
点赞并发与回滚、草稿隔离与自动保存、异常映射矩阵、离线行为、API 客户端
envelope/401 刷新重放、会话刷新单飞、contentBlocks 编解码、Markdown 渲染
（结构/样式/原始 HTML 惰性/javascript: 链接不可点）、阅读历史（去重/排序/
按账号隔离/清空/v2→v3 升级）、导出文档形状、分享 URL 构造等。

## `check_ci_tooling.py`：门的门（2026-12-01）

`tool/ci/check_ci_tooling.py` 只管两件事，都是这个 session 里真实踩过的：

- **文档不许引用不存在的脚本**（R1）。范围是 `AGENTS.md`、`docs/ci-observability.md`、
  `docs/architecture.md`、`docs/sqlite-storage.md`、`docs/releasing.md` 与 `docs/adr/*.md`；
  同一行写了「拟/尚未/proposed」的按「计划」放行。`docs/archive/**`、`docs/code-audit.md`
  与两份规划文档（`multi-source-program.md`、`notion-content-source-assessment.md`）**不在范围内**：
  前两者是某天的快照，为了让检查变绿去改记录等于把它毁掉；后者的工作正是点出一个
  未来 PR 该新增哪个脚本。
- **每个 `tool/ci/check_*` 必须自带自测**（R2）：要么有 `tool/ci/test_<名>.py`（CI 用
  `python3 -m unittest discover -s tool/ci -p 'test_check*.py' -v` 跑），要么在
  `tool/ci/test_ci_scripts.sh` 里有 fixture。没人演过的门，和已经坏掉的门，从外部看一模一样。

## 文档的类别：引用什么时候必须成立（2026-12-06）

每份 `docs/` 下的文档现在都有一行机器可读的状态头：

```
> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ 274cdf74
```

**状态**回答「这份文档还算不算数」，**类别**回答「这份文档是干什么的」，而类别决定
它引用的文件路径**必须不必须存在**：

- `contract` —— 描述代码现在的行为，所以它点名的每个文件都得在。
- `draft` —— 描述一个还没落地的方案，但它是照着今天的代码写的，所以路径同样得在。
- `snapshot` —— 记录某一天的情况，路径失效是它的本职，不查。

为什么要有这个区分：引用检查以前只扫 4 份文档，其余 50 多份没人管，于是
`docs/troubleshooting.md` 把读者送去了一个这个仓库从来没有过的 workflow。现在
`test/unit/core/docs_contract_test.dart` 扫所有 `contract` 和 `draft` 文档，
`tool/ci/check_doc_claims.sh` 拒绝没有类别的文档，两边对「哪些是快照」的说法必须一致
（有一条断言专门盯着这件事）。指向仓库之外的路径按文档逐条豁免，每条都写理由；豁免
和文档对不上会失败，所以过期的豁免不会变成看不见的洞。

`docs/README.md` 的索引现在给每份文档标出类别和最后核对日期，读者可以据此决定要不要
读全文 —— 这也是把类别写成机器可读的主要动机。

两条都由 `tool/ci/test_check_ci_tooling.py` 自测（11 例，含「快照目录豁免」这条也被钉住）。
本仓库今天对 R1 是干净的——这条规则的存在是为了让它保持干净，不是为了修旧账。

## `with_build_retry.sh`：构建重试的边界（2026-12-01）

`package:sqlite3` 从 3.6.0 起不再自带 SQLite：每次原生构建时，它的 build hook 会
**下载**预编译的 `libsqlite3.*.dylib/.so`（GitHub Releases → 一个带短期签名的重定向），
且上游只发一次请求、不重试。排队较久的 macOS/Windows runner 因此会拿到

```
Target build_hooks failed: Building native assets failed
Original cause: Unexpected response code: 618 jwt:expired
```

2026-12-01 一天里它红了三次，每次都在几分钟内重跑即绿——同一天同一棵树在 06:54Z 绿、
07:06Z 红，中间只有一个测试文件的格式化 diff。这不是提交性质，是排队性质。

现在的政策写在 `tool/ci/with_build_retry.sh` 里，所有 9 个原生构建步骤都经它执行：

- **只认签名的失败**才重试。签名写围绕 `CouldNotDownloadException` 那张**告示**（banner），
  不是围绕某一种内因：`jwt:expired` / `Unexpected response code: NNN` /
  `CouldNotDownloadException` / `downloads a pre-compiled SQLite library` /
  `This failed ...(at|)tempted to download`。内因是网络当时做了什么——排队的重定向给 618，
  没有域名解析的 runner 给 `SocketException: Failed host lookup: 'github.com'`，中间有代理给
  `HandshakeException`——而这三者说的是同一件事：**同样的工作在好网络上会成功**。编译错误、
  链接错误、权限、断言一律不匹配，第一次就失败并按原样标注（`tool/ci/annotate_failure.sh`
  逻辑不变）。
  2026-12-13 的 run 49069366355 就是旧清单漏掉的那一种：read-aloud 那一支 macOS 构建在下载 SQLite 时
  拿不到 DNS，告示在、签名不在，于是它一次没试就红了。修的是清单，不是那个作业。
- 上限默认 **2 次尝试**，可用 `BELOG_BUILD_ATTEMPTS` 覆盖；重试前 `sleep
  BELOG_BUILD_RETRY_DELAY`（默认 5 秒）。用完仍失败就报错并在日志里点名「先看
  GitHub Releases 是否可用」，而不是静悄悄变绿。
- 日志里**只保留最后一次尝试**（`tee` 在循环内）。否则 annotation 会指到上一次尝试
  的错误行——那种 annotation 比没有 annotation 更坏。
- `tee` 自己失败仍算失败：wrapper 里保留 `statuses=("${PIPESTATUS[@]}")` 双状态检查
  （构建与写日志都要为 0），因为日志就是 annotation 与 artifact 的全部材料。这条原本写在
  ci.yml 的步骤里，现在由 wrapper 承担，而 `tool/mobile/test_workflow_contract.py` 改为
  在被委派时**回头读 wrapper** 确认这件事仍然成立——它没有放松，只是换了地方钉。
- 这是 `tool/ci/test_ci_scripts.sh` 里的 fixture 自测：transient→重试且第二次成功、
  **下载在 DNS 那一步失败→同样重试**（fixture 用的就是 run 49069366355 的原文三行）、
  真实编译错误→只跑一次、成功→只跑一次、持续故障→两次后失败并给出说明、参数非法→
  `Usage`/退出码校验。签名清单每加一条就得有一条钉住它的 fixture，否则它只是一行愿望。

2026-12-12 的 `pod install` 失败**没有**加进签名，因为它不是排队问题：那个 clone 本来
就不该发生。`macos/Podfile` 是一个从未整合任何东西的模板残留（前文〈The CocoaPods integration that built nothing〉），删掉它之后
macOS 构建不再经过 CocoaPods，网络依赖随之消失——移除一个不需要的步骤，比给同一个步骤
加两次机会更接近问题的成因。判别的标准仍然是同一条：**签名只覆盖「同样的工作在好网络上
会成功」的失败**；如果这项工作本身可以不做，那就先把它去掉。

没有采用的两种「更彻底」的做法，理由记在这里以免重复讨论：把 `sqlite3.source` 改成
`system` 会让发布产物改用**系统自带**的 SQLite（换掉的是运行库，不只是 CI），而在
workflow 上加 `continue-on-error: true` 被 `tool/ci/validate_agent_contract.sh` 明令禁止，
也不该禁——它会连带放过真错误。

## 一条「网络失败」的测试红，cause 被客户端吃掉了（2026-12-13）

PR #470 的 `test / flutter-test` 红了四条，每条只有这些：

```
NotionApiException(notion.network, status: null)
package:belog/core/notion/notion_client.dart  NotionClient._sendOnce
```

网络是好的，`MockClient` 也照常在答。真正的原因是**测试自己的夹具**：
`http.Response(jsonEncode({… 含中文 …}), 200)` 的 body 按默认 content-type（不带 charset）走
latin-1 编码，`其他` 两个字符就让它抛 `UnsupportedError` —— 而那是在 `_sendOnce` 的 `try` 里发生的，
它的 `on Object` 把任何东西都翻译成「请检查网络设置」。给读者的句子仍然是对的；给调试的人的不是。

判别线索，下次可以直接用：**失败恰好按「payload 里有没有非 ASCII」切分**。同一个新组里八条测试，
含中文的四条红、纯 ASCII 的四条绿——这种切分不可能是网络。

修法是两边各一半：

- 夹具改成本文件里已有的写法 `http.Response.bytes(utf8.encode(jsonEncode(…)), 200)`。
  同文件那条「回答不是英文」的测试早就钉过这件事（它就是这么写的），红之前我没去读它。
- `_sendOnce` 保留给读者的文案，但把被吃掉的 cause 落到 `AppLogger.debug`：一条无法追到原因的
  失败，不该需要在 CI 里猜二十分钟。边界仍是那条：**读者看到的句子要稳，开发者看到的线索要全**。
  它不进诊断缓冲区（那是给用户的），也不改异常本身。

顺带一条不属于这里但值得记的：`with_build_retry.sh` 那一节讲的也是同一件事的另一半——
**告示的形状**与**原因的形状**不是一回事，两边都不该逼人来猜。
