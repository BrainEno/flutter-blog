"""Fixtures for the contract between the two golden workflows.

The structural goldens are read by one workflow and written by another, and
the two halves only make sense together:

* `ci.yml` compares. It must hold no token that can rewrite the baselines
  it is judging - otherwise the gate that says "this baseline is correct"
  is the same thing that decides what the baseline is.
* `update-goldens.yml` writes. It is the only workflow in this repository
  that may hold `contents: write`, and it has to be manual: a push to
  somebody's branch is a side effect on work they did not ask for.
* The write is followed by a check of the commit the write produced. A
  green run of the commit *before* the write says nothing about it.

These fixtures read the workflow files as text. A YAML parser is not
available on the runner and a wrong dependency is worse than a careful
reading of a file whose shape is small and fixed.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CI = ROOT / ".github/workflows/ci.yml"
UPDATE = ROOT / ".github/workflows/update-goldens.yml"


def job_block(text: str, job: str) -> str:
    """The text of one job, from its key to the next job."""
    lines = text.split("\n")
    start = None
    for index, line in enumerate(lines):
        if re.match(rf"^  {re.escape(job)}:\s*$", line):
            start = index
            break
    if start is None:
        raise AssertionError(f"the workflow has no job named {job}")
    end = len(lines)
    for index in range(start + 1, len(lines)):
        if re.match(r"^  [A-Za-z0-9_-]+:\s*$", lines[index]):
            end = index
            break
    return "\n".join(lines[start:end])


class GoldenWorkflowContractTest(unittest.TestCase):
    """The contract between the read-only gate and the manual writer."""

    def test_the_comparing_job_holds_no_token_that_can_rewrite(self) -> None:
        # The whole point of the split. A gate that can rewrite what it
        # judges is not a gate.
        job = job_block(CI.read_text(encoding="utf-8"), "structural-goldens")

        self.assertIn("contents: read", job)
        self.assertNotIn("contents: write", job)
        self.assertNotIn("git push", job)
        self.assertNotIn("GOLDEN_UPDATE=true", job)
        self.assertNotIn("git commit", job)

    def test_the_comparing_job_runs_the_strict_comparison(self) -> None:
        # Strict means a missing baseline is a failure, not a silence.
        job = job_block(CI.read_text(encoding="utf-8"), "structural-goldens")

        self.assertIn("--dart-define=GOLDEN_STRICT=true", job)

    def test_only_the_updater_pushes_commits_to_a_branch(self) -> None:
        # One writer. A second one is a second set of eyes nobody is
        # watching.
        #
        # The check is on the push, not on the permission: `release.yml`
        # legitimately holds `contents: write` because creating a release
        # needs it. What must be unique is the ability to put a commit on
        # somebody's branch.
        pushers = []
        for workflow in sorted((ROOT / ".github/workflows").glob("*.yml")):
            text = workflow.read_text(encoding="utf-8")
            if re.search(r"git push\b", text):
                pushers.append(workflow.name)

        self.assertEqual(pushers, ["update-goldens.yml"])

    def test_the_updater_is_manual(self) -> None:
        text = UPDATE.read_text(encoding="utf-8")

        self.assertIn("workflow_dispatch:", text)
        self.assertNotIn("pull_request:", text)
        self.assertNotIn("push:", text)
        self.assertNotIn("pull_request_target:", text)

    def test_the_updater_has_the_three_stages_in_order(self) -> None:
        text = UPDATE.read_text(encoding="utf-8")

        for stage in ("record-baselines", "update-baselines", "verify-baselines"):
            self.assertIn(f"  {stage}:", text)
        self.assertLess(
            text.index("  record-baselines:"),
            text.index("  update-baselines:"),
        )
        self.assertLess(
            text.index("  update-baselines:"),
            text.index("  verify-baselines:"),
        )
        # Each stage waits for the one before it, so the write cannot
        # happen before the recording and the check cannot happen before
        # the write.
        self.assertIn("needs: record-baselines", text)
        self.assertIn("needs: update-baselines", text)

    def test_only_the_update_stage_holds_the_write_token(self) -> None:
        text = UPDATE.read_text(encoding="utf-8")

        self.assertIn("contents: write", job_block(text, "update-baselines"))
        self.assertNotIn("contents: write", job_block(text, "record-baselines"))
        self.assertNotIn("contents: write", job_block(text, "verify-baselines"))

    def test_the_recording_stage_reads_the_head_after_the_checkout(self) -> None:
        # A runner that has not checked anything out has no HEAD: the
        # command that names the commit fails, and the commit is what the
        # next stage trusts.
        job = job_block(UPDATE.read_text(encoding="utf-8"), "record-baselines")

        self.assertLess(job.index("actions/checkout@"), job.index("git rev-parse HEAD"))

    def test_the_update_stage_refuses_to_write_onto_a_moved_branch(self) -> None:
        job = job_block(UPDATE.read_text(encoding="utf-8"), "update-baselines")

        self.assertIn("RECORDED_SHA", job)
        self.assertIn("The branch moved", job)
        # And it fails rather than warning: a baseline written onto a
        # commit nobody looked at is worse than no baseline at all.
        self.assertIn("exit 1", job)

    def test_the_write_is_not_allowed_to_fail_softly(self) -> None:
        # The old write-back turned a rejected push into a warning. A
        # write that did not happen, reported as a success, is the failure
        # mode this workflow was written to remove.
        job = job_block(UPDATE.read_text(encoding="utf-8"), "update-baselines")

        self.assertNotIn("continue-on-error", job)
        self.assertIn("::error::The recorded baselines could not be pushed", job)

    def test_the_verification_stage_waits_for_the_new_commit(self) -> None:
        job = job_block(UPDATE.read_text(encoding="utf-8"), "verify-baselines")

        self.assertIn("check_ci_success.py", job)
        self.assertIn("--sha", job)
        self.assertIn("NEW_SHA", job)
        # The commit it waits for is the one the write produced.
        self.assertIn("needs.update-baselines.outputs.sha", job)
        self.assertNotIn("continue-on-error", job)

    def test_the_updater_has_a_time_bound_on_every_job(self) -> None:
        # A job that can wedge holds a check open for hours, and a check
        # that is open for hours is a check that says nothing.
        text = UPDATE.read_text(encoding="utf-8")

        for job in ("record-baselines", "update-baselines", "verify-baselines"):
            self.assertIn(
                "timeout-minutes:",
                job_block(text, job),
                f"{job} has no timeout",
            )

    def test_the_updater_does_not_cancel_a_run_that_is_halfway(self) -> None:
        # A half-written baseline is worse than a stale one.
        text = UPDATE.read_text(encoding="utf-8")

        self.assertIn("cancel-in-progress: false", text)

    def test_the_update_stage_checks_the_baselines_against_the_screens(self) -> None:
        # A baseline for a screen that does not exist is evidence of
        # nothing, and a screen with no baseline is a gate that fails on a
        # screen nobody recorded. The two sets are compared against the
        # manifest rather than against each other, so a missing baseline
        # cannot agree with a missing screen.
        job = job_block(UPDATE.read_text(encoding="utf-8"), "update-baselines")

        self.assertIn("structural_golden_screens.dart", job)
        self.assertIn("not the same set", job)
        self.assertIn("exit 1", job)

    def test_the_recording_stage_reproduces_itself(self) -> None:
        # A capture that comes out differently the second time is a flaky
        # capture, and a flaky baseline is a gate that goes red for a
        # reason nobody can act on. Catching it here is better than
        # catching it later by whoever pulls.
        job = job_block(UPDATE.read_text(encoding="utf-8"), "record-baselines")

        self.assertIn("--dart-define=GOLDEN_UPDATE=true", job)
        self.assertIn("--dart-define=GOLDEN_STRICT=true", job)

    def test_the_recorded_baselines_are_uploaded_as_an_artifact(self) -> None:
        # The update job cannot write what it never received.
        job = job_block(UPDATE.read_text(encoding="utf-8"), "record-baselines")

        self.assertIn("upload-artifact@", job)
        self.assertIn("test/goldens/*.structure.txt", job)
        self.assertIn("if-no-files-found: error", job)

    def test_the_update_stage_copies_by_name_rather_than_guessing_a_layout(self) -> None:
        # Where the download puts the files depends on how the upload
        # matched them, so the copy finds them by name.
        job = job_block(UPDATE.read_text(encoding="utf-8"), "update-baselines")

        self.assertIn("find recorded -name '*.structure.txt'", job)
        self.assertIn("basename", job)


if __name__ == "__main__":
    unittest.main()
