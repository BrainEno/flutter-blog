# Agent Development Workflow

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-08 @ b2b7a601

This document operationalizes the repository instructions in [`AGENTS.md`](../AGENTS.md). It is intended for Hermes and other coding agents that work through GitHub Issues and Pull Requests.

## 1. Intake and scope

1. Fetch the complete GitHub Issue body, comments, acceptance checklist and relevant linked issues/PRs.
2. Inspect the current default branch, working tree, dependency versions, related tests and platform configuration.
3. Search the public module index before planning anything that builds: `python3 tool/module_index.py search "<能力>"`. The index is a machine-readable directory of what this repository already has - the shared components, the utilities, the configured values - and the search matches capability names, entry symbols, keywords and usage sentences in Chinese and in English. What it says is what already exists, so a plan that ignores it is a plan to write a second copy.
4. Write a short internal task checklist. Identify prerequisites, files likely to change, migrations, tests and any required owner decision.
5. If a prerequisite is not merged, do not pretend it exists. Work on another independent issue, or use an explicitly documented stacked PR.
6. If the work adds a public module to a shared directory (`lib/core/design/components`, `lib/core/common/widgets`, `lib/core/utils`, `lib/core/config`), add it to `docs/module-index.json` in the same commit and run `python3 tool/module_index.py render`. `tool/ci/check_module_index.py` fails the build when a public name is claimed by nobody, and an exemption has to carry a reason.

## 2. Implement in a focused branch

- Branch from the latest `main` unless deliberately creating a stacked PR.
- Keep one issue per PR where practical. Avoid mixing repository infrastructure, platform migration and user-facing feature work into one giant diff.
- Prefer small testable increments; preserve existing user data and compatibility.
- Add tests for the reported defect before/alongside the fix. Include negative tests for authorization and failure paths when relevant.
- Do not let the agent silently settle owner-level choices such as app identity, signing credentials, product scope, license or production database changes.

## 3. Validate and capture evidence

Run the relevant checks from `AGENTS.md`. For every command:

- Capture the command, exit code, and concise diagnostic.
- Keep logs under a temporary/build directory, not in source control, unless the log is a deliberate sanitized fixture.
- Upload reproducible CI artifacts when the workflow supports them.
- Distinguish static/code analysis from execution on a device, live backend or app-store distribution.
- If validation is blocked, state the blocking issue and continue with checks that can run independently.

CI jobs currently provide different evidence:
- Agent contract: repository guidance and workflow guardrails are present.
- Environment contract: configuration assets are reproducible and secrets are not bundled.
- Format: changed Dart files are a blocking gate; the repository-wide formatter audit is diagnostic and may report existing drift without failing the job.
- Analyze: analyzer diagnostics.
- Test: test output and LCOV coverage.
- Android release: release build output and, when build succeeds, the final APK permission dump.

Two of those gates are stricter than they look, and both bit inside one PR (2026-12-06):
`dart format` re-fills argument lists by width, so a trailing comma does **not** pin a split -
a call whose arguments fit in 80 *code units* on one line has to be written on one line (code
units, not display columns; comments are never re-flowed). And `flutter analyze --fatal-infos`
turns info-level lints into failures, which is how `'...\s*'` in a non-raw Dart string was
caught - there `\s` is just the letter `s`, so the `replaceFirst` in a test removed nothing while
the test still passed. A vacuous green is exactly what that lint is for.

A failing CI job is information, not a reason to disable a gate. Fix the underlying defect or document an explicitly owner-approved temporary policy. Never make a critical quality check pass using `continue-on-error`, empty tests, or unconditional success.

## 4. Pull Request protocol

Use the repository PR template. A PR should include:

- `Closes #N` only when all required acceptance criteria are met.
- What changed and why, including the previously observable failure and expected corrected behavior.
- Exact commands run and results; identify checks not run.
- Links to CI runs/artifacts where possible.
- Schema/data migration strategy and compatibility notes.
- Security implications and remaining owner actions.

Before push: inspect the entire diff and run `git diff --check`. After push: verify the GitHub PR head/base, latest commit, CI run state and artifacts. Do not merge the PR unless explicitly instructed by the repository owner.

## 5. Safe boundaries

- Never commit `.env`, credentials, service-role keys, signing material, production records or user exports.
- Pull-request CI runs without production secrets and uses read-only token permissions.
- Database migrations must be reviewed and tested against a local/dedicated test project. Do not reset or alter production data.
- Do not label an unsigned iOS build as an installable IPA or a debug-signed Android APK as a production release.
- External credentials and account-level settings that cannot be accessed from CI must be recorded as owner prerequisites, not simulated as success.
