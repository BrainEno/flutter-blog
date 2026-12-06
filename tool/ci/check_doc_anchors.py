#!/usr/bin/env python3
"""Report which document anchors point at finished work and which do not (#445).

The documents anchor a claim on an issue number: `#17` for the Markdown body,
`#23` for the offline publish queue, `#298` for the README split. The number
is the useful part - a reader can go and check it - and it is also the
fragile part. Once an issue is closed the number stops saying whether it
named something that happened or something still waiting, and a reader who
meets `#377` in a document has no way to tell "this shipped" from "this is
next".

That confusion is not hypothetical: this review found `#377` and `#381`
sitting open while their work had already landed, and the only reason to
believe either was to go and read the code.

So this script reads the anchors out of the living documents, asks GitHub
which of them are closed, and reports the lines where the two disagree:

* the issue is closed, but the line reads like open work - the reader is
  sent to a finished thing as if it were pending;
* the issue is open, but the line reads like finished work - the document
  claims a fix that does not exist.

The output is a **report**, not a failure. The point is to make the state
visible while the documents are being written; a gate that went red over a
number whose meaning depends on the state of an issue on another site would
be a gate people learn to ignore. Pass `--strict` to turn the report into a
failure, which is what a repository that wants the rule enforced would use.

The GitHub state comes from `gh`, so the script needs the same access the
review had. `--states` takes a JSON file instead, which is what the
self-test uses and what a caller without network access can pass.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

# `#123` - an issue anchor. A pull-request reference is written as a markdown
# link (`[#66](...)`) and is skipped: the issue and the pull request are
# different things, the documents use both, and "this PR never merged" says
# nothing about the state of an issue.
ANCHOR = re.compile(r'(?<![\w/])(?<!\[)#(\d{1,4})\b')

# How much of the line around the anchor decides whether the anchor reads as
# finished or pending. A table row can carry a finished anchor and a pending
# one at the same time ("#99 已补 … 仍未覆盖的是 … (#104)"), and reading the
# whole line would put both in the same bucket.
NEIGHBOURHOOD = 40

# Words that say the anchor names something that already happened.
FINISHED = re.compile(
    r'已关闭|已落地|已完成|已实现|已移除|已删除|已修复|已废弃|已退役|已并入'
    r'|已收敛|已接入|已支持|已统一|已清理|已迁移|已升级|已替换|已补|已做'
    r'|已建|已改为|closed|done|landed|shipped|complete'
)

# Words that say the anchor names something still waiting.
PENDING = re.compile(
    r'进行中|待办|仍待|尚未|未完成|延后|待做|待补|待接入|待部署|未验证'
    r'|未合并|未实现|仍需|还需要|仍未|仍缺|仍无'
    r'|in progress|pending|todo|not yet|still (?:waiting|open|pending|missing)'
    r'|remains? to be|not done|not implemented|not merged|not landed'
)


def living_documents(root: Path) -> list[Path]:
    """The documents a reader is expected to act on.

    Archived snapshots are excluded: a snapshot records what was true on a
    day, and the issue numbers in it meant what they meant then.
    """
    docs = root / "docs"
    if not docs.is_dir():
        return []
    archive = docs / "archive"
    found = [
        path
        for path in sorted(docs.rglob("*.md"))
        if archive not in path.parents
    ]
    readme = root / "README.md"
    if readme.is_file():
        found.append(readme)
    agents = root / "AGENTS.md"
    if agents.is_file():
        found.append(agents)
    return found


def anchors_in(root: Path) -> list[tuple[Path, int, int, str, int]]:
    """Every issue anchor in the living documents.

    Returns (document, line number, issue number, the line itself, and where
    the anchor sits in the line).
    """
    found: list[tuple[Path, int, int, str, int]] = []
    for document in living_documents(root):
        text = document.read_text(encoding="utf-8")
        for number, line in enumerate(text.splitlines(), start=1):
            for match in ANCHOR.finditer(line):
                found.append(
                    (document, number, int(match.group(1)), line, match.start())
                )
    return found


def classify(line: str, at: int) -> str:
    """Whether the anchor reads as finished work, pending work, or neither.

    The decision is made on the text around the anchor rather than on the
    whole line, so a row that says "#99 已补 … 仍未覆盖 … (#104)" gives each
    anchor its own reading.
    """
    start = max(0, at - NEIGHBOURHOOD)
    end = min(len(line), at + NEIGHBOURHOOD)
    window = line[start:end]
    if FINISHED.search(window):
        return "finished"
    if PENDING.search(window):
        return "pending"
    return "neutral"


def findings(
    anchors: list[tuple[Path, int, int, str, int]],
    states: dict[int, str],
    root: Path,
) -> list[str]:
    """The lines where the document and the issue disagree.

    A line that says nothing about status is left alone: plenty of anchors
    are in a heading or a table of contents, where the status is not the
    point of the mention.
    """
    problems: list[str] = []
    for document, number, issue, line, at in anchors:
        state = states.get(issue)
        if state is None:
            continue
        reading = classify(line, at)
        relative = document.relative_to(root).as_posix()
        if state == "closed" and reading == "pending":
            problems.append(
                f"{relative}:{number}: #{issue} is closed, but the line reads "
                f"like pending work: {line.strip()}"
            )
        elif state == "open" and reading == "finished":
            problems.append(
                f"{relative}:{number}: #{issue} is still open, but the line "
                f"reads like finished work: {line.strip()}"
            )
    return problems


def states_from_gh(numbers: set[int], repository: str) -> dict[int, str]:
    """Ask GitHub which of the issues are closed.

    A number that cannot be looked up is left out of the result rather than
    guessed at: the script reports what it knows. A pull request is left out
    as well - "this PR never merged" is a fact about the PR, and says
    nothing about the issue it was working on.
    """
    if not numbers:
        return {}
    states: dict[int, str] = {}
    for number in sorted(numbers):
        result = subprocess.run(
            [
                "gh",
                "api",
                f"repos/{repository}/issues/{number}",
                "--jq",
                '.state + " " + (if .pull_request then "pull" else "issue" end)',
            ],
            check=False,
            capture_output=True,
            text=True,
        )
        answer = result.stdout.strip()
        if result.returncode != 0:
            continue
        parts = answer.split()
        if len(parts) != 2:
            continue
        state, kind = parts
        if kind == "issue" and state in {"open", "closed"}:
            states[number] = state
    return states


def load_states(path: Path) -> dict[int, str]:
    """Read a JSON file of issue states: `{"23": "closed"}`."""
    raw = json.loads(path.read_text(encoding="utf-8"))
    states: dict[int, str] = {}
    for key, value in raw.items():
        try:
            number = int(key)
        except (TypeError, ValueError):
            continue
        if value in {"open", "closed"}:
            states[number] = value
    return states


def repository_of(root: Path) -> str:
    """The GitHub repository, read out of the git remote."""
    remote = subprocess.run(
        ["git", "remote", "get-url", "origin"],
        check=False,
        capture_output=True,
        text=True,
        cwd=root,
    )
    url = remote.stdout.strip()
    if not url:
        return ""
    url = url.removesuffix(".git")
    if url.startswith("git@github.com:"):
        return url.removeprefix("git@github.com:")
    if "github.com/" in url:
        return url.split("github.com/", 1)[1].strip("/")
    return ""


def main(argv: list[str]) -> int:
    root = Path(".")
    strict = False
    states_file: Path | None = None
    index = 1
    while index < len(argv):
        argument = argv[index]
        if argument == "--root" and index + 1 < len(argv):
            root = Path(argv[index + 1])
            index += 2
        elif argument == "--states" and index + 1 < len(argv):
            states_file = Path(argv[index + 1])
            index += 2
        elif argument == "--strict":
            strict = True
            index += 1
        else:
            print(
                "Usage: check_doc_anchors.py [--root DIRECTORY] "
                "[--states FILE] [--strict]",
                file=sys.stderr,
            )
            return 2

    if not (root / "docs").is_dir():
        print("docs: directory is missing", file=sys.stderr)
        return 1

    anchors = anchors_in(root)
    numbers = {issue for _, _, issue, _, _ in anchors}
    if states_file is not None:
        states = load_states(states_file)
    else:
        repository = repository_of(root)
        if not repository:
            print(
                "skipped: could not read the GitHub repository from the git "
                "remote; pass --states FILE with the issue states instead",
                file=sys.stderr,
            )
            return 0
        states = states_from_gh(numbers, repository)
        if not states and numbers:
            # No state could be looked up - the token is missing, the network
            # is unavailable, or `gh` is not installed. A report that cannot
            # report is not a failure: the point of the script is to make the
            # state visible, and the states are visible on the site.
            print(
                f"skipped: none of the {len(numbers)} issue state(s) could be "
                f"looked up; the anchors were not checked",
                file=sys.stderr,
            )
            return 0

    problems = findings(anchors, states, root)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        print(
            f"{len(problems)} anchor(s) read differently from the issue they "
            f"point at.",
            file=sys.stderr,
        )
        if strict:
            return 1
    else:
        print(
            f"{len(anchors)} anchor(s) checked against "
            f"{len(states)} issue state(s); they agree."
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
