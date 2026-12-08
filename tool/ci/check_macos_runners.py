#!/usr/bin/env python3
"""Keep the macOS builds on a runner that can actually be scheduled (#450).

On 2026-12-07 two pull-request workflows failed for a reason that had nothing
to do with the diff. The `macos-latest` label resolves to the hosted Apple
Silicon macOS image, and that pool was out of capacity: the jobs were
cancelled before their first step ran, so there was no log, no annotation
and no build output to read. GitHub rendered them as failures, and the
honest reading of a red cross is "the change broke something".

Two things were wrong with that, and both are worth a gate:

* the label said nothing about the architecture it would give us, so
  `macos-latest` and `macos-26-intel` looked interchangeable - they are
  not, and the difference is the whole reason the queue failed;
* a red mark cannot tell a contributor whether to read the diff or to
  re-run the job, so the macOS jobs carry a cancellation summary that says
  which of the two it was.

So this script pins three things about every macOS job in the repository:

M1 - the runner label is one this repository chose on purpose. `macos-latest`
     is refused: it is the alias for the Apple Silicon image, and it is the
     label whose capacity failed. An alias also moves under you - a
     "latest" label is a promise about a moving target, and a build that
     silently changes hardware is not reproducible.
M2 - the job is bounded by `timeout-minutes`, so a wedged runner cannot
     hold a check open for hours.
M3 - the job says what a cancellation means, so a cancelled job and a
     failed job do not both read as one red cross.

The release publish path is the one recorded exception to M2: it publishes
to a tag, and aborting a release that overruns a guessed ceiling is a worse
failure than a slow release. `docs/ci-observability.md` records that, and
the exception is named here rather than left implicit.

The script reads the workflow files as text. A YAML parser is not available
on the runner, and a wrong dependency is worse than a careful reading of a
file whose shape is small and fixed.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# The macOS image this repository builds on, and the only one.
#
# `macos-26-intel` is the Intel x64 image of macOS 26. It is not a
# downgrade of the toolchain: it carries the same Xcode 26.6 and the same
# iOS 26 SDK as the Apple Silicon image of the same macOS release. The
# host architecture is a property of the runner; the architecture of the
# product is a property of the build, and the two are independent. The iOS
# jobs here produce arm64 *device* binaries, which an Intel host builds
# perfectly well.
APPROVED_MACOS_LABELS = frozenset({"macos-26-intel"})

# The alias this repository deliberately stopped using. It is refused by
# name rather than only by being absent from the approved set, because the
# reason it was refused is worth saying out loud.
REFUSED_MACOS_LABELS = frozenset({"macos-latest"})

# Workflows whose publish jobs stay unbounded on purpose. The release path
# publishes to a tag; aborting a release that overruns a guessed ceiling is
# a worse failure than a slow release, and the number needs the owner's
# data on real release durations. Recorded in docs/ci-observability.md.
TIMEOUT_EXEMPT_WORKFLOWS = frozenset({"release.yml"})

JOB_KEY = re.compile(r"^  ([A-Za-z0-9_-]+):\s*$")
RUNS_ON = re.compile(r"^\s*runs-on:\s*(.+?)\s*$", re.MULTILINE)
MATRIX_OS_LIST = re.compile(r"^\s+os:\s*\[([^\]]*)\]", re.MULTILINE)
MATRIX_INCLUDE_OS = re.compile(r"^\s*-\s+os:\s*([^\s#]+)", re.MULTILINE)
TIMEOUT = re.compile(r"^\s+timeout-minutes:", re.MULTILINE)

CANCELLATION_SUMMARY = "tool/ci/summarize_cancellation.sh"


def job_bodies(text: str) -> list[tuple[str, str]]:
    """The (name, text) of every job in a workflow."""
    lines = text.split("\n")
    start = None
    for index, line in enumerate(lines):
        if line.rstrip() == "jobs:":
            start = index + 1
            break
    if start is None:
        return []
    bodies: list[tuple[str, str]] = []
    name: str | None = None
    body: list[str] = []
    for line in lines[start:]:
        match = JOB_KEY.match(line)
        if match:
            if name is not None:
                bodies.append((name, "\n".join(body)))
            name = match.group(1)
            body = []
            continue
        if name is not None:
            body.append(line)
    if name is not None:
        bodies.append((name, "\n".join(body)))
    return bodies


def runner_labels(body: str) -> list[str]:
    """The runner labels a job can land on.

    A job either names its runner directly or takes it from a matrix, and
    the matrix writes it in two shapes: a list under `matrix.os`, or one
    `os:` per entry of `matrix.include`. Both are read here, because a job
    that runs on a macOS runner is a macOS job whichever way it says so.
    """
    match = RUNS_ON.search(body)
    if not match:
        return []
    value = match.group(1).strip()
    if "${{" not in value:
        return [value]
    labels: list[str] = []
    for raw in MATRIX_OS_LIST.findall(body):
        labels.extend(part.strip() for part in raw.split(",") if part.strip())
    labels.extend(MATRIX_INCLUDE_OS.findall(body))
    return labels


def check(root: Path) -> list[str]:
    """Every macOS runner problem in the repository's workflows."""
    problems: list[str] = []
    workflows = root / ".github/workflows"
    if not workflows.is_dir():
        return [".github/workflows: directory is missing"]

    for workflow in sorted(workflows.glob("*.yml")):
        text = workflow.read_text(encoding="utf-8")
        for name, body in job_bodies(text):
            labels = runner_labels(body)
            macos = [label for label in labels if label.startswith("macos")]
            if not macos:
                continue

            for label in macos:
                if label in REFUSED_MACOS_LABELS:
                    problems.append(
                        f"{workflow.name}: job '{name}' runs on {label}, the alias "
                        "for the hosted Apple Silicon macOS image. That pool ran "
                        "out of capacity on 2026-12-07 and cancelled queued jobs "
                        "before their first step ran, which reads as a build "
                        "failure and is not one. Use macos-26-intel, which "
                        "carries the same Xcode 26.6 / iOS 26 toolchain."
                    )
                elif label not in APPROVED_MACOS_LABELS:
                    problems.append(
                        f"{workflow.name}: job '{name}' runs on {label}, which is "
                        "not an approved macOS runner. Approved: "
                        f"{', '.join(sorted(APPROVED_MACOS_LABELS))}. The runner "
                        "label is a deliberate choice, not an alias: an alias "
                        "moves under you and the build stops being reproducible."
                    )

            if (
                workflow.name not in TIMEOUT_EXEMPT_WORKFLOWS
                and not TIMEOUT.search(body)
            ):
                problems.append(
                    f"{workflow.name}: job '{name}' runs on a macOS runner "
                    "without timeout-minutes; a wedged runner would hold the "
                    "check open for hours."
                )

            if CANCELLATION_SUMMARY not in body:
                problems.append(
                    f"{workflow.name}: job '{name}' runs on a macOS runner "
                    "without a cancellation summary; a cancelled job must be "
                    "distinguishable from a failed one."
                )

    return problems


def main(argv: list[str]) -> int:
    root = Path(".")
    if len(argv) > 1:
        if argv[1] != "--root" or len(argv) != 3:
            print("Usage: check_macos_runners.py [--root DIRECTORY]", file=sys.stderr)
            return 2
        root = Path(argv[2])

    problems = check(root)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        print(f"{len(problems)} macOS runner problem(s).", file=sys.stderr)
        return 1
    print("macOS runners are pinned to an approved image and bounded.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
