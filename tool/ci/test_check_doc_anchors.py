"""Fixtures for the document-anchor report (#445)."""

from __future__ import annotations

import json
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory


SCRIPT = Path(__file__).with_name("check_doc_anchors.py")
STATUS = "> 状态：active ｜ 类别：contract ｜ 最后核对：2026-12-06 @ fixture\n"


class DocumentAnchorReportTest(unittest.TestCase):
    """An issue number in a document stops saying what it points at.

    Once an issue is closed, `#377` in a sentence reads the same whether it
    names a shipped fix or work still waiting. This review found both
    `#377` and `#381` sitting open while their work had already landed, and
    the only way to believe either was to go and read the code.
    """

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs").mkdir()
        self.write("README.md", "# Project\n")
        self.write("docs/README.md", f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n")
        self.write("docs/guide.md", f"# Guide\n\n{STATUS}\nNothing here.\n")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self, states: dict[str, str], *extra: str) -> subprocess.CompletedProcess[str]:
        states_file = self.root / "states.json"
        states_file.write_text(json.dumps(states), encoding="utf-8")
        return subprocess.run(
            [
                sys.executable,
                str(SCRIPT),
                "--root",
                str(self.root),
                "--states",
                str(states_file),
                *extra,
            ],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_a_closed_issue_read_as_pending_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The publish queue is still waiting on the server (#23).\n",
        )

        result = self.run_check({"23": "closed"})

        self.assertIn("#23 is closed", result.stderr)
        self.assertIn("reads like pending work", result.stderr)

    def test_an_open_issue_read_as_finished_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The taxonomy screen has landed (#381).\n",
        )

        result = self.run_check({"381": "open"})

        self.assertIn("#381 is still open", result.stderr)
        self.assertIn("reads like finished work", result.stderr)

    def test_a_line_that_says_nothing_about_status_is_left_alone(self) -> None:
        # Plenty of anchors sit in a heading or a table of contents, where
        # the state is not the point of the mention.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "See the original discussion (#23) for the background.\n",
        )

        result = self.run_check({"23": "closed"})

        self.assertEqual(result.stderr, "")

    def test_a_pull_request_link_is_not_an_issue_anchor(self) -> None:
        # "this PR never merged" is a fact about the PR. It says nothing
        # about the state of the issue it was working on.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The unreleased [#66](https://github.com/BrainEno/flutter-blog/pull/66) "
            "is not on main.\n",
        )

        result = self.run_check({"66": "open"})

        self.assertEqual(result.stderr, "")

    def test_two_anchors_on_one_line_are_read_separately(self) -> None:
        # A table row can carry a finished anchor and a pending one at the
        # same time; reading the whole line would put both in one bucket.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The intent gate has landed (#99), but the write path is still "
            "open (#104).\n",
        )

        result = self.run_check({"99": "closed", "104": "open"})

        self.assertEqual(result.stderr, "")

    def test_the_report_does_not_fail_the_build(self) -> None:
        # The point is to make the state visible while a document is being
        # written. A gate that went red over a number whose meaning depends
        # on the state of an issue on another site is a gate people learn to
        # ignore.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The publish queue is still waiting on the server (#23).\n",
        )

        result = self.run_check({"23": "closed"})

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("1 anchor(s) read differently", result.stderr)

    def test_strict_turns_the_report_into_a_failure(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The publish queue is still waiting on the server (#23).\n",
        )

        result = self.run_check({"23": "closed"}, "--strict")

        self.assertEqual(result.returncode, 1)

    def test_an_archived_snapshot_is_not_checked(self) -> None:
        # A snapshot records what was true on a day, and the numbers in it
        # meant what they meant then.
        (self.root / "docs" / "archive").mkdir()
        self.write(
            "docs/archive/old.md",
            f"# Old\n\n> 状态：archived ｜ 类别：snapshot ｜ 最后核对：2026-11-01 @ old\n\n"
            "The publish queue is still waiting on the server (#23).\n",
        )

        result = self.run_check({"23": "closed"})

        self.assertEqual(result.stderr, "")


if __name__ == "__main__":
    unittest.main()
