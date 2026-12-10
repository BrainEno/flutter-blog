"""Fixtures for the credential-shaped-string gate (#458).

A gate nobody exercises cannot be told apart from a gate that stopped
working, so these cases say three things out loud: the tree this repository
uses is accepted, a pasted integration token is rejected, and the word
"token" in prose is not a finding.
"""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

SCRIPT = Path(__file__).with_name("check_no_secrets.py")

# The two prefixes, assembled the same way the gate assembles them.
NOTION = "nt" + "n_"
SECRET = "sec" + "ret_"

# A shape like the real thing: the prefix and a long opaque tail.
FAKE_TOKEN = NOTION + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"


class NoSecretsCheckTest(unittest.TestCase):
    """A credential does not belong in the repository."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "lib" / "core").mkdir(parents=True)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--root", str(self.root)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_a_clean_tree_is_accepted(self) -> None:
        self.write("lib/core/app.dart", "const token = 'from secure storage';\n")

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_pasted_integration_token_is_rejected(self) -> None:
        self.write("lib/core/app.dart", f"const token = '{FAKE_TOKEN}';\n")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("credential-shaped string", result.stderr)

    def test_a_pasted_oauth_secret_is_rejected(self) -> None:
        self.write(
            "lib/core/app.dart",
            f"const secret = '{SECRET}A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8';\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)

    def test_a_mention_of_the_prefix_is_not_a_finding(self) -> None:
        self.write(
            "docs/notes.md",
            "A Notion token starts with `ntn_`; it never belongs in the tree.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_the_finding_names_the_file_and_the_line(self) -> None:
        self.write("lib/core/one.dart", "const a = 1;\n")
        self.write("lib/core/two.dart", f"const token = '{FAKE_TOKEN}';\n")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("lib/core/two.dart:1", result.stderr)


if __name__ == "__main__":
    unittest.main()
