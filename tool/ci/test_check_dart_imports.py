"""Tests for the Dart import gate (cycles and unused imports).

A gate nobody exercises cannot be told apart from a gate that stopped
working, so every rule below has a fixture that makes it bite - and a
fixture that proves it stays quiet when the tree is clean.
"""

from __future__ import annotations

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import check_dart_imports as checker


class DartImportGateTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "lib").mkdir(parents=True)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, text: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    # ------------------------------------------------------------------
    # cycles
    # ------------------------------------------------------------------

    def test_clean_tree_reports_nothing(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { B? other; }\n",
        )
        self.write(
            "lib/b.dart",
            "class B {}\n",
        )
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_two_file_cycle_is_reported(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { B other; }\n",
        )
        self.write(
            "lib/b.dart",
            "import 'package:belog/a.dart';\n"
            "class B { A other; }\n",
        )
        problems = checker.check(self.root, "lib")
        self.assertEqual(len(problems), 1)
        self.assertIn("circular import", problems[0])
        self.assertIn("lib/a.dart", problems[0])
        self.assertIn("lib/b.dart", problems[0])

    def test_three_file_cycle_is_reported(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\nclass A { B other; }\n",
        )
        self.write(
            "lib/b.dart",
            "import 'package:belog/c.dart';\nclass B { C other; }\n",
        )
        self.write(
            "lib/c.dart",
            "import 'package:belog/a.dart';\nclass C { A other; }\n",
        )
        problems = checker.check(self.root, "lib")
        self.assertEqual(len(problems), 1)
        self.assertIn("circular import", problems[0])

    def test_diamond_is_not_a_cycle(self) -> None:
        # a -> b -> d and a -> c -> d is a DAG, not a cycle.
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "import 'package:belog/c.dart';\n"
            "class A { B? b; C? c; }\n",
        )
        self.write(
            "lib/b.dart",
            "import 'package:belog/d.dart';\nclass B { D other; }\n",
        )
        self.write(
            "lib/c.dart",
            "import 'package:belog/d.dart';\nclass C { D other; }\n",
        )
        self.write("lib/d.dart", "class D {}\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_export_does_not_create_a_cycle(self) -> None:
        self.write(
            "lib/a.dart",
            "export 'package:belog/b.dart';\nclass A {}\n",
        )
        self.write(
            "lib/b.dart",
            "export 'package:belog/a.dart';\nclass B {}\n",
        )
        problems = checker.check(self.root, "lib")
        self.assertEqual(problems, [])

    # ------------------------------------------------------------------
    # unused imports
    # ------------------------------------------------------------------

    def test_unused_import_is_reported(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\nclass A {}\n",
        )
        self.write("lib/b.dart", "class B {}\n")
        problems = checker.check(self.root, "lib")
        self.assertEqual(len(problems), 1)
        self.assertIn("uses none of the names", problems[0])

    def test_used_import_is_quiet(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\nclass A { B other; }\n",
        )
        self.write("lib/b.dart", "class B {}\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_used_top_level_function_is_quiet(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { int x = helper(); }\n",
        )
        self.write("lib/b.dart", "int helper() => 1;\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_generic_top_level_function_is_recognised(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { Future<int> x = retry(); }\n",
        )
        self.write(
            "lib/b.dart",
            "Future<T> retry<T>(Future<T> Function() request) => request();\n",
        )
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_top_level_constant_is_recognised(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { int x = kLimit; }\n",
        )
        self.write("lib/b.dart", "const int kLimit = 3;\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_name_used_only_in_a_part_still_counts(self) -> None:
        # A `part` file shares its owner's imports, so an import used only
        # inside the part is used.
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "part 'a_state.dart';\n"
            "class A {}\n",
        )
        self.write(
            "lib/a_state.dart",
            "part of 'a.dart';\n"
            "class AState { B other; }\n",
        )
        self.write("lib/b.dart", "class B {}\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_extension_only_library_is_not_reported(self) -> None:
        # Extensions are used through their members, not by name, so the
        # import cannot be judged by name alone.
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A {}\n"
            "extension on String { String get shout => toUpperCase(); }\n",
        )
        self.write(
            "lib/b.dart",
            "extension on int { int get twice => this * 2; }\n",
        )
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_re_exported_name_counts_as_used(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { Shared other; }\n",
        )
        self.write(
            "lib/b.dart",
            "export 'package:belog/c.dart';\n",
        )
        self.write("lib/c.dart", "class Shared {}\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_show_clause_limits_the_names(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart' show Kept;\n"
            "class A { Kept other; }\n",
        )
        self.write("lib/b.dart", "class Kept {}\nclass Dropped {}\n")
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_hide_clause_excludes_a_name(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart' hide Kept;\n"
            "class A { Kept other; }\n",
        )
        self.write("lib/b.dart", "class Kept {}\nclass Dropped {}\n")
        problems = checker.check(self.root, "lib")
        self.assertEqual(len(problems), 1)
        self.assertIn("uses none of the names", problems[0])

    def test_third_party_imports_are_not_judged(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:flutter/material.dart';\n"
            "import 'dart:async';\n"
            "class A {}\n",
        )
        self.assertEqual(checker.check(self.root, "lib"), [])

    def test_private_names_do_not_count_as_exposed(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\nclass A {}\n",
        )
        self.write("lib/b.dart", "class _Hidden {}\n")
        problems = checker.check(self.root, "lib")
        self.assertEqual(len(problems), 1)
        self.assertIn("exposes no public name", problems[0])

    def test_the_repository_itself_is_clean(self) -> None:
        # The gate is worthless if the tree it guards is not clean.
        repo = Path(__file__).resolve().parents[2]
        problems = checker.check(repo, "all")
        self.assertEqual(
            problems,
            [],
            "the repository has import problems the gate would report:\n"
            + "\n".join(problems),
        )


if __name__ == "__main__":
    unittest.main()
