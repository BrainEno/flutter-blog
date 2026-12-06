"""Fixtures for the document-freshness report (#441)."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory


SCRIPT = Path(__file__).with_name("check_doc_freshness.py")


class DocumentFreshnessReportTest(unittest.TestCase):
    """A document that says it was checked, against the code it describes.

    `docs/troubleshooting.md` carried "last checked 2026-12-03" while the
    workflow names inside it had been wrong since 2026-12-01. The date is
    maintained by hand, so it can lie; the commit in the header can be
    checked.
    """

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs").mkdir()
        (self.root / "lib").mkdir()
        self.git("init", "-q")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "user.name", "Fixture")
        self.write("lib/example.dart", "void main() {}\n")
        self.write("docs/README.md", "# Docs\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "first")
        self.base = self.git("rev-parse", "HEAD").stdout.strip()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def git(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["git", *arguments],
            check=False,
            capture_output=True,
            text=True,
            cwd=self.root,
        )

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def header(self, commit: str, date: str = "2026-12-06") -> str:
        return (
            "> 状态：active ｜ 类别：contract ｜ "
            f"最后核对：{date} @ {commit}\n"
        )

    def run_check(self, *extra: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--root", str(self.root), *extra],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_a_document_whose_code_changed_since_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{self.header(self.base)}\n"
            "The implementation is `lib/example.dart`.\n",
        )
        self.write("lib/example.dart", "void main() { print('changed'); }\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "changed the code")

        result = self.run_check()

        self.assertIn("docs/guide.md", result.stderr)
        self.assertIn("has changed since", result.stderr)
        self.assertIn("lib/example.dart", result.stderr)

    def test_a_document_whose_code_has_not_moved_is_not_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{self.header(self.base)}\n"
            "The implementation is `lib/example.dart`.\n",
        )
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "only the document")

        result = self.run_check()

        self.assertEqual(result.stderr, "")

    def test_a_header_naming_a_commit_that_does_not_exist_is_reported(self) -> None:
        # Two documents carry a hash that is not an object in this
        # repository: nobody can look at what they were checked against.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{self.header('0123456789abcdef')}\n"
            "The implementation is `lib/example.dart`.\n",
        )

        result = self.run_check()

        self.assertIn("is not in this repository", result.stderr)

    def test_a_draft_document_is_not_checked(self) -> None:
        # A draft describes a plan, and the plan is allowed to be ahead of
        # the code.
        self.write(
            "docs/guide.md",
            "> 状态：draft ｜ 类别：draft ｜ "
            f"最后核对：2026-12-06 @ {self.base}\n\n"
            "The implementation is `lib/example.dart`.\n",
        )
        self.write("lib/example.dart", "void main() { print('changed'); }\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "changed the code")

        result = self.run_check()

        self.assertEqual(result.stderr, "")

    def test_an_archived_snapshot_is_not_checked(self) -> None:
        # A snapshot records what was true on a day; the code it describes
        # has changed since by definition.
        (self.root / "docs" / "archive").mkdir()
        self.write(
            "docs/archive/old.md",
            "> 状态：archived ｜ 类别：snapshot ｜ "
            f"最后核对：2026-12-06 @ {self.base}\n\n"
            "The implementation is `lib/example.dart`.\n",
        )
        self.write("lib/example.dart", "void main() { print('changed'); }\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "changed the code")

        result = self.run_check()

        self.assertEqual(result.stderr, "")

    def test_the_report_does_not_fail_the_build(self) -> None:
        # Failing on every commit that touches a file a document mentions
        # would be a gate people turn off.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{self.header(self.base)}\n"
            "The implementation is `lib/example.dart`.\n",
        )
        self.write("lib/example.dart", "void main() { print('changed'); }\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "changed the code")

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("may be out of date", result.stderr)

    def test_strict_turns_the_report_into_a_failure(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{self.header(self.base)}\n"
            "The implementation is `lib/example.dart`.\n",
        )
        self.write("lib/example.dart", "void main() { print('changed'); }\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "changed the code")

        result = self.run_check("--strict")

        self.assertEqual(result.returncode, 1)


if __name__ == "__main__":
    unittest.main()
