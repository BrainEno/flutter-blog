#!/usr/bin/env python3
"""Wait for the CI run of one commit to succeed, and fail if it does not.

The workflow that records the structural baselines writes them back to a
branch, and that write is a commit like any other: it can be wrong, and it
has to be checked like any other. A green check on the commit *before* the
write says nothing about the commit the write produced, so treating it as
proof is the mistake this script exists to prevent.

The rules the script enforces:

* the run that is waited for is the run of **the commit that was pushed**,
  matched on the commit SHA, never on the branch and never on "the latest
  run";
* the event is matched too, when the caller says which one it dispatched,
  so a `push` run of the same commit cannot be mistaken for the dispatched
  one;
* a run that failed, was cancelled or never finished is a failure. There
  is no "the other one was green" fallback;
* a run that has not finished yet is waited for, up to a timeout, and a
  timeout is a failure rather than a pass.

The commit SHA is not optional and has no default: a caller that cannot say
which commit it means has nothing to check.

The GitHub state comes from `gh`, so the script needs the same access the
review had. `--runs` takes a JSON file instead, which is what the self-test
uses and what a caller without network access can pass.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

# The states a run is in before it finishes. `queued` and `in_progress` mean
# "still going", which is a reason to wait rather than to pass.
IN_PROGRESS = {"queued", "in_progress", "waiting", "pending", "requested"}


def runs_from_gh(
    repository: str, sha: str, event: str, workflow: str
) -> tuple[list[dict], str]:
    """The workflow runs of one commit, newest first.

    The commit SHA is the filter, not the branch: a branch can have several
    runs, and the one that judged the commit is the one whose `head_sha` is
    that commit. The event is filtered on the GitHub side when the caller
    says which event it is waiting for, and the result is filtered again
    here, so a run of another event can never be counted as this one.

    The workflow is filtered here rather than on the GitHub side, because
    one commit can be judged by several workflows and the caller usually
    means one of them: a commit that was green in the CI workflow and red
    in another is not simply green.

    The second element of the pair is what went wrong, if anything. A
    caller that cannot read the state has to be able to say so, rather than
    wait out the timeout on a query that never worked.
    """
    query = f"repos/{repository}/actions/runs?head_sha={sha}&per_page=100"
    if event:
        query += f"&event={event}"
    result = subprocess.run(
        [
            "gh",
            "api",
            query,
            "--jq",
            ".workflow_runs[] | [.id, .head_sha, .status, (.conclusion // \"\"), "
            "(.event // \"\"), (.name // \"\"), (.path // \"\"), "
            "(.html_url // \"\")] | @tsv",
        ],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return [], (result.stderr or result.stdout).strip()
    runs: list[dict] = []
    for line in result.stdout.splitlines():
        parts = line.split("\t")
        if len(parts) != 8:
            continue
        identifier, head_sha, status, conclusion, run_event, name, path, url = parts
        runs.append(
            {
                "id": identifier,
                "head_sha": head_sha,
                "status": status,
                "conclusion": conclusion,
                "event": run_event,
                "name": name,
                "path": path,
                "url": url,
            }
        )
    return runs, ""


def load_runs(path: Path) -> list[dict]:
    """Read the runs from a JSON file: a list of run objects."""
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, list):
        raise ValueError("the runs file must hold a list of runs")
    return [run for run in raw if isinstance(run, dict)]


def runs_for(
    runs: list[dict], sha: str, event: str, workflow: str
) -> list[dict]:
    """The runs that judged this commit, newest first.

    A run whose `head_sha` is a different commit is not evidence about this
    one, whatever its conclusion says. A run of a different event is not the
    run that was asked for either: the dispatched run and a run the push
    happened to trigger are two different judgements of the same commit,
    and only one of them is the one being waited on.

    The workflow filter is the same kind of narrowing: the caller says
    which workflow's judgement it is waiting for, and the run of another
    workflow on the same commit is somebody else's verdict.
    """
    relevant = [
        run
        for run in runs
        if run.get("head_sha") == sha
        and (not event or run.get("event") == event)
        and (not workflow or _matches_workflow(run, workflow))
    ]
    relevant.sort(key=lambda run: _numeric_id(run.get("id")), reverse=True)
    return relevant


def _matches_workflow(run: dict, workflow: str) -> bool:
    """Whether a run is the one of the named workflow.

    The name can be the file it lives in (`ci.yml`) or the title it
    carries (`CI`), because callers know it by one or the other and
    neither spelling is wrong.
    """
    path = run.get("path") or ""
    name = run.get("name") or ""
    wanted = workflow.strip()
    if path.endswith(f"/{wanted}") or path == wanted:
        return True
    return name == wanted


def _numeric_id(value: object) -> int:
    """The run id as a number, so the newest run sorts first."""
    try:
        return int(str(value))
    except (TypeError, ValueError):
        return -1


def verdict(
    runs: list[dict], sha: str, event: str, workflow: str
) -> tuple[str, str]:
    """What the runs say about this commit.

    Returns a pair: a state (`passed`, `failed`, `running` or `absent`) and
    a message that says which run it was talking about.

    The newest run for the commit is the one that is judged. A re-dispatch
    supersedes the run before it, and a run that has been re-run is judged
    by its latest attempt.
    """
    relevant = runs_for(runs, sha, event, workflow)
    if not relevant:
        wanted = ""
        if event:
            wanted += f" the {event} run"
        if workflow:
            wanted += f" of {workflow}"
        return "absent", f"no workflow run has judged the commit {sha}{wanted}"

    run = relevant[0]
    identifier = run.get("id")
    status = run.get("status")
    conclusion = run.get("conclusion") or "unknown"
    url = run.get("url") or "no URL"
    name = run.get("name") or "workflow"

    if status in IN_PROGRESS:
        return "running", f"the run {identifier} ({name}) of commit {sha} is {status}"
    if status == "completed":
        if conclusion == "success":
            return "passed", f"the run {identifier} ({name}) of commit {sha} succeeded ({url})"
        return (
            "failed",
            f"the run {identifier} ({name}) of commit {sha} concluded "
            f"'{conclusion}' ({url})",
        )
    return (
        "failed",
        f"the run {identifier} ({name}) of commit {sha} is in the unknown "
        f"state '{status}' ({url})",
    )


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


def wait_for_success(
    sha: str,
    repository: str,
    timeout: int,
    interval: int,
    event: str,
    workflow: str,
    runs_file: Path | None = None,
) -> tuple[int, str]:
    """Wait for the commit's run to finish, and report what it concluded."""
    deadline = time.monotonic() + timeout
    while True:
        problem = ""
        if runs_file is not None:
            runs = load_runs(runs_file)
        else:
            runs, problem = runs_from_gh(repository, sha, event, workflow)
        if problem:
            # The state could not be read. That is not "no run yet": it is
            # a query that failed, and it is reported as such.
            return 1, f"could not read the state of the runs: {problem}"
        state, message = verdict(runs, sha, event, workflow)
        if state == "passed":
            return 0, message
        if state == "failed":
            return 1, message
        if time.monotonic() >= deadline:
            return 1, f"{message}; gave up after {timeout}s"
        time.sleep(min(interval, max(1, deadline - time.monotonic())))


