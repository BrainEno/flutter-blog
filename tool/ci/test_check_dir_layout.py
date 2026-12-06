"""Fixtures for the directory-layout gate (#420)."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory


SCRIPT = Path(__file__).with_name("check_dir_layout.py")


class DirectoryLayoutCheckTest(unittest.TestCase):
    """One layer, one spelling.

    The tree carried `usecase` and `usecases`, `bloc` and `blocs`,
    `repository` and `repositories`, and - under `lib/features/user/` - two
    roots for the same layer. Dart does not care what a directory is called,
    which is why nothing caught it: the cost was paid by whoever had to
    answer "where does this go".
    """

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "lib" / "core" / "usecases").mkdir(parents=True)
        (self.root / "lib" / "features" / "blog" / "domain" / "usecases").mkdir(
            parents=True
        )
        (self.root / "lib" / "features" / "blog" / "data" / "repositories").mkdir(
            parents=True
        )
        (self.root / "lib" / "features" / "blog" / "presentation" / "bloc").mkdir(
            parents=True
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str = "") -> None:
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

    def test_the_layout_this_repository_uses_is_accepted(self) -> None:
        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_the_old_usecase_spelling_is_rejected(self) -> None:
        self.write("lib/features/blog/domain/usecase/thing.dart")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("the tree also has `usecases`", result.stderr)

    def test_the_old_blocs_spelling_is_rejected(self) -> None:
        self.write("lib/features/blog/presentation/blocs/thing.dart")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("the tree also has `bloc`", result.stderr)

    def test_the_old_repository_spelling_is_rejected(self) -> None:
        self.write("lib/features/blog/domain/repository/thing.dart")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("the tree also has `repositories`", result.stderr)

    def test_a_second_bloc_root_beside_the_presentation_is_rejected(self) -> None:
        # `user/bloc/` beside `user/presentation/bloc/` was the shape this
        # rule exists to stop: a reader would think `user_edit_bloc` was not
        # part of the UI layer.
        self.write("lib/features/user/bloc/user_edit_bloc.dart")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("belongs under presentation/", result.stderr)

    def test_a_bloc_directory_outside_a_presentation_is_rejected(self) -> None:
        self.write("lib/features/blog/data/bloc/thing.dart")

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("`bloc` belongs under presentation/bloc", result.stderr)

    def test_a_feature_may_organise_its_own_subdirectories(self) -> None:
        # A feature may group its own code by business area. The rule is
        # about the layer names that drifted, not about every directory.
        self.write("lib/features/blog/domain/authoring/article.dart")
        self.write("lib/features/blog/data/notion_import/reader.dart")

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
