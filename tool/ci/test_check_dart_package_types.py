#!/usr/bin/env python3
"""Tests for the package-type visibility gate.

The gate exists because of #428: three files that named `Either` reached
CI without the import that provides it, and the analyzer - which does
find it - only runs in CI, after the commit is pushed.

So the tests here are the ones that matter: a fixture that has the
problem must fail, and a fixture that does not must pass. A gate that
never fails is worse than no gate, because it is trusted.
"""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import check_dart_package_types as gate  # noqa: E402


class PackageTypeGateTests(unittest.TestCase):
    """The gate finds a type a file cannot see, and leaves the rest alone."""

    def setUp(self) -> None:
        self._directory = tempfile.TemporaryDirectory()
        self.root = Path(self._directory.name)
        (self.root / "lib").mkdir()

    def tearDown(self) -> None:
        self._directory.cleanup()

    def write(self, relative: str, text: str) -> Path:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    # A file that names a type without the import that provides it is
    # reported: this is the #428 failure, exactly.
    def test_a_type_without_its_import_is_reported(self) -> None:
        self.write(
            "lib/thing.dart",
            "import 'package:belog/core/error/failures.dart';\n"
            "\n"
            "Future<Either<Failure, int>> read() async => throw 0;\n",
        )
        problems = gate.check(self.root)
        self.assertTrue(problems)
        self.assertIn("Either", problems[0])
        self.assertIn("thing.dart", problems[0])

    # The same file with the import is fine.
    def test_the_import_makes_the_type_visible(self) -> None:
        self.write(
            "lib/thing.dart",
            "import 'package:belog/core/error/failures.dart';\n"
            "import 'package:fpdart/fpdart.dart';\n"
            "\n"
            "Future<Either<Failure, int>> read() async => throw 0;\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A name inside a comment is documentation, not a type reference.
    def test_a_name_in_a_comment_is_not_a_use(self) -> None:
        self.write(
            "lib/thing.dart",
            "// Either<Failure, int> is what the repository returns.\n"
            "int value = 1;\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A name inside a string is text, not a type reference.
    def test_a_name_in_a_string_is_not_a_use(self) -> None:
        self.write(
            "lib/thing.dart",
            "const label = 'Either<Failure, int>';\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A `show` import provides the name.
    def test_a_show_import_provides_the_type(self) -> None:
        self.write(
            "lib/thing.dart",
            "import 'package:fpdart/fpdart.dart' show Either, left;\n"
            "import 'package:belog/core/error/failures.dart';\n"
            "\n"
            "Either<Failure, int>? value;\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A type the file declares itself is its own business.
    def test_a_declared_type_is_not_reported(self) -> None:
        self.write(
            "lib/thing.dart",
            "class Either<T> {}\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A type reached through an `export` chain is visible.
    def test_a_type_reached_through_an_export_is_visible(self) -> None:
        self.write(
            "lib/library.dart",
            "export 'package:fpdart/fpdart.dart';\n"
            "export 'package:belog/core/error/failures.dart';\n",
        )
        self.write(
            "lib/thing.dart",
            "import 'library.dart';\n"
            "\n"
            "Either<Failure, int>? value;\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A `part` file lives in the namespace of its library, so it sees
    # what the library sees.
    def test_a_part_file_sees_its_library(self) -> None:
        self.write(
            "lib/library.dart",
            "import 'package:fpdart/fpdart.dart';\n"
            "import 'package:belog/core/error/failures.dart';\n"
            "\n"
            "part 'library_state.dart';\n",
        )
        self.write(
            "lib/library_state.dart",
            "part of 'library.dart';\n"
            "\n"
            "Either<Failure, int>? value;\n",
        )
        self.assertEqual(gate.check(self.root), [])

    # A `part` file whose library does not import the package is
    # reported: the part has no imports of its own to fall back on.
    def test_a_part_file_without_the_import_is_reported(self) -> None:
        self.write(
            "lib/library.dart",
            "part 'library_state.dart';\n",
        )
        self.write(
            "lib/library_state.dart",
            "part of 'library.dart';\n"
            "\n"
            "Either<Failure, int>? value;\n",
        )
        problems = gate.check(self.root)
        self.assertTrue(problems)
        self.assertIn("library_state.dart", problems[0])

    # The real tree passes: the gate is not a source of noise.
    def test_the_repository_passes(self) -> None:
        root = Path(__file__).resolve().parents[2]
        self.assertEqual(gate.check(root, "all"), [])


if __name__ == "__main__":
    unittest.main()