def main(argv: list[str]) -> int:
    root = Path(".")
    sha = ""
    event = ""
    workflow = ""
    timeout = 3600
    interval = 30
    runs_file: Path | None = None
    repository = ""
    index = 1
    while index < len(argv):
        argument = argv[index]
        if argument == "--root" and index + 1 < len(argv):
            root = Path(argv[index + 1])
            index += 2
        elif argument == "--sha" and index + 1 < len(argv):
            sha = argv[index + 1]
            index += 2
        elif argument == "--event" and index + 1 < len(argv):
            event = argv[index + 1]
            index += 2
        elif argument == "--workflow" and index + 1 < len(argv):
            workflow = argv[index + 1]
            index += 2
        elif argument == "--timeout" and index + 1 < len(argv):
            timeout = int(argv[index + 1])
            index += 2
        elif argument == "--interval" and index + 1 < len(argv):
            interval = int(argv[index + 1])
            index += 2
        elif argument == "--runs" and index + 1 < len(argv):
            runs_file = Path(argv[index + 1])
            index += 2
        elif argument == "--repository" and index + 1 < len(argv):
            repository = argv[index + 1]
            index += 2
        else:
            print(
                "Usage: check_ci_success.py --sha COMMIT [--event EVENT] "
                "[--workflow WORKFLOW] [--timeout SECONDS] [--interval SECONDS] "
                "[--repository OWNER/REPO] [--runs FILE]",
                file=sys.stderr,
            )
            return 2

    if not sha:
        print(
            "check_ci_success.py: --sha is required. A check that cannot say "
            "which commit it means has nothing to check.",
            file=sys.stderr,
        )
        return 2

    if runs_file is None:
        if not repository:
            repository = repository_of(root)
        if not repository:
            print(
                "skipped: could not read the GitHub repository from the git "
                "remote; pass --repository OWNER/REPO or --runs FILE",
                file=sys.stderr,
            )
            return 1
        if shutil.which("gh") is None:
            print(
                "check_ci_success.py: `gh` is not on the PATH, so the state of "
                "the run cannot be read",
                file=sys.stderr,
            )
            return 1

    code, message = wait_for_success(
        sha, repository, timeout, interval, event, workflow, runs_file
    )
    print(message)
    return code


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
