#!/usr/bin/env bash
# Run a Flutter build once, and a second time only for the one failure that is
# known to be environmental.
#
# `package:sqlite3` (from 3.6.0, which is what this app builds against for
# Drift) no longer links a bundled SQLite: its build hook *downloads* a
# prebuilt `libsqlite3.*.dylib/.so` from GitHub Releases during every native
# build, with no retry of its own (`_fetchFromSource` in
# `sqlite3/lib/src/hook/compile/description.dart` is a single `HttpClient.getUrl`
# that turns any non-200 into `CouldNotDownloadException`). GitHub answers a
# release-download URL with a redirect to a short-lived signed URL, so a request
# that sits in a queue long enough - macOS arm64 runners do, under capacity
# pressure - comes back as:
#
#   Target build_hooks failed: Building native assets failed
#   Unexpected response code: 618 jwt:expired
#
# That is a timing accident, not a property of the commit: on 2026-12-01 the
# same tree was green at 06:54Z and red at 07:06Z with nothing but a test-file
# reformat in between. Before this wrapper, the answer was "someone reads the
# log, sees it, and clicks Re-run", which turns a network hiccup into a human
# step and makes a dependency bump look like a regression.
#
# So: retry once, and only when the log carries that signature. A real compile
# or linking error does not match, prints its own output unchanged, and fails on
# the first attempt - this is not `continue-on-error` in disguise.
#
# Usage:
#   with_build_retry.sh LOG_FILE -- COMMAND [ARGS...]
# Environment:
#   BELOG_BUILD_ATTEMPTS  total attempts, default 2 (1 retry)
#   BELOG_BUILD_RETRY_DELAY  seconds to wait before a retry, default 5
set -euo pipefail

if [[ $# -lt 3 || "$2" != "--" ]]; then
  echo 'Usage: with_build_retry.sh LOG_FILE -- COMMAND [ARGS...]' >&2
  exit 2
fi

log=$1
shift 2
attempts=${BELOG_BUILD_ATTEMPTS:-2}
delay=${BELOG_BUILD_RETRY_DELAY:-5}
if [[ ! "$attempts" =~ ^[1-9][0-9]*$ ]]; then
  echo "BELOG_BUILD_ATTEMPTS must be a positive integer, got: $attempts" >&2
  exit 2
fi

# The lines a transient fetch of the prebuilt SQLite produces. Narrow on
# purpose: `Building native assets failed` alone would also cover a genuine
# toolchain problem, so the download-specific text is what earns the retry.
#
# The list is written around `CouldNotDownloadException.toString()` (the banner
# in `sqlite3/lib/src/hook/compile/description.dart`), not around one inner
# cause, because the inner cause is whatever the network did: a queued release
# redirect answers `618 jwt:expired`, a runner without name service answers
# `SocketException: Failed host lookup: 'github.com'`, and a proxy in the middle
# answers a `HandshakeException`. All three print the same two banner lines, and
# all three are the same work succeeding on a healthy network - which is the
# test this list is held to (docs/ci-observability.md). The banner is only ever
# emitted when the download itself failed, so matching it cannot swallow a
# compile or link error.
#
# Run 49069366355 (2026-12-13, macOS read-aloud compile) is the case the old
# list missed: it failed the job with
#   By default, this package downloads a pre-compiled SQLite library.
#   This failed (attepted to download
#     https://github.com/simolus3/sqlite3.dart/releases/download/...).
#   Original cause: SocketException: Failed host lookup: 'github.com'
# and retried nothing, because none of those bytes matched. `(at|)tempted` is
# spelled with the alternative because the upstream string carries a typo that
# a future release is free to fix.
transient='jwt:expired|Unexpected response code: [0-9]{3}|CouldNotDownloadException|could not download SQLite|failed to download precompiled|Downloading libsqlite3.*failed|downloads a pre-compiled SQLite library|This failed .\(?(at|)tempted to download'

# `tee` is inside the retry loop, so the log holds only the last attempt:
# `tool/ci/annotate_failure.sh` reads this file, and an annotation that mixes two
# attempts would point at a stale error line.
for ((attempt = 1; attempt <= attempts; attempt++)); do
  set +o pipefail
  "$@" 2>&1 | tee "$log"
  statuses=("${PIPESTATUS[@]}")
  status=${statuses[0]}
  set -o pipefail
  if (( status == 0 && statuses[1] != 0 )); then
    # The build was fine but the log could not be written - and the log is what
    # `annotate_failure.sh` and the uploaded artifact are made of. ci.yml already
    # treated that as a failure before this wrapper existed; `tool/mobile/
    # test_workflow_contract.py` is the test that says so.
    status=${statuses[1]}
  fi
  if ((status == 0)); then
    if ((attempt > 1)); then
      echo "[with_build_retry] attempt ${attempt}/${attempts} succeeded (log: $log)"
    fi
    exit 0
  fi
  if ((attempt < attempts)) && grep -qE "$transient" "$log"; then
    echo "[with_build_retry] attempt ${attempt}/${attempts} failed on a transient" \
      "SQLite asset download; retrying once. Exit status ${status}."
    sleep "$delay"
    continue
  fi
  break
done

if grep -qE "$transient" "$log"; then
  echo "[with_build_retry] giving up after ${attempts} attempts; the last attempt" \
    "still reports the asset download. Check GitHub Releases availability before" \
    "suspecting this commit (docs/ci-observability.md)." >&2
fi
exit "$status"
