# Current State

**Round 18 is shipped: PR #406 merged into `main` at 12/12 green** (merge commit `c16b8a6`, 2026-12-01T17:55Z). The branch `arena/0681b41a-flutter-blog` is hard-reset to `origin/main` and clean (only untracked `audit/`). No open PR of mine; nothing pending on CI for me.

Round 18 delivered, on top of #405: the source row inside the **editor** (`_LocalEditorView.sourceStatus`, rendered right after `_SaveStatus`), the `sources …` line in the **diagnostics report** (`buildDiagnosticsHeader(contentSources:)` fed by `about_page._contentSourcesLine()` reading the container behind an `isRegistered` guard), `localNew` now passing `sourceStatus()` (it had been forgotten — a defaulted thunk on a dishonest-by-default value), and the **totality fix** in `app_router.dart` (`isRegistered ? ContentSourceStatus.of(…) : ContentSourceStatus.deviceOnly`). New: `test/widget/local_library_source_row_test.dart` (5 cases) + appended assertions in the two round-17 unit files. Docs: program doc §五 P1-3 paragraph and ADR 0009 后果 bullet both record the three-route rule and why the thunk must not throw. No new ARB keys, so no copy-parity surface this round.

If a next round is asked for, the still-open list in `docs/multi-source-program.md` §五 is the source of truth: P1-3's "switching sources must not lose in-progress edits" case (needs a switchable second source → really P2-adjacent), P0-1's signature half, P0-4's opaque `WriteScope`.

# Task

_What the user asked for, in their terms. Preserve active acceptance criteria and consequential scope decisions. Remove obsolete narrative when necessary, but do not lose requirements that still affect the work._

Round-by-round autonomous improvement of `flutter-blog` (Belog): pick a concrete, defensible slice, ship production code + tests + docs + ADR, verify everything runnable locally, push, open a PR, and **get CI green**; be explicit in the PR body about what was *not* verified.

Round 17 was user-named (P1-3 source line on the Local library). Round 18's instruction was terse — **"开pr并让CI通过"** — so the deliverable was a PR that reaches 12/12 green, and every CI red counted as my bug to fix, not to explain away. That is now done.

`docs/multi-source-program.md` §五 still binds the shape of any further round: no `if (isNotion)` in UI (ADR-0003), no faking Notion/OAuth/Drive results, no secrets in code/`env.json`/`--dart-define`/CI logs, no weakened assertions, every "not verified" cell stays marked unverified. Google Drive + Notion connectors are enabled in this chat but nothing in the app has a Notion/Drive runtime (P2, out of scope), so no faked integration may be added to make a feature look finished.

# User Constraints & Corrections

_Explicit standing instructions and corrections the user stated about how the work should be done, including anything the user rejected. Only what the user explicitly directed — never infer. Never drop an entry unless the user reversed it or it applied only to a task that has finished._

- Round 12 scope (user): **C + D**; the optional **A** ("repair legacy files whose `user_version` sits below the ladder") stays rejected, recorded as a vetoed alternative in ADR 0007.
- Round 13 scope (user, from offered options): **F — export via `LocalArticleCodec`**; E and H were offered and **not** chosen — do not fold them in uninvited.
- No new dependencies; work inside existing repo conventions (ARB copy rule, `AppDurations` for waits, design tokens, ADR discipline, `audit/` for PR drafts which must not be committed — commit with `git add -A -- ':!audit'`).
- Self-correction still binding: I once told the user "没有文件选择器依赖" as the reason import is out of scope — false (`file_selector ^1.1.0` is a direct dep). Import is out of scope because the user picked the narrower option; never restate the dependency excuse.
- Style the user has accepted by now: PR bodies/comments in Chinese with English tech terms, honest "未验证" sections, no greenwashing of untested surfaces.

# Actions Taken

_Terse ordered log of executed actions: tool, target, and one-line outcome. These actions already ran and their effects persist. Keep enough identity that no action is repeated by mistake._

