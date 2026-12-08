"""Fixtures for the macOS runner contract.

A gate nobody exercises cannot be told apart from a gate that stopped
working, and this one guards a decision that is easy to undo by accident:
writing `macos-latest` back into a workflow is a one-word edit, and the
symptom it causes - a red cross with no log - looks exactly like a broken
build.

So these fixtures cover both directions:

* the approved runner passes, and so do the jobs that are not macOS jobs;
* the refused alias is caught, with the capacity reason in the message;
* an unapproved macOS label is caught, because an alias that is merely
  absent from the list should not pass by accident;
* a macOS job without a timeout is caught;
* a macOS job without a cancellation summary is caught;
* the release publish path is exempt from the timeout and only from that.

They read the workflow files as text. A YAML parser is not available on the
runner and a wrong dependency is worse than a careful reading of a file
whose shape is small and fixed.
"""

from __future__ import annotations

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import check_macos_runners as checker

HEADER = """name: Example
on:
  pull_request:
    branches: [main]

permissions:
  contents: read

jobs:
"""


def workflow(job: str) -> str:
    return HEADER + job


class MacosRunnerContractTest(unittest.TestCase):
    def _check(self, job: str, name: str = "example.yml") -> list[str]:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github/workflows").mkdir(parents=True)
            (root / ".github/workflows" / name).write_text(
                workflow(job), encoding="utf-8"
            )
            return checker.check(root)

    def test_the_approved_runner_passes(self) -> None:
        job = (
            "  build:\n"
            "    runs-on: macos-26-intel\n"
            "    timeout-minutes: 45\n"
            "    steps:\n"
            "      - run: bash tool/ci/summarize_cancellation.sh build\n"
        )
        self.assertEqual(self._check(job), [])

    def test_a_job_that_is_not_a_macos_job_passes(self) -> None:
        # The rule is about the runner, not about the word: a Linux job
        # needs no cancellation summary and no timeout on this account.
        job = (
            "  build:\n"
            "    runs-on: ubuntu-latest\n"
            "    steps:\n"
            "      - run: echo hello\n"
        )
        self.assertEqual(self._check(job), [])

    def test_the_refused_alias_is_caught_with_its_reason(self) -> None:
        job = (
            "  build:\n"
            "    runs-on: macos-latest\n"
            "    timeout-minutes: 45\n"
            "    steps:\n"
            "      - run: bash tool/ci/summarize_cancellation.sh build\n"
        )
        problems = self._check(job)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("macos-latest", problems[0])
        self.assertIn("2026-12-07", problems[0])
        self.assertIn("Apple Silicon", problems[0])

    def test_an_unapproved_macOS_label_is_caught(self) -> None:
        # Not being in the approved list is itself the failure, even when
        # the label has never been seen before.
        job = (
            "  build:\n"
            "    runs-on: macos-99\n"
            "    timeout-minutes: 45\n"
            "    steps:\n"
            "      - run: bash tool/ci/summarize_cancellation.sh build\n"
        )
        problems = self._check(job)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("not an approved macOS runner", problems[0])

    def test_a_macos_job_without_a_timeout_is_caught(self) -> None:
        job = (
            "  build:\n"
            "    runs-on: macos-26-intel\n"
            "    steps:\n"
            "      - run: bash tool/ci/summarize_cancellation.sh build\n"
        )
        problems = self._check(job)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("timeout-minutes", problems[0])

    def test_a_macos_job_without_a_cancellation_summary_is_caught(self) -> None:
        job = (
            "  build:\n"
            "    runs-on: macos-26-intel\n"
            "    timeout-minutes: 45\n"
            "    steps:\n"
            "      - run: echo hello\n"
        )
        problems = self._check(job)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("cancellation summary", problems[0])

    def test_a_matrix_job_is_resolved_before_the_rules_are_applied(self) -> None:
        # A job that takes its runner from a matrix is a macOS job as soon
        # as one of the matrix entries is a macOS runner, whichever shape
        # the matrix writes it in.
        listed = (
            "  build:\n"
            "    runs-on: ${{ matrix.os }}\n"
            "    timeout-minutes: 45\n"
            "    strategy:\n"
            "      matrix:\n"
            "        os: [ubuntu-latest, macos-latest]\n"
            "    steps:\n"
            "      - run: echo hello\n"
        )
        problems = self._check(listed)
        self.assertEqual(len(problems), 2, problems)
        self.assertTrue(any("macos-latest" in problem for problem in problems))
        self.assertTrue(
            any("cancellation summary" in problem for problem in problems)
        )

        included = (
            "  build:\n"
            "    runs-on: ${{ matrix.os }}\n"
            "    timeout-minutes: 45\n"
            "    strategy:\n"
            "      matrix:\n"
            "        include:\n"
            "          - os: macos-latest\n"
            "            target: macos\n"
            "    steps:\n"
            "      - run: echo hello\n"
        )
        problems = self._check(included)
        self.assertTrue(any("macos-latest" in problem for problem in problems))

    def test_the_release_publish_path_is_exempt_from_the_timeout_only(self) -> None:
        # The release path publishes to a tag, so a bounded job would abort
        # a release that merely ran long. It still has to say what a
        # cancellation means.
        job = (
            "  publish:\n"
            "    runs-on: macos-26-intel\n"
            "    steps:\n"
            "      - run: bash tool/ci/summarize_cancellation.sh publish\n"
        )
        self.assertEqual(self._check(job, name="release.yml"), [])

        without_summary = (
            "  publish:\n"
            "    runs-on: macos-26-intel\n"
            "    steps:\n"
            "      - run: echo hello\n"
        )
        problems = self._check(without_summary, name="release.yml")
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("cancellation summary", problems[0])

    def test_the_repository_itself_satisfies_the_contract(self) -> None:
        # The real workflows, not a fixture. A gate that the repository
        # does not pass is a gate that is about to be turned off.
        root = Path(__file__).resolve().parents[2]
        self.assertEqual(checker.check(root), [])


if __name__ == "__main__":
    unittest.main()
