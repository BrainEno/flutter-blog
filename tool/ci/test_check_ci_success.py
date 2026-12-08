"""Fixtures for the commit-scoped CI checker.

The checker exists because of a specific mistake: a green run of the commit
*before* a write was treated as proof that the commit the write produced was
good. These fixtures pin the rules that make that impossible - the run must
be the run of the named commit, and a run that failed is a failure even when
another run of the same commit succeeded.

The runs are fed in through `--runs`, so the fixtures need no network and no
GitHub token: the file is the state the API would have returned.
"""

from __future__ import annotations

import json
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

SCRIPT = Path(__file__).with_name("check_ci_success.py")

OLD = "1111111111111111111111111111111111111111"
NEW = "2222222222222222222222222222222222222222"


def run(
    *arguments: str, runs: list[dict] | None = None
) -> subprocess.CompletedProcess[str]:
    """The checker, with the GitHub state given as a file."""
    with TemporaryDirectory() as directory:
        path = Path(directory) / "runs.json"
        path.write_text(json.dumps(runs or []), encoding="utf-8")
        return subprocess.run(
            [
                sys.executable,
                str(SCRIPT),
                "--runs",
                str(path),
                *arguments,
            ],
            check=False,
            capture_output=True,
            text=True,
        )


def a_run(
    identifier: int,
    sha: str,
    status: str,
    conclusion: str = "",
    event: str = "workflow_dispatch",
    name: str = "CI",
    path: str = ".github/workflows/ci.yml",
) -> dict:
    return {
        "id": str(identifier),
        "head_sha": sha,
        "status": status,
        "conclusion": conclusion,
        "event": event,
        "name": name,
        "path": path,
        "url": f"https://github.com/BrainEno/flutter-blog/actions/runs/{identifier}",
    }


class CheckCiSuccessTest(unittest.TestCase):
    """The rules the checker enforces, one fixture each."""

    def test_a_green_run_of_the_commit_passes(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "completed", "success")],
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("succeeded", result.stdout)

    def test_the_sha_is_required(self) -> None:
        # A check that cannot say which commit it means has nothing to
        # check, so it refuses rather than guessing.
        result = run("--timeout", "0")

        self.assertEqual(result.returncode, 2)
        self.assertIn("--sha is required", result.stderr)

    def test_a_green_run_of_another_commit_is_not_a_pass(self) -> None:
        # This is the mistake the script exists to prevent: the commit
        # before the write was green, the commit the write produced was
        # never judged.
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[a_run(2, OLD, "completed", "success")],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("no workflow run has judged the commit", result.stdout)

    def test_a_failed_run_of_the_commit_is_a_failure(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "completed", "failure")],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("concluded 'failure'", result.stdout)

    def test_a_cancelled_run_of_the_commit_is_a_failure(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "completed", "cancelled")],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("concluded 'cancelled'", result.stdout)

    def test_a_green_run_does_not_rescue_a_failed_one(self) -> None:
        # Two runs of the same commit: the older one failed, the newer one
        # succeeded. The newest judgement is the one that counts, so this
        # passes - and the fixture below is the one that matters, where the
        # newest run is the failed one.
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[
                a_run(2, NEW, "completed", "success"),
                a_run(3, NEW, "completed", "failure"),
            ],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("concluded 'failure'", result.stdout)

    def test_a_run_of_another_event_is_not_the_run_that_was_asked_for(self) -> None:
        # The dispatched run and a run the push triggered are two different
        # judgements of the same commit. Only the dispatched one is the one
        # being waited on.
        result = run(
            "--sha",
            NEW,
            "--event",
            "workflow_dispatch",
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "completed", "success", event="push")],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("no workflow run has judged the commit", result.stdout)

    def test_the_event_that_was_asked_for_is_the_one_that_counts(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--event",
            "workflow_dispatch",
            "--timeout",
            "0",
            runs=[
                a_run(2, NEW, "completed", "failure", event="push"),
                a_run(3, NEW, "completed", "success", event="workflow_dispatch"),
            ],
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_run_of_another_workflow_is_not_the_run_that_was_asked_for(self) -> None:
        # One commit is judged by several workflows. A commit that was green
        # in one workflow and red in another is not simply green, so the
        # caller has to be able to say which workflow it is waiting for.
        result = run(
            "--sha",
            NEW,
            "--workflow",
            "ci.yml",
            "--timeout",
            "0",
            runs=[
                a_run(
                    2,
                    NEW,
                    "completed",
                    "success",
                    name="Local development scripts",
                    path=".github/workflows/local-scripts.yml",
                )
            ],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("no workflow run has judged the commit", result.stdout)

    def test_the_workflow_can_be_named_by_its_title(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--workflow",
            "CI",
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "completed", "success")],
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_the_workflow_filter_picks_the_run_that_was_asked_for(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--workflow",
            "ci.yml",
            "--timeout",
            "0",
            runs=[
                a_run(
                    2,
                    NEW,
                    "completed",
                    "failure",
                    name="Local development scripts",
                    path=".github/workflows/local-scripts.yml",
                ),
                a_run(3, NEW, "completed", "success"),
            ],
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_run_that_has_not_finished_is_waited_for(self) -> None:
        # A timeout is a failure, not a pass: a run that never finished has
        # not said the commit is good.
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "in_progress")],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("gave up after", result.stdout)

    def test_an_unknown_state_is_a_failure_rather_than_a_pass(self) -> None:
        result = run(
            "--sha",
            NEW,
            "--timeout",
            "0",
            runs=[a_run(2, NEW, "something-new")],
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("unknown state", result.stdout)

    def test_the_repository_is_read_out_of_the_git_remote(self) -> None:
        # The caller usually does not know the repository's slug, and the
        # remote is where it is written down.
        with TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(
                ["git", "init", "-q"],
                check=True,
                capture_output=True,
                cwd=root,
            )
            subprocess.run(
                [
                    "git",
                    "remote",
                    "add",
                    "origin",
                    "git@github.com:BrainEno/flutter-blog.git",
                ],
                check=True,
                capture_output=True,
                cwd=root,
            )
            result = subprocess.run(
                [
                    sys.executable,
                    "-c",
                    "import sys; sys.path.insert(0, %r); import check_ci_success;"
                    " print(check_ci_success.repository_of(%r))"
                    % (str(SCRIPT.parent), str(root)),
                ],
                check=False,
                capture_output=True,
                text=True,
            )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "BrainEno/flutter-blog")


if __name__ == "__main__":
    unittest.main()
