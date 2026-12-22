#!/usr/bin/env bash
# Exercise the CI scripts in an isolated temporary git repository.
set -euo pipefail
source_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/tool/ci" "$tmp/docs" "$tmp/.github/workflows"
cp "$source_root"/tool/ci/*.sh "$tmp/tool/ci/"
cp "$source_root/AGENTS.md" "$source_root/pubspec.yaml" "$source_root/.gitignore" "$tmp/"
cp "$source_root"/docs/*.md "$tmp/docs/"
cp "$source_root/.github/pull_request_template.md" "$tmp/.github/"
cp "$source_root/.github/dependabot.yml" "$tmp/.github/"
cp "$source_root"/.github/workflows/*.yml "$tmp/.github/workflows/"
git -C "$tmp" init -q

expect_failure() {
  local expected="$1"; shift
  local output
  if output="$("$@" 2>&1)"; then
    echo "Expected failure from: $*" >&2
    exit 1
  fi
  if ! grep -Fq -- "$expected" <<<"$output"; then
    echo "Missing expected diagnostic: $expected" >&2
    echo "$output" >&2
    exit 1
  fi
}

env_check="$tmp/tool/ci/check_env_asset_contract.sh"
agent_check="$tmp/tool/ci/validate_agent_contract.sh"
doc_claims="$tmp/tool/ci/check_doc_claims.sh"
annotation="$tmp/tool/ci/annotate_failure.sh"
bash "$env_check" >/dev/null
bash "$agent_check" >/dev/null

# Documentation claims must be indexed, labelled, and free of live issue
# counts. Exercise a minimal independent fixture so the check has no hidden
# dependence on this repository's documentation volume.
doc_fixture="$tmp/doc-claims"
mkdir -p "$doc_fixture/docs" "$doc_fixture/lib"
printf '# Project\n' > "$doc_fixture/README.md"
printf 'void main() {}\n' > "$doc_fixture/lib/example.dart"
cat > "$doc_fixture/docs/README.md" <<'EOF'
# Docs

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-11-16 @ fixture

[Guide](guide.md)
EOF
cat > "$doc_fixture/docs/guide.md" <<'EOF'
# Guide

> 状态：active ｜ 类别：contract ｜ 最后核对：2026-11-16 @ fixture

See `lib/example.dart`.
EOF
bash "$doc_claims" --root "$doc_fixture" >/dev/null
# A document that does not say what it is for cannot be told apart from a
# snapshot, so the reference scan would not know whether to read it (#438).
printf '# Uncategorised\n\n> 状态：active ｜ 最后核对：2026-11-16 @ fixture\n' \
  > "$doc_fixture/docs/uncategorised.md"
printf '\n[Uncategorised](uncategorised.md)\n' >> "$doc_fixture/docs/README.md"
expect_failure 'missing category' bash "$doc_claims" --root "$doc_fixture"
rm "$doc_fixture/docs/uncategorised.md"
python3 - "$doc_fixture/docs/README.md" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
path.write_text(
    re.sub(r"\n\[Uncategorised\]\(uncategorised\.md\)\n", "\n", text),
    encoding="utf-8",
)
PY
printf '\n现在只剩 #18 开放。\n' >> "$doc_fixture/docs/guide.md"
expect_failure 'live documentation must not claim' bash "$doc_claims" --root "$doc_fixture"

# Positive and negative cases for secret/configuration checks.
cp "$tmp/pubspec.yaml" "$tmp/pubspec.original"
# A look-alike asset name and a commented-out `.env` must not trip the check.
# The name is a fixture only: the repository has no `.env.*` template (#296).
printf '\n    - .env.template\n    # - .env\n' >> "$tmp/pubspec.yaml"
bash "$env_check" >/dev/null
for asset in '.env' '".env"' "'.env'"; do
  cp "$tmp/pubspec.original" "$tmp/pubspec.yaml"
  printf '\n    - %s # fixture\n' "$asset" >> "$tmp/pubspec.yaml"
  expect_failure 'bundles .env' bash "$env_check"
done
cp "$tmp/pubspec.original" "$tmp/pubspec.yaml"
printf 'fixture only\n' > "$tmp/.env"
git -C "$tmp" add -f .env
expect_failure 'tracked by git' bash "$env_check"
git -C "$tmp" rm --cached -q -- .env
cp "$tmp/.git/index" "$tmp/index.backup"
printf 'invalid index' > "$tmp/.git/index"
expect_failure 'Unable to inspect tracked files' bash "$env_check"
cp "$tmp/index.backup" "$tmp/.git/index"
rm "$tmp/pubspec.yaml"
expect_failure 'pubspec.yaml is missing' bash "$env_check"
cp "$tmp/pubspec.original" "$tmp/pubspec.yaml"
mv "$tmp/.git" "$tmp/git-dir"
expect_failure 'not a git worktree' bash "$env_check"
mv "$tmp/git-dir" "$tmp/.git"

# Guardrails must still reject missing contracts, unsafe triggers and releases.
mv "$tmp/AGENTS.md" "$tmp/AGENTS.backup"
expect_failure 'Required agent/CI file is missing: AGENTS.md' bash "$agent_check"
mv "$tmp/AGENTS.backup" "$tmp/AGENTS.md"
sed -i 's/## Completion report/## Removed/' "$tmp/AGENTS.md"
expect_failure 'missing required section: ## Completion report' bash "$agent_check"
cp "$source_root/AGENTS.md" "$tmp/AGENTS.md"
ci="$tmp/.github/workflows/ci.yml"
cp "$ci" "$tmp/ci.original"
printf '\n  pull_request_target:\n' >> "$ci"
expect_failure 'must not use pull_request_target' bash "$agent_check"
cp "$tmp/ci.original" "$ci"
printf '\n  continue-on-error: true\n' >> "$ci"
expect_failure 'must not be forced green' bash "$agent_check"
cp "$tmp/ci.original" "$ci"
sed -i 's/dart format --output=none --set-exit-if-changed \./dart format --output=none --set-exit-if-changed packages/' "$ci"
expect_failure 'missing expected guardrail/check: dart format --output=none --set-exit-if-changed .' bash "$agent_check"
cp "$tmp/ci.original" "$ci"
printf '\n# non-blocking until legacy formatting debt\n' >> "$ci"
expect_failure 'Repository-wide Dart formatting must be a blocking CI gate' bash "$agent_check"
cp "$tmp/ci.original" "$ci"
sed -i 's/flutter test --coverage/flutter test/' "$ci"
expect_failure 'missing expected guardrail/check: flutter test --coverage' bash "$agent_check"
cp "$tmp/ci.original" "$ci"

# Main verification must survive the next push: a self-cancelling concurrency
# block or an unbounded job silences CI without any code being wrong (#371).
sed -i 's/^  cancel-in-progress: .*$/  cancel-in-progress: true/' "$ci"
expect_failure 'cancels in-progress runs unconditionally' bash "$agent_check"
cp "$tmp/ci.original" "$ci"
sed -i '/^    timeout-minutes: 15$/d' "$ci"
expect_failure "job 'format' runs on the main verification path without timeout-minutes" bash "$agent_check"
cp "$tmp/ci.original" "$ci"
local_scripts="$tmp/.github/workflows/local-scripts.yml"
cp "$local_scripts" "$tmp/local-scripts.original"
sed -i '/tool\/ci\/summarize_cancellation.sh/d' "$local_scripts"
expect_failure 'a cancelled job must be distinguishable from a failed one' bash "$agent_check"
cp "$tmp/local-scripts.original" "$local_scripts"
rm "$tmp/tool/ci/summarize_cancellation.sh"
expect_failure 'Required agent/CI file is missing: tool/ci/summarize_cancellation.sh' bash "$agent_check"
cp "$source_root/tool/ci/summarize_cancellation.sh" "$tmp/tool/ci/"
printf '\noverwrite: true\n' >> "$tmp/.github/workflows/dart.yml"
expect_failure 'Unsafe legacy release behavior' bash "$agent_check"
cp "$source_root/.github/workflows/dart.yml" "$tmp/.github/workflows/dart.yml"
printf '\n  pull_request:\n' >> "$tmp/.github/workflows/dart.yml"
expect_failure 'dart.yml must be manually dispatched' bash "$agent_check"
cp "$source_root/.github/workflows/dart.yml" "$tmp/.github/workflows/dart.yml"
rm "$tmp/.github/dependabot.yml"
expect_failure 'Required agent/CI file is missing: .github/dependabot.yml' bash "$agent_check"
cp "$source_root/.github/dependabot.yml" "$tmp/.github/"
rm "$tmp/tool/ci/check_env_asset_contract.sh"
expect_failure 'Required agent/CI file is missing: tool/ci/check_env_asset_contract.sh' bash "$agent_check"

# Bounded annotations must retain context, deduplicate overlaps, and escape
# workflow command characters (including CR/LF) without dumping unrelated logs.
printf 'before\nerror: 10%%\r\nCaused by: problem\nafter\n' > "$tmp/log"
output="$(bash "$annotation" android "$tmp/log")"
[[ "$output" == '::error title=android failure diagnostics::before%0Aerror: 10%25%0D%0ACaused by: problem%0Aafter' ]]
output="$(bash "$annotation" analyze "$tmp/log")"
[[ "$output" == '::error title=analyze failure diagnostics::before%0Aerror: 10%25%0D%0ACaused by: problem%0Aafter' ]]
printf 'nothing interesting\n' > "$tmp/log"
output="$(bash "$annotation" android "$tmp/log")"
[[ "$output" == '::error title=android failure diagnostics::No matching diagnostics; inspect the uploaded log artifact.' ]]
awk 'BEGIN { for (i=1; i<=105; i++) print "line " i }' > "$tmp/log"
output="$(bash "$annotation" analyze "$tmp/log")"
[[ "$output" == *'::line 6%0Aline 7'* && "$output" != *'line 5%0A'* && "$output" == *'line 105' ]]
# GitHub truncates annotation messages at 4096 bytes; the script caps at
# 3600 (keeping the tail, where crash summaries live) so nothing important
# is cut by the platform.
awk 'BEGIN { for (i=1; i<=25000; i++) printf "x"; print "END" }' > "$tmp/log"
output="$(bash "$annotation" analyze "$tmp/log")"
message="${output#*diagnostics::}"
[[ ${#message} == 3600 && "$message" == *END ]]
# Every failing test is named in its own annotation with the evidence that
# preceded it, even when the combined excerpt is cut after the first one.
cat > "$tmp/log" <<'EOF'
00:01 +1: a_test.dart: first
Expected: 1
  Actual: 2
unrelated noise
00:01 +1 -1: a_test.dart: first [E]
00:02 +1 -1: b_test.dart: second
00:02 +1 -2: b_test.dart: second [E]
EOF
output="$(bash "$annotation" analyze "$tmp/log")"
[[ "$(printf '%s\n' "$output" | sed -n 1p)" == '::error title=failing test::00:01 +1 -1: a_test.dart: first [E]%0AExpected: 1%0A  Actual: 2' ]]
[[ "$(printf '%s\n' "$output" | sed -n 2p)" == '::error title=failing test::00:02 +1 -2: b_test.dart: second [E]' ]]
[[ "$(printf '%s\n' "$output" | sed -n 3p)" == '::error title=analyze failure diagnostics::'* ]]
expect_failure 'Usage:' bash "$annotation" unknown "$tmp/log"
expect_failure 'not readable' bash "$annotation" analyze "$tmp/missing"

# CI uses a private temporary Gradle home, not a developer's settings. Verify
# the real GitHub environment file protocol and fail closed if inputs are absent.
mkdir -p "$tmp/runner with spaces" "$tmp/home/.gradle"
printf 'developer.setting=preserve\n' > "$tmp/home/.gradle/gradle.properties"
printf 'EXISTING=kept\n' > "$tmp/github-env"
env HOME="$tmp/home" RUNNER_TEMP="$tmp/runner with spaces" GITHUB_ENV="$tmp/github-env" \
  bash "$tmp/tool/ci/setup_android_gradle.sh" >/dev/null
ci_gradle_home="$(sed -n 's/^GRADLE_USER_HOME=//p' "$tmp/github-env")"
[[ "$ci_gradle_home" == "$tmp/runner with spaces/belog-ci-gradle."* ]]
grep -Fxq 'EXISTING=kept' "$tmp/github-env"
grep -Fxq 'org.gradle.workers.max=1' "$ci_gradle_home/gradle.properties"
grep -Fxq 'developer.setting=preserve' "$tmp/home/.gradle/gradle.properties"
: > "$tmp/github-env-2"
env HOME="$tmp/home" RUNNER_TEMP="$tmp/runner with spaces" GITHUB_ENV="$tmp/github-env-2" \
  bash "$tmp/tool/ci/setup_android_gradle.sh" >/dev/null
second_gradle_home="$(sed -n 's/^GRADLE_USER_HOME=//p' "$tmp/github-env-2")"
[[ "$ci_gradle_home" != "$second_gradle_home" && -f "$ci_gradle_home/gradle.properties" ]]
expect_failure 'RUNNER_TEMP is required' env -u RUNNER_TEMP GITHUB_ENV="$tmp/github-env" bash "$tmp/tool/ci/setup_android_gradle.sh"
expect_failure 'GITHUB_ENV is required' env -u GITHUB_ENV RUNNER_TEMP="$tmp/runner" bash "$tmp/tool/ci/setup_android_gradle.sh"
expect_failure 'single-line path' env RUNNER_TEMP="$tmp/runner"$'\n''bad' GITHUB_ENV="$tmp/github-env" bash "$tmp/tool/ci/setup_android_gradle.sh"

# The debug Android gate verifies the effective Gradle limit, starts a fresh
# daemon and retains both manifest policies. Mocks need no Android SDK.
mkdir -p "$tmp/bin" "$tmp/android" "$tmp/sdk/build-tools/36.0.0" "$tmp/build/app/outputs/flutter-apk"
cat > "$tmp/android/gradlew" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "gradle:$*" >> "$MOCK_CALLS"
case "$*" in
  '--info help')
    if [[ "${MOCK_GRADLE_FAIL:-0}" == 1 ]]; then
      echo 'synthetic Gradle probe failure' >&2
      exit 13
    fi
    echo "Using ${MOCK_WORKERS:-1} worker leases."
    ;;
  '--stop')
    if [[ "${MOCK_STOP_FAIL:-0}" == 1 ]]; then
      echo 'synthetic Gradle stop failure' >&2
      exit 14
    fi
    echo 'Stopped the fixture daemon.'
    ;;
  *) exit 2 ;;
esac
EOF
cat > "$tmp/bin/flutter" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == *'build apk --debug'* && "$*" == *'BELOG_DEV_BACKEND_CHECK=true'* ]] || exit 2
echo 'flutter:debug' >> "$MOCK_CALLS"
if [[ "${MOCK_BUILD_FAIL:-0}" == 1 ]]; then
  echo 'synthetic debug build failure' >&2
  exit 7
fi
if [[ "${MOCK_MISSING_DEBUG:-0}" != 1 ]]; then
  touch build/app/outputs/flutter-apk/app-debug.apk
fi
EOF
cat > "$tmp/sdk/build-tools/36.0.0/aapt" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$3" == *app-debug.apk ]]; then
  if [[ "${MOCK_DEBUG_DISALLOWS:-0}" == 1 ]]; then
    echo 'android:usesCleartextTraffic 0x0'
  else
    echo 'android:usesCleartextTraffic 0xffffffff'
  fi
elif [[ "$3" == *app-release.apk ]]; then
  if [[ "${MOCK_RELEASE_ALLOWS:-0}" == 1 ]]; then
    echo 'android:usesCleartextTraffic 0xffffffff'
  else
    echo 'no cleartext opt-in'
  fi
else
  exit 2
fi
EOF
chmod +x "$tmp/bin/flutter" "$tmp/sdk/build-tools/36.0.0/aapt"
touch "$tmp/build/app/outputs/flutter-apk/app-release.apk"
run_android_debug_fixture() {
  (cd "$tmp" && env PATH="$tmp/bin:$PATH" ANDROID_HOME="$tmp/sdk" MOCK_CALLS="$tmp/debug-calls" "$@" bash tool/ci/check_android_debug.sh)
}
: > "$tmp/debug-calls"
run_android_debug_fixture >/dev/null
printf 'gradle:--info help\ngradle:--stop\nflutter:debug\n' > "$tmp/debug-expected-calls"
cmp "$tmp/debug-expected-calls" "$tmp/debug-calls"
: > "$tmp/debug-calls"
expect_failure 'Gradle did not report the required single worker' run_android_debug_fixture MOCK_WORKERS=2
! grep -Fq 'flutter:debug' "$tmp/debug-calls"
: > "$tmp/debug-calls"
expect_failure 'synthetic Gradle probe failure' run_android_debug_fixture MOCK_GRADLE_FAIL=1
! grep -Fq 'flutter:debug' "$tmp/debug-calls"
: > "$tmp/debug-calls"
expect_failure 'synthetic Gradle stop failure' run_android_debug_fixture MOCK_STOP_FAIL=1
! grep -Fq 'flutter:debug' "$tmp/debug-calls"
expect_failure 'synthetic debug build failure' run_android_debug_fixture MOCK_BUILD_FAIL=1
for case_and_status in MOCK_GRADLE_FAIL=1:13 MOCK_STOP_FAIL=1:14 MOCK_BUILD_FAIL=1:7; do
  flag="${case_and_status%:*}"
  expected_status="${case_and_status##*:}"
  actual_status=0
  run_android_debug_fixture "$flag" >/dev/null 2>&1 || actual_status=$?
  [[ "$actual_status" == "$expected_status" ]]
done
expect_failure 'Debug manifest must explicitly allow' run_android_debug_fixture MOCK_DEBUG_DISALLOWS=1
expect_failure 'Release manifest must not allow' run_android_debug_fixture MOCK_RELEASE_ALLOWS=1
rm "$tmp/build/app/outputs/flutter-apk/app-debug.apk"
expect_failure 'Expected debug and release APKs' run_android_debug_fixture MOCK_MISSING_DEBUG=1
rm "$tmp/android/gradlew"
expect_failure 'Gradle wrapper is missing' run_android_debug_fixture

# The build wrapper may re-run exactly the transient SQLite-asset failure, and
# must never swallow a real one. `package:sqlite3`'s hook downloads the
# prebuilt library with no retry of its own, and GitHub answers a queued
# release-asset request with a 618 `jwt:expired` - the same tree was green and
# then red minutes apart on 2026-12-01, which is why this exists.
retry="$tmp/tool/ci/with_build_retry.sh"
cat > "$tmp/build_transient.sh" <<'EOF'
#!/usr/bin/env bash
printf 'attempt\n' >> "$FAKE_CALLS"
if (( $(grep -c attempt "$FAKE_CALLS") < 2 )); then
  echo 'Target build_hooks failed: Building native assets failed' >&2
  echo 'Original cause: Unexpected response code: 618 jwt:expired' >&2
  exit 1
fi
echo 'built after a retry'
EOF
cat > "$tmp/build_real.sh" <<'EOF'
#!/usr/bin/env bash
printf 'attempt\n' >> "$FAKE_CALLS"
echo "lib/main.dart:3:10: Error: Method not found: 'gone'." >&2
exit 1
EOF
cat > "$tmp/build_ok.sh" <<'EOF'
#!/usr/bin/env bash
printf 'attempt\n' >> "$FAKE_CALLS"
echo 'built'
EOF
chmod +x "$tmp/build_transient.sh" "$tmp/build_real.sh" "$tmp/build_ok.sh"
run_retry() {
  env FAKE_CALLS="$1" BELOG_BUILD_RETRY_DELAY=0 bash "$retry" "$tmp/retry.log" --     bash "$2"
}
: > "$tmp/calls-transient"
run_retry "$tmp/calls-transient" "$tmp/build_transient.sh" >/dev/null
[[ "$(grep -c attempt "$tmp/calls-transient")" == 2 ]]
grep -Fxq 'built after a retry' "$tmp/retry.log"
# The log holds only the attempt that mattered, so annotate_failure.sh cannot
# point at a stale error line from the first try.
! grep -Fq 'jwt:expired' "$tmp/retry.log"
# The same download failing one step earlier - at the name service, not at the
# signed redirect - is the same accident and must earn the same retry. Run
# 49069366355 red on exactly this: the banner was there, the signature was not.
cat > "$tmp/build_dns.sh" <<'EOF'
#!/usr/bin/env bash
printf 'attempt\n' >> "$FAKE_CALLS"
if (( $(grep -c attempt "$FAKE_CALLS") < 2 )); then
  echo 'By default, this package downloads a pre-compiled SQLite library.' >&2
  echo 'This failed (attepted to download https://github.com/simolus3/' >&2
  echo "Original cause: SocketException: Failed host lookup: 'github.com'" >&2
  exit 1
fi
echo 'built after a name-service retry'
EOF
chmod +x "$tmp/build_dns.sh"
: > "$tmp/calls-dns"
run_retry "$tmp/calls-dns" "$tmp/build_dns.sh" >/dev/null
[[ "$(grep -c attempt "$tmp/calls-dns")" == 2 ]]
grep -Fxq 'built after a name-service retry' "$tmp/retry.log"
! grep -Fq 'Failed host lookup' "$tmp/retry.log"
: > "$tmp/calls-real"
expect_failure "Method not found: 'gone'" run_retry "$tmp/calls-real" "$tmp/build_real.sh"
[[ "$(grep -c attempt "$tmp/calls-real")" == 1 ]]
: > "$tmp/calls-ok"
run_retry "$tmp/calls-ok" "$tmp/build_ok.sh" >/dev/null
[[ "$(grep -c attempt "$tmp/calls-ok")" == 1 ]]
# Still bounded: an outage that outlasts the retry budget fails the job rather
# than pretending, and names what to check.
: > "$tmp/calls-outage"
cat > "$tmp/build_outage.sh" <<'EOF'
#!/usr/bin/env bash
printf 'attempt\n' >> "$FAKE_CALLS"
echo 'Unexpected response code: 618 jwt:expired' >&2
exit 1
EOF
chmod +x "$tmp/build_outage.sh"
expect_failure 'giving up after 2 attempts' env FAKE_CALLS="$tmp/calls-outage" BELOG_BUILD_RETRY_DELAY=0 bash "$retry" "$tmp/retry.log" -- bash "$tmp/build_outage.sh"
[[ "$(grep -c attempt "$tmp/calls-outage")" == 2 ]]
# A build that succeeds but cannot write its log still fails: the log is the
# evidence, and `tool/mobile/test_workflow_contract.py` depends on that rule.
: > "$tmp/calls-tailog"
expect_failure 'No such file or directory' env FAKE_CALLS="$tmp/calls-tailog" \
  bash "$retry" "$tmp/missing-dir/retry.log" -- bash "$tmp/build_ok.sh"
expect_failure 'Usage:' bash "$retry" "$tmp/retry.log"
expect_failure 'BELOG_BUILD_ATTEMPTS must be a positive integer'   env BELOG_BUILD_ATTEMPTS=0 bash "$retry" "$tmp/retry.log" -- bash "$tmp/build_ok.sh"

# Every workflow that builds an Android release APK must audit its bundled
# assets, or #109's size/resource acceptance silently stops being checked.
for workflow in ci.yml dart.yml; do
  grep -Fq 'tool/ci/check_apk_assets.py' "$tmp/.github/workflows/$workflow"
done

echo 'CI script tests passed.'