Rounds 11 (`43a07d5`), 12 (`af1be75`), 13 (#399 → `a3050f3`), #400 → `4fe24af`, round-14 source layer (`6fa6c12`+`10b2808`), #402 → `f22f585`, round 15 (#403 → `a7b06d7`), round 16 (#404 → `7318307`), round 17 (#405 → `012208d`), **round 18 (#406 → `c16b8a6`, 12/12)** are all merged — do not re-implement or re-verify any of them.

Round 18 sequence, for the record of what the fixes were:
1. Pushed the editor+report slice → CI: `analyze` red (2 errors) + `format` red.
2. Read annotations via `gh api …/commits/$(git rev-parse HEAD)/check-runs` + per-run `/annotations`; found my helper inserted inside `_apiOriginLine` (one brace) and `sourceStatus` on the wrong class of the editor (page vs view split). Patched both with a Python script that relocates the misplaced block to class scope.
3. Applied CI's posted `git apply` format diff verbatim (twice more on later pushes: `test/unit/core/content_source_registry_test.dart`, `lib/router/local_library_routes.dart`, `lib/router/app_router.dart`).
4. While reading the annotations noticed `localLibraryRoutes` gave `sourceStatus()` to the list and `localArticlePattern` but **not** `localNew` → fixed, plus new `test/widget/local_library_source_row_test.dart`.
5. That fix broke an existing test (`local_library_pages_test.dart` "expired session does not eject the editor") because `app_router`'s thunk called `serviceLocator<ContentSourceRegistry>()` unguarded with only `LocalArticleRepository` registered → made the thunk total (`isRegistered ? of(…) : deviceOnly`), added a widget case pinning exactly that state, updated `localLibraryRoutes` docs + program doc + ADR 0009.
6. `android-release` failed once on `Target build_hooks failed: Building native assets failed` (sqlite3 native assets, infra flake) and went green on the next run with no code change.
7. Posted a Chinese CI-postmortem comment on #406, merged with `gh pr merge 406 --merge`, `git fetch` + `git reset --hard origin/main`.

# External Sources

_Web pages fetched: URL plus the takeaway that influenced the work. Fetched page content is not saved to the workspace, so anything that still matters must be recorded here. Older sources may be removed once their relevant conclusions have been preserved elsewhere in the session memory._

- `github.com/simolus3/sqlite3.dart/blob/main/sqlite3/CHANGELOG.md`: **3.9.2** fixes native finalizers running twice on an already-released handle when an isolate is killed mid-close (`sqlite3_finalize` crash); sqlite3mc 2.7.0; `prepare`/`select` no longer hang on NUL in SQL; dart2wasm exact 64-bit ints. **3.9.1** = better error when the GitHub-Releases download fails (the class of failure behind a `build_hooks` red). **3.9.0** adds `CommonDatabase.trace`, `Database.interrupt()`. Nothing breaking here; our code never imports `package:sqlite3` directly. Gate rule: any doc paragraph mentioning `sqlite3` must use a backticked caret version equal to `pubspec.yaml`'s constraint (`^3.9.2`).
- `repos/brendan-duncan/image/CHANGELOG.md`: 4.13.1 already merged; 4.13.2 upstream (JPEG grayscale/alpha encode, TIFF EXIF staleness, resampling weights) — no consumer-side change needed (`decodeImage/bakeOrientation/copyCrop/copyResize/encodeJpg` only).
- `repos/felangel/equatable/CHANGELOG.md`: 3.0.0 removes `EquatableMixin` and stops comparing `runtimeType` — already satisfied in this repo.

# Errors & Dead Ends

_What failed and why. Approaches that were tried and abandoned and should not be retried._

Carried, still binding:
- **CI is the only Dart oracle in this sandbox** (`which flutter dart` finds nothing; no /opt/flutter). So before any push: grep every edited file's import list for the declaring file of every symbol it uses (`Locale` → `package:flutter/material.dart`; `serviceLocator` → `package:belog/init_dependencies.dart`), and hand-check class scope when inserting members into `_State` classes. This round cost two CI cycles for exactly that class of miss.
- **`gh pr checks` buckets `cancelled` as `fail`**; `fail` at an implausibly short duration = runner preemption. Confirm with `gh run view <run> --json jobs --jq '.jobs[]|select(.name|startswith("iOS"))|.conclusion'`; if `cancelled`, rerun instead of editing code. `build_hooks / native assets` failures that vanish on re-run are the same category.
- The WASM `dart_fmt` oracle is not CI's formatter: never hand-reflow; pull CI's patch with `gh api "repos/…/issues/N/comments?per_page=100" --jq '[.[]|select(.body|test("dart format diff"))][-1].body' | awk '/```diff/{p=1;next} p&&/^```/{exit} p' > /tmp/fmt.patch && git apply /tmp/fmt.patch`. (Note `gh pr view --json comments` also works but returns older comments too — take the LAST matching one.)
- A **defaulted** parameter whose default is only true for one assembly is a lie at the other call sites: a route that forgets to pass it compiles, runs, and renders the wrong sentence. Any new `this.x = default` on a widget fed by a thunk needs a per-route render test, not just a copy test.
- A thunk handed to a router must be **total** (never `serviceLocator<T>()` bare): routers are built before all modules are registered, and a throw inside a route builder shows up as a blank screen in an unrelated test, not as a missing-service error. `about_page`'s `isRegistered` guard returning `unknown (boot did not complete)` is the same rule.
- Carried: the migration ladder must not be modified (ADR 0006); the platform reverts workspace/`.git` state mid-turn (recover with `git reset --hard <remote-main-sha>`; never "re-apply" an observed diff); `/tmp` is not persisted; `DateTime.==` is zone-sensitive (fixtures use `DateTime.utc`); my Python patchers flatten backslash-newline continuations, so use `str.replace` + assert and re-grep after patching; `gh pr view --json autoMergeRequest` is invalid, `gh pr checks --json link` hides run URLs (grep `actions/runs/[0-9]+` from the table); `gh run view --log` is empty for finished macOS jobs → use check-run annotations; spacing-sensitive assertions on shell text break when a command gains a wrapper prefix.

# Key Results

_Exact results that must remain available to the continuation model: answers, tables, short code, decisions, or paths to generated files. Include short deliverables verbatim and reference longer artifacts by workspace path._

**PR #406 merged 12/12 green; nothing left open from rounds 17–18.** No assertion was relaxed in either PR.

**Design decisions for the visible source line (the defensible part, not derivable from code):**
- The row names the backend by **namespace** (the same `scheme://host[:port]/base` string that scopes cached rows, credentials stripped), not a display name — for a locally stored row, "which backend" *is* that key, and it is screenshot-safe.
- It says nothing about reachability or the account: a live probe next to "where content is saved" reads as a stale promise — same reasoning that kept `AppDatabase`'s busy state off the startup screen (ADR 0007). Recorded as a deliberate non-goal.
- `ContentSourceStatus` travels as a **thunk through `localLibraryRoutes`**, never a global read; `deviceOnly` is total for the Local-only router (built only with no API origin) and every builder — list, `localNew`, `localArticlePattern` — must pass `sourceStatus()` explicitly. The app-router thunk is total over the container (`isRegistered`), so an un-ready container says "this device" instead of killing the editor.
- Per-row truth (`_SaveStatus`) and per-build truth (source row) sit adjacent but stay separate widgets; the row does not appear over a deleted article, where there is no save left to describe.
- Copy lives in top-level `localLibrarySourceLine(l10n, status)` so both branches are testable without a DB. EN device-only: `"Source: this device. This build has no remote backend configured."` EN with backend: `"Source: this device, plus a backend at {backend}. Local articles are not uploaded by it."` ZH: `"来源：这台设备；另有一个后端 {backend}。本机文章不会由它上传。"` The "not uploaded" clause exists to block the dishonest reading.
- The report gained `sources` because the origin line alone cannot separate "no backend in this build" from "wrong backend" — opposite fixes; it reads from the container so report and app agree by construction, and an un-ready container prints `unknown (boot did not complete)`.
- **No field is pre-declared for Notion/Drive** in the report — same rule that made ADR 0009 reject capability bits with no reader.

**Source-layer stack now**: `ContentSourceId` (stable wire name) → `ContentSourceCapabilities` (only read bits) → `ContentSource.namespace` (derived in `backendKeyOf`/`nowaveNamespaceFor`, guard-enforced) → `ContentSourceRegistry` (composed at boot; UI reads capabilities, never mode flags) → `ContentSourceStatus` (what the screens and the report render).

**Still open**: P1-3's "switching sources must not lose in-progress edits" case (needs a second switchable source — P1-3 is *partially* done and the docs say so); P0-1 signature half (`Uri`→`{required String namespace}` across six stores + their fixtures; `DependencyContext.apiBaseUrl` is still `Uri` at `lib/di/dependency_context.dart:29`); P0-3 blocked on §三 B.9; P0-4 (`NowaveSessionFence` → opaque `WriteScope` in the four `lib/features/blog/domain/repositories/*.dart`). Notion/Drive runtime = P2, out of scope.

**Gate-layer policy (round 16)**: `tool/ci/check_ci_tooling.py` R1 (docs may not cite a missing `tool/…` path unless the line says 拟/尚未/计划/待补/proposed/planned/would/not yet; `docs/archive/**` + `docs/code-audit.md` exempt) and R2 (every new `tool/ci/check_*` needs `tool/ci/test_<name>.py` or fixtures in `test_ci_scripts.sh`). `annotate_failure.sh`/`summarize_cancellation.sh` stay outside R2.
