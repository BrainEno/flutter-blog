#!/usr/bin/env python3
"""Report documents whose code moved after they were last checked (#441).

Every living document carries `> 状态：… ｜ 类别：… ｜ 最后核对：<date> @
<commit>`. The date is meant to say how fresh the document is, and it is
maintained by hand, so it can lie. This review found the direct case:
`docs/troubleshooting.md` said "last checked 2026-12-03" while the workflow
names inside it had been wrong since 2026-12-01 - a document that claims to
be checked and is not.

A date cannot be checked against anything on its own, but a commit can.
So this script does not look at the date at all: it reads the commit the
document was last checked at, and asks git whether the code that document
describes has changed since. A `contract` document that names a file, and
whose file has moved since the commit in its header, is a document whose
claim about that file may no longer hold.

Two things are reported:

* the commit in the header does not exist in this repository - two
  documents carry a hash that is not an object here at all, which means
  nobody can go and look at what the document was checked against;
* the code the document describes has changed since that commit, so the
  document has not been looked at since the thing it describes moved.

The output is a **report**. A document that was checked at a commit and
whose code has not changed since is fine; a document whose code changed
may still be right - the change may not have touched the claim. Turning
that into a failure would mean failing on every commit that touches a
file any document mentions, which is a gate people would turn off.
`--strict` makes the report fail, for the day this repository wants it
enforced.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

# The header every living document carries. The commit may be followed by a
# note in the same cell - one document writes "2678b10（同日按…补记，见文末）"
# - so only the first word is taken.
HEADER = re.compile(
    r"^> 状态：(?P<status>\S+)\s*｜\s*类别：(?P<category>\S+)\s*｜\s*"
    r"最后核对：(?P<date>\d{4}-\d{2}-\d{2})\s*@\s*(?P<commit>[0-9a-f]{7,40})\b",
    re.MULTILINE,
)

# The repository prefixes a document is allowed to name. This is the same
# list `check_doc_claims.sh` uses; a path outside it is not part of the
# repository's own layout and its freshness is not this script's business.
PATH_PREFIXES = (
    "lib",
    "docs",
    "tool",
    "scripts",
    "test",
    "assets",
    ".github",
)

PATH_PATTERN = re.compile(
    r"`((?:" + "|".join(re.escape(prefix) for prefix in PATH_PREFIXES) + r")/[^`\n]+)`"
)

LINE_SUFFIX = re.compile(r":\d+(?:-L?\d+)?$")


def git(root: Path, *arguments: str) -> tuple[int, str]:
    result = subprocess.run(
        ["git", *arguments],
        check=False,
        capture_output=True,
        text=True,
        cwd=root,
    )
    return result.returncode, result.stdout


def living_documents(root: Path) -> list[Path]:
    """The documents a reader is expected to act on.

    Archived snapshots are excluded on purpose: they record what was true
    on a day, and the code they describe has changed since by definition.
    """
    docs = root / "docs"
    if not docs.is_dir():
        return []
    archive = docs / "archive"
    return [
        path for path in sorted(docs.rglob("*.md")) if archive not in path.parents
    ]


def header_of(text: str) -> re.Match[str] | None:
    """The status header of a document, if it has one."""
    return HEADER.search("\n".join(text.splitlines()[:8]))


def paths_in(text: str) -> list[str]:
    """The repository paths a document names."""
    found: list[str] = []
    for raw in PATH_PATTERN.findall(text):
        path = raw.split("#", 1)[0].rstrip(".,;:")
        path = LINE_SUFFIX.sub("", path)
        if any(marker in path for marker in ("*", "<", ">", "…")):
            continue
        if path not in found:
            found.append(path)
    return found


def changed_since(root: Path, commit: str, paths: list[str]) -> list[str]:
    """Which of the paths changed after the commit."""
    if not paths:
        return []
    code, output = git(
        root,
        "log",
        "--format=%H",
        "--name-only",
        f"{commit}..HEAD",
        "--",
        *paths,
    )
    if code != 0:
        return []
    changed: list[str] = []
    for line in output.splitlines():
        # The log alternates a commit hash and the names that commit
        # touched. Only a name is a path, and a path in this repository
        # always has a directory in it.
        if "/" not in line:
            continue
        if line not in changed:
            changed.append(line)
    return changed


def report(root: Path) -> list[str]:
    """The documents whose claim may have gone stale."""
    problems: list[str] = []
    for document in living_documents(root):
        text = document.read_text(encoding="utf-8")
        header = header_of(text)
        if header is None:
            continue
        if header.group("category") != "contract":
            # A `draft` describes a plan, a `snapshot` a day that is over.
            # Only a `contract` claims what the code does.
            continue
        commit = header.group("commit")
        code, _ = git(root, "cat-file", "-e", f"{commit}^{{commit}}")
        if code != 0:
            problems.append(
                f"{document.relative_to(root).as_posix()}: the header names "
                f"commit {commit}, which is not in this repository; nobody can "
                f"look at what the document was checked against"
            )
            continue
        paths = paths_in(text)
        changed = changed_since(root, commit, paths)
        if changed:
            relative = document.relative_to(root).as_posix()
            shown = ", ".join(changed[:5])
            if len(changed) > 5:
                shown += f", and {len(changed) - 5} more"
            problems.append(
                f"{relative}: last checked at {commit} "
                f"({header.group('date')}), but the code it describes has "
                f"changed since: {shown}"
            )
    return problems


def main(argv: list[str]) -> int:
    root = Path(".")
    strict = False
    index = 1
    while index < len(argv):
        argument = argv[index]
        if argument == "--root" and index + 1 < len(argv):
            root = Path(argv[index + 1])
            index += 2
        elif argument == "--strict":
            strict = True
            index += 1
        else:
            print(
                "Usage: check_doc_freshness.py [--root DIRECTORY] [--strict]",
                file=sys.stderr,
            )
            return 2

    if not (root / "docs").is_dir():
        print("docs: directory is missing", file=sys.stderr)
        return 1

    problems = report(root)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        print(
            f"{len(problems)} document(s) may be out of date.",
            file=sys.stderr,
        )
        if strict:
            return 1
    else:
        print("Every contract document is checked against a commit that still exists.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
