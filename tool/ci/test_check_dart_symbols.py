"""Tests for the Dart scope gate (a symbol a file reads but cannot see).

A gate nobody exercises cannot be told apart from a gate that stopped
working, so every rule below has a fixture that makes it bite - and a
fixture that proves it stays quiet when the tree is clean.

The failures these fixtures reproduce are the ones CI found while a cycle
was being unwound: a file that read a name through an `export` of another
file, and the import that carried the `export` was exactly the edge the
cycle had to go.
"""

from __future__ import annotations

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import check_dart_symbols as checker


class DartScopeGateTest(unittest.TestCase):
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

    def check(self) -> list[str]:
        return checker.find_problems(checker.Scope(self.root, "lib"))

    # ------------------------------------------------------------------
    # the quiet cases
    # ------------------------------------------------------------------

    def test_clean_tree_reports_nothing(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "class A { B other; }\n",
        )
        self.write("lib/b.dart", "class B {}\n")
        self.assertEqual(self.check(), [])

    def test_a_name_declared_in_the_file_itself_is_in_scope(self) -> None:
        self.write("lib/a.dart", "class Local {}\nvoid use() { Local(); }\n")
        self.assertEqual(self.check(), [])

    def test_a_name_reached_through_an_export_is_in_scope(self) -> None:
        # The `export` is what carries the name: the importer never names
        # the library that declares it.
        self.write(
            "lib/a.dart",
            "export 'package:belog/b.dart';\n",
        )
        self.write(
            "lib/c.dart",
            "import 'package:belog/a.dart';\n"
            "void use() { B(); }\n",
        )
        self.write("lib/b.dart", "class B {}\n")
        self.assertEqual(self.check(), [])

    def test_a_part_sees_what_its_owner_sees(self) -> None:
        self.write(
            "lib/owner.dart",
            "import 'package:belog/tokens.dart';\n"
            "part 'part.dart';\n",
        )
        self.write(
            "lib/part.dart",
            "part of 'owner.dart';\n"
            "void use() { Token(); }\n",
        )
        self.write("lib/tokens.dart", "class Token {}\n")
        self.assertEqual(self.check(), [])

    def test_a_relative_import_is_in_scope(self) -> None:
        self.write(
            "lib/a.dart",
            "import 'b.dart';\n"
            "void use() { B(); }\n",
        )
        self.write("lib/b.dart", "class B {}\n")
        self.assertEqual(self.check(), [])

    def test_a_name_in_a_comment_is_not_a_use(self) -> None:
        self.write(
            "lib/a.dart",
            "// Widget was here once.\n"
            "/// Widget too.\n"
            "void use() {}\n",
        )
        self.write("lib/b.dart", "class Widget {}\n")
        self.assertEqual(self.check(), [])

    def test_a_name_in_a_string_is_not_a_use(self) -> None:
        self.write(
            "lib/a.dart",
            "const label = 'Widget';\n"
            "void use() {}\n",
        )
        self.write("lib/b.dart", "class Widget {}\n")
        self.assertEqual(self.check(), [])

    def test_a_url_in_a_string_does_not_shift_the_rest_of_the_file(self) -> None:
        # The apostrophe inside the URL used to throw the scanner out of
        # step, so a name mentioned later in the file read like a use.
        self.write(
            "lib/a.dart",
            "const url = 'https://example.invalid/widget';\n"
            "void use() {}\n",
        )
        self.write("lib/b.dart", "class Widget {}\n")
        self.assertEqual(self.check(), [])

    def test_a_raw_string_holding_a_backslash_ends_where_it_should(self) -> None:
        self.write(
            "lib/a.dart",
            "final sep = r'\\';\n"
            "void use() {}\n",
        )
        self.write("lib/b.dart", "class Widget {}\n")
        self.assertEqual(self.check(), [])

    def test_an_interpolated_name_is_a_use(self) -> None:
        # `'${x.y}'` uses `x` and `y`; the interpolation is code.
        self.write(
            "lib/a.dart",
            "import 'package:belog/b.dart';\n"
            "void use(B b) { print('${b.label}'); }\n",
        )
        self.write("lib/b.dart", "class B { String label = ''; }\n")
        self.assertEqual(self.check(), [])

    def test_a_parameter_is_in_scope(self) -> None:
        self.write(
            "lib/a.dart",
            "void use(void Function() call) { call(); }\n",
        )
        self.assertEqual(self.check(), [])

    def test_a_field_holding_a_function_is_in_scope(self) -> None:
        self.write(
            "lib/a.dart",
            "class Keeper {\n"
            "  final int Function() read;\n"
            "  int now() => read();\n"
            "}\n",
        )
        self.assertEqual(self.check(), [])

    def test_a_local_function_is_in_scope(self) -> None:
        self.write(
            "lib/a.dart",
            "void use() {\n"
            "  int read() => 1;\n"
            "  print(read());\n"
            "}\n",
        )
        self.assertEqual(self.check(), [])

    # ------------------------------------------------------------------
    # the failures the gate exists to catch
    # ------------------------------------------------------------------

    def test_a_type_the_file_cannot_see_is_reported(self) -> None:
        self.write(
            "lib/a.dart",
            "void use() { Widget(); }\n",
        )
        self.write("lib/b.dart", "class Widget {}\n")
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("Widget", problems[0])
        self.assertIn("lib/a.dart", problems[0])

    def test_a_function_the_file_cannot_see_is_reported(self) -> None:
        self.write(
            "lib/a.dart",
            "void use() { makeWidget(); }\n",
        )
        self.write(
            "lib/b.dart",
            "Widget makeWidget() => Widget();\nclass Widget {}\n",
        )
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("makeWidget", problems[0])

    def test_a_function_with_a_record_return_type_is_found(self) -> None:
        # `({String start})? notionDateStart(String raw)` is a real
        # declaration; a pattern that only knows about plain type names
        # cannot see it, and then it cannot check it either.
        self.write(
            "lib/a.dart",
            "void use() { notionDateStart('x'); }\n",
        )
        self.write(
            "lib/b.dart",
            "({String start})? notionDateStart(String raw) => null;\n",
        )
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("notionDateStart", problems[0])

    def test_a_name_that_only_reached_through_a_dropped_export_is_reported(
        self,
    ) -> None:
        # The shape that broke the build: the importer had the name through
        # an `export` chain, and one link of the chain was removed.
        self.write(
            "lib/a.dart",
            "import 'package:belog/c.dart';\n"
            "void use() { Helper(); }\n",
        )
        self.write("lib/b.dart", "class Helper {}\n")
        self.write("lib/c.dart", "export 'package:belog/b.dart';\n")
        self.assertEqual(self.check(), [])

        # Now drop the link. `c.dart` is still imported, but the name it
        # used to lend is gone with the export.
        self.write("lib/c.dart", "class Unrelated {}\n")
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("Helper", problems[0])

    def test_a_part_whose_owner_lost_an_import_is_reported(self) -> None:
        self.write(
            "lib/owner.dart",
            "part 'part.dart';\n",
        )
        self.write(
            "lib/part.dart",
            "part of 'owner.dart';\n"
            "void use() { Token(); }\n",
        )
        self.write("lib/tokens.dart", "class Token {}\n")
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("Token", problems[0])

    def test_a_private_name_nothing_reads_is_reported(self) -> None:
        # A constant that moved to `AppLimits` leaves an alias behind, and
        # the alias is still a declaration that nothing reads. The analyzer
        # calls it `unused_element`.
        self.write(
            "lib/a.dart",
            "const int _maxItems = 10;\n"
            "void use() {}\n",
        )
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("_maxItems", problems[0])
        self.assertIn("lib/a.dart", problems[0])

    def test_a_private_name_the_library_reads_is_quiet(self) -> None:
        self.write(
            "lib/a.dart",
            "const int _maxItems = 10;\n"
            "int use() => _maxItems;\n",
        )
        self.assertEqual(self.check(), [])

    def test_a_private_name_a_part_reads_is_quiet(self) -> None:
        # A part shares its owner's namespace, so the owner sees the read.
        self.write(
            "lib/owner.dart",
            "part 'part.dart';\n"
            "const int _maxItems = 10;\n",
        )
        self.write(
            "lib/part.dart",
            "part of 'owner.dart';\n"
            "int use() => _maxItems;\n",
        )
        self.assertEqual(self.check(), [])

    def test_a_private_name_only_in_a_comment_is_still_unused(self) -> None:
        # A comment is not a read.
        self.write(
            "lib/a.dart",
            "// _maxItems is the old name.\n"
            "const int _maxItems = 10;\n"
            "void use() {}\n",
        )
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("_maxItems", problems[0])

    def test_a_private_name_only_in_a_string_is_still_unused(self) -> None:
        self.write(
            "lib/a.dart",
            "const String label = '_maxItems';\n"
            "const int _maxItems = 10;\n"
            "void use() {}\n",
        )
        problems = self.check()
        self.assertEqual(len(problems), 1)
        self.assertIn("_maxItems", problems[0])

    def test_a_spread_call_is_a_read(self) -> None:
        # `...name(` is a spread, not a member access, so the name after it
        # is a plain read.
        self.write(
            "lib/a.dart",
            "List<int> _copy(List<int> source) => source;\n"
            "List<int> use(List<int> source) => [..._copy(source)];\n",
        )
        self.assertEqual(self.check(), [])

    def test_a_simple_interpolation_is_a_read(self) -> None:
        # `'$name'` reads the name it names.
        self.write(
            "lib/a.dart",
            "const String _suffix = '...';\n"
            "String use(String word) => '$word$_suffix';\n",
        )
        self.assertEqual(self.check(), [])

    # ------------------------------------------------------------------
    # the tree itself
    # ------------------------------------------------------------------

    def test_the_repository_itself_is_clean(self) -> None:
        # The gate is worthless if the tree it guards is not clean.
        repo = Path(__file__).resolve().parents[2]
        problems = checker.find_problems(checker.Scope(repo, "all"))
        self.assertEqual(
            problems,
            [],
            "the repository has scope problems the gate would report:\n"
            + "\n".join(problems),
        )


if __name__ == "__main__":
    unittest.main()
