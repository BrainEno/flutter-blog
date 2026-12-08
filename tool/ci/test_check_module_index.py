"""Fixtures for the public-module-index contract (#444).

The index is the answer to "does this repository already have that?", and an
answer that is wrong is worse than no answer: a reader follows a row to a
file that no longer declares the symbol and concludes the capability does
not exist - which is exactly the belief the index was written to remove.

So these fixtures cover the five ways the index can go wrong, plus the
search itself, which is the half that has to be usable rather than merely
correct:

* R1 - a malformed index: a name claimed twice, a capability written
  twice, an entry with no keywords;
* R2 - an entry that points at a file that is gone, or at a symbol the
  file does not declare;
* R3 - a public name in a scanned directory that the index never mentions,
  which is the rule that stops the duplication the index exists for;
* R4 - a rendered table that disagrees with the JSON, and a document whose
  markers are missing;
* R5 - an exemption for a name that no longer exists, and an exemption
  without a reason.

The search fixtures cover the other half: an exact symbol has to outrank a
mention in a usage sentence, a Chinese query has to find a Chinese
capability, `--all` has to mean every word, and `--json` has to produce
something a program can read.
"""

from __future__ import annotations

import contextlib
import io
import json
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import check_module_index as checker

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import module_index  # noqa: E402

REPOSITORY_ROOT = Path(__file__).resolve().parent.parent.parent

SKELETON = """\
import 'package:flutter/widgets.dart';

/// The placeholder block a loading screen draws.
class NoWaveSkeleton extends StatelessWidget {
  const NoWaveSkeleton({super.key, this.lines = 3});

  final int lines;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// A line inside [NoWaveSkeleton].
class NoWaveSkeletonLine extends StatelessWidget {
  const NoWaveSkeletonLine({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
"""

DATE = """\
/// Formats an instant the way the locale wants it.
String formatDate(String locale, DateTime date) => date.toIso8601String();

/// The same, with the time of day.
String formatDateline(String locale, DateTime date) => date.toIso8601String();

/// A private helper: not part of the library's public surface.
String _formatInternal(String locale) => locale;
"""


def entry(
    capability: str,
    symbol: str,
    file: str,
    *,
    kind: str = "widget",
    group: str = "通用",
    usage: str = "做什么用的。",
    keywords: list[str] | None = None,
    related: list[str] | None = None,
) -> dict:
    """One entry, with the fields the index schema requires."""
    return {
        "capability": capability,
        "symbol": symbol,
        "file": file,
        "usage": usage,
        "kind": kind,
        "group": group,
        "keywords": keywords if keywords is not None else ["fixture"],
        "related": related or [],
    }


class Fixture:
    """A scratch repository the gate can be pointed at."""

    def __init__(self, root: Path) -> None:
        self.root = root
        self.write("lib/core/design/components/no_wave_skeleton.dart", SKELETON)
        self.write("lib/core/utils/format_date.dart", DATE)
        self.entries = [
            entry(
                "骨架屏",
                "NoWaveSkeleton",
                "lib/core/design/components/no_wave_skeleton.dart",
                usage="加载中的占位块。",
                keywords=["skeleton", "骨架"],
                related=["NoWaveSkeletonLine"],
            ),
            entry(
                "日期格式",
                "formatDate",
                "lib/core/utils/format_date.dart",
                kind="helper",
                usage="按 locale 输出日期。",
                keywords=["date", "日期"],
                related=["formatDateline"],
            ),
        ]
        self.exemptions: list[dict] = []
        self.scanned = [
            "lib/core/design/components",
            "lib/core/utils",
        ]
        self.write_index()
        self.write_documents()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def payload(self) -> dict:
        return {
            "schema": 1,
            "scanned_directories": self.scanned,
            "group_order": ["通用"],
            "entries": self.entries,
            "exemptions": self.exemptions,
        }

    def write_index(self) -> None:
        self.write(
            "docs/module-index.json",
            json.dumps(self.payload(), ensure_ascii=False, indent=2),
        )

    def index(self) -> module_index.Index:
        return module_index.parse_index(self.payload(), "fixture")

    def write_documents(self) -> None:
        index = self.index()
        architecture = (
            "# 架构\n\n## 公共模块索引\n\n"
            f"{module_index.ARCHITECTURE_START}\n"
            f"{module_index.render_architecture_section(index)}"
            f"{module_index.ARCHITECTURE_END}\n"
        )
        catalogue = (
            "# 公共模块索引\n\n"
            f"{module_index.CATALOGUE_START}\n"
            f"{module_index.render_catalogue_section(index)}"
            f"{module_index.CATALOGUE_END}\n"
        )
        self.write("docs/architecture.md", architecture)
        self.write("docs/module-index.md", catalogue)

    def problems(self) -> list[str]:
        return checker.check(self.root)


class IndexStructureTest(unittest.TestCase):
    """R1: the index itself has to be well formed."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.fixture = Fixture(Path(self._tmp.name))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_a_well_formed_index_passes(self) -> None:
        self.assertEqual(self.fixture.problems(), [])

    def test_a_name_claimed_by_two_entries_is_reported(self) -> None:
        self.fixture.entries.append(
            entry(
                "骨架屏（重复）",
                "NoWaveSkeletonLine",
                "lib/core/design/components/no_wave_skeleton.dart",
            )
        )
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("claimed twice" in problem for problem in problems),
            problems,
        )

    def test_a_capability_written_twice_is_reported(self) -> None:
        self.fixture.entries.append(
            entry(
                "骨架屏",
                "NoWaveSkeletonLine",
                "lib/core/design/components/no_wave_skeleton.dart",
                related=[],
            )
        )
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("is used twice" in problem for problem in problems),
            problems,
        )

    def test_an_entry_without_keywords_is_reported(self) -> None:
        self.fixture.entries[0]["keywords"] = []
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("no keywords" in problem for problem in problems),
            problems,
        )

    def test_a_name_that_is_not_an_identifier_is_reported(self) -> None:
        self.fixture.entries[0]["symbol"] = "not a symbol"
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("not a Dart identifier" in problem for problem in problems),
            problems,
        )

    def test_a_file_outside_lib_is_reported(self) -> None:
        self.fixture.entries[0]["file"] = "tool/module_index.py"
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("not a Dart file under lib/" in problem for problem in problems),
            problems,
        )

    def test_a_malformed_index_is_reported_as_such(self) -> None:
        self.fixture.write("docs/module-index.json", "{not json")
        problems = self.fixture.problems()

        self.assertEqual(len(problems), 1)
        self.assertIn("not valid JSON", problems[0])

    def test_an_index_with_the_wrong_schema_is_refused(self) -> None:
        payload = self.fixture.payload()
        payload["schema"] = 99
        self.fixture.write(
            "docs/module-index.json",
            json.dumps(payload, ensure_ascii=False),
        )
        problems = self.fixture.problems()

        self.assertEqual(len(problems), 1)
        self.assertIn("schema", problems[0])


class IndexSymbolTest(unittest.TestCase):
    """R2: an entry has to point at something that is really there."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.fixture = Fixture(Path(self._tmp.name))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_a_missing_file_is_reported(self) -> None:
        self.fixture.write(
            "lib/core/design/components/no_wave_skeleton.dart",
            SKELETON,
        )
        (self.fixture.root / "lib/core/design/components/no_wave_skeleton.dart").unlink()
        problems = self.fixture.problems()

        self.assertTrue(
            any("does not exist" in problem for problem in problems),
            problems,
        )

    def test_a_symbol_the_file_does_not_declare_is_reported(self) -> None:
        self.fixture.entries[0]["symbol"] = "NoWaveSkeletonXX"
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("does not declare NoWaveSkeletonXX" in problem for problem in problems),
            problems,
        )

    def test_a_related_name_the_file_does_not_declare_is_reported(self) -> None:
        self.fixture.entries[0]["related"] = ["NoWaveSkeletonBlock"]
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("does not declare NoWaveSkeletonBlock" in problem for problem in problems),
            problems,
        )


class IndexCoverageTest(unittest.TestCase):
    """R3: the rule that stops the duplication the index exists for."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.fixture = Fixture(Path(self._tmp.name))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_a_public_name_the_index_does_not_mention_is_reported(self) -> None:
        self.fixture.write(
            "lib/core/design/components/no_wave_badge.dart",
            "/// A badge.\nclass NoWaveBadge extends StatelessWidget {}\n",
        )
        problems = self.fixture.problems()

        self.assertTrue(
            any("NoWaveBadge" in problem and "does not mention" in problem
                for problem in problems),
            problems,
        )

    def test_an_exemption_with_a_reason_silences_the_name(self) -> None:
        self.fixture.write(
            "lib/core/design/components/no_wave_badge.dart",
            "/// A badge.\nclass NoWaveBadge extends StatelessWidget {}\n",
        )
        self.fixture.exemptions.append(
            {
                "symbol": "NoWaveBadge",
                "file": "lib/core/design/components/no_wave_badge.dart",
                "reason": "只有一个页面用得到，还不到共用组件的份上。",
            }
        )
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertEqual(problems, [])

    def test_an_exemption_without_a_reason_is_refused(self) -> None:
        self.fixture.exemptions.append(
            {
                "symbol": "NoWaveBadge",
                "file": "lib/core/design/components/no_wave_badge.dart",
                "reason": "   ",
            }
        )
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertEqual(len(problems), 1)
        self.assertIn("reason", problems[0])

    def test_an_exemption_for_a_name_that_is_gone_is_reported(self) -> None:
        self.fixture.write(
            "lib/core/design/components/no_wave_badge.dart",
            "// The badge was removed; the file stayed for its tests.\n",
        )
        self.fixture.exemptions.append(
            {
                "symbol": "NoWaveBadge",
                "file": "lib/core/design/components/no_wave_badge.dart",
                "reason": "以前有，现在没有。",
            }
        )
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("does not declare it any more" in problem for problem in problems),
            problems,
        )

    def test_a_missing_scanned_directory_is_reported(self) -> None:
        self.fixture.scanned = ["lib/core/design/components", "lib/core/nowhere"]
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("does not exist" in problem for problem in problems),
            problems,
        )

    def test_a_name_claimed_for_another_file_is_reported(self) -> None:
        self.fixture.entries[0]["file"] = "lib/core/utils/format_date.dart"
        self.fixture.write_index()
        problems = self.fixture.problems()

        self.assertTrue(
            any("the index claims it for" in problem for problem in problems),
            problems,
        )


class IndexRenderingTest(unittest.TestCase):
    """R4: the rendered tables are the index; they cannot disagree with it."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.fixture = Fixture(Path(self._tmp.name))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_a_hand_edited_table_is_reported(self) -> None:
        path = self.fixture.root / "docs/architecture.md"
        path.write_text(
            path.read_text(encoding="utf-8").replace(
                "| 骨架屏 |", "| 骨架 |"
            ),
            encoding="utf-8",
        )
        problems = self.fixture.problems()

        self.assertTrue(
            any("disagrees with docs/module-index.json" in problem
                for problem in problems),
            problems,
        )

    def test_a_missing_marker_is_reported(self) -> None:
        path = self.fixture.root / "docs/architecture.md"
        path.write_text(
            path.read_text(encoding="utf-8").replace(
                module_index.ARCHITECTURE_START, ""
            ),
            encoding="utf-8",
        )
        problems = self.fixture.problems()

        self.assertTrue(
            any("not both" in problem for problem in problems),
            problems,
        )

    def test_a_missing_catalogue_is_reported(self) -> None:
        (self.fixture.root / "docs/module-index.md").unlink()
        problems = self.fixture.problems()

        self.assertTrue(
            any("searchable catalogue is missing" in problem for problem in problems),
            problems,
        )

    def test_a_stale_catalogue_is_reported(self) -> None:
        path = self.fixture.root / "docs/module-index.md"
        path.write_text(
            path.read_text(encoding="utf-8").replace(
                "no_wave_skeleton.dart", "gone.dart"
            ),
            encoding="utf-8",
        )
        problems = self.fixture.problems()

        self.assertTrue(
            any("by-file table disagrees" in problem for problem in problems),
            problems,
        )

    def test_rendering_writes_both_documents(self) -> None:
        self.fixture.write(
            "docs/architecture.md",
            "# 架构\n\n"
            f"{module_index.ARCHITECTURE_START}\n手写的旧内容\n"
            f"{module_index.ARCHITECTURE_END}\n",
        )
        self.fixture.write(
            "docs/module-index.md",
            "# 索引\n\n"
            f"{module_index.CATALOGUE_START}\n手写的旧内容\n"
            f"{module_index.CATALOGUE_END}\n",
        )

        self.assertEqual(
            module_index.main(["--root", str(self.fixture.root), "render"]), 0
        )

        architecture = (self.fixture.root / "docs/architecture.md").read_text(
            encoding="utf-8"
        )
        catalogue = (self.fixture.root / "docs/module-index.md").read_text(
            encoding="utf-8"
        )
        self.assertIn("NoWaveSkeleton", architecture)
        self.assertIn("NoWaveSkeleton", catalogue)
        self.assertNotIn("手写的旧内容", architecture)
        self.assertEqual(self.fixture.problems(), [])

    def test_rendering_reports_a_document_without_markers(self) -> None:
        self.fixture.write("docs/architecture.md", "# 架构\n")

        self.assertEqual(
            module_index.main(["--root", str(self.fixture.root), "render"]), 1
        )

    def test_render_check_reports_a_stale_document(self) -> None:
        path = self.fixture.root / "docs/architecture.md"
        path.write_text(
            path.read_text(encoding="utf-8").replace("骨架屏", "骨架"),
            encoding="utf-8",
        )

        self.assertEqual(
            module_index.main(
                ["--root", str(self.fixture.root), "render", "--check"]
            ),
            1,
        )


class CoverageCommandTest(unittest.TestCase):
    """The `coverage` command answers one question, and answers it directly."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.fixture = Fixture(Path(self._tmp.name))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _run(self) -> tuple[int, str]:
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            status = module_index.main(
                ["--root", str(self.fixture.root), "coverage"]
            )
        return status, errors.getvalue()

    def test_an_unclaimed_public_name_is_reported(self) -> None:
        self.fixture.write(
            "lib/core/design/components/no_wave_badge.dart",
            "/// A badge.\nclass NoWaveBadge extends StatelessWidget {}\n",
        )
        status, errors = self._run()

        self.assertEqual(status, 1)
        self.assertIn("NoWaveBadge", errors)

    def test_an_exempted_name_is_not_reported(self) -> None:
        self.fixture.write(
            "lib/core/design/components/no_wave_badge.dart",
            "/// A badge.\nclass NoWaveBadge extends StatelessWidget {}\n",
        )
        self.fixture.exemptions.append(
            {
                "symbol": "NoWaveBadge",
                "file": "lib/core/design/components/no_wave_badge.dart",
                "reason": "只有一个页面用得到。",
            }
        )
        self.fixture.write_index()
        status, _errors = self._run()

        self.assertEqual(status, 0)


class DartReadingTest(unittest.TestCase):
    """The index has to know what a Dart file actually declares."""

    def test_a_generic_function_is_found(self) -> None:
        source = (
            "Future<T> retryOnConnectionClosed<T>(\n"
            "  Future<T> Function() request,\n"
            ") async {\n"
            "  return request();\n"
            "}\n"
        )

        self.assertIn(
            "retryOnConnectionClosed",
            module_index.public_declarations(source),
        )

    def test_a_private_name_is_not_public(self) -> None:
        source = "String _hidden(String value) => value;\n"

        self.assertNotIn("_hidden", module_index.public_declarations(source))

    def test_a_class_member_is_not_a_top_level_declaration(self) -> None:
        source = (
            "class Widget {\n"
            "  const Widget({super.key});\n"
            "  static const int limit = 3;\n"
            "  void build() {}\n"
            "}\n"
        )

        self.assertEqual(module_index.public_declarations(source), {"Widget"})

    def test_a_name_in_a_comment_is_not_a_declaration(self) -> None:
        source = "// class Ghost {}\nclass Real {}\n"

        self.assertEqual(module_index.public_declarations(source), {"Real"})

    def test_a_name_in_a_string_is_not_a_declaration(self) -> None:
        source = "const String label = 'class Ghost {}';\nclass Real {}\n"

        self.assertEqual(module_index.public_declarations(source), {"Real", "label"})

    def test_an_extension_and_an_enum_are_declarations(self) -> None:
        source = (
            "enum Tone { quiet, loud }\n"
            "extension ToneName on Tone {\n"
            "  String get name => toString();\n"
            "}\n"
        )

        self.assertEqual(
            module_index.public_declarations(source),
            {"Tone", "ToneName"},
        )


class SearchTest(unittest.TestCase):
    """The search is the half of the index a person actually touches."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.fixture = Fixture(Path(self._tmp.name))
        self.index = self.fixture.index()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_an_exact_symbol_outranks_a_mention(self) -> None:
        matches = module_index.search(self.index, "formatDate")

        self.assertTrue(matches)
        self.assertEqual(matches[0].entry.symbol, "formatDate")

    def test_a_chinese_query_finds_the_chinese_capability(self) -> None:
        matches = module_index.search(self.index, "骨架")

        self.assertTrue(matches)
        self.assertIn(
            "NoWaveSkeleton",
            [match.entry.symbol for match in matches],
        )

    def test_a_keyword_finds_the_entry(self) -> None:
        matches = module_index.search(self.index, "skeleton")

        self.assertTrue(matches)
        self.assertEqual(matches[0].entry.symbol, "NoWaveSkeleton")

    def test_all_requires_every_word(self) -> None:
        any_match = module_index.search(self.index, "骨架 日期")
        all_match = module_index.search(
            self.index, "骨架 日期", require_all=True
        )

        self.assertTrue(any_match)
        self.assertFalse(all_match)

    def test_the_kind_filter_narrows_the_result(self) -> None:
        matches = module_index.search(self.index, "日期", kind="widget")

        self.assertFalse(matches)

    def test_the_file_filter_narrows_the_result(self) -> None:
        matches = module_index.search(
            self.index, "日期", file_prefix="lib/core/utils"
        )

        self.assertTrue(matches)
        self.assertEqual(matches[0].entry.symbol, "formatDate")

    def test_a_query_that_matches_nothing_returns_nothing(self) -> None:
        self.assertEqual(module_index.search(self.index, "zzzz"), [])

    def test_the_json_output_is_readable(self) -> None:
        output = subprocess.run(
            [
                sys.executable,
                str(REPOSITORY_ROOT / "tool/module_index.py"),
                "--root",
                str(self.fixture.root),
                "search",
                "骨架",
                "--json",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        payload = json.loads(output.stdout)

        self.assertTrue(payload)
        self.assertEqual(payload[0]["symbol"], "NoWaveSkeleton")
        self.assertIn("score", payload[0])
        self.assertIn("matched", payload[0])

    def test_show_reports_an_unknown_symbol(self) -> None:
        self.assertEqual(
            module_index.main(
                ["--root", str(self.fixture.root), "show", "NoSuchThing"]
            ),
            1,
        )

    def test_show_reports_a_known_symbol(self) -> None:
        self.assertEqual(
            module_index.main(
                ["--root", str(self.fixture.root), "show", "NoWaveSkeleton"]
            ),
            0,
        )


class RepositoryTest(unittest.TestCase):
    """The gate has to pass on the tree it guards.

    A fixture proves the gate bites; only the real tree proves it is
    pointed at the right thing.
    """

    def test_the_repository_index_passes_the_gate(self) -> None:
        problems = checker.check(REPOSITORY_ROOT)

        self.assertEqual(problems, [], "\n".join(problems))

    def test_the_repository_index_has_the_capabilities_the_issue_asks_for(self) -> None:
        index = module_index.load_index(REPOSITORY_ROOT)

        self.assertGreaterEqual(
            len(index.entries),
            10,
            "the acceptance criteria ask for at least ten capabilities",
        )

    def test_every_entry_names_a_file_that_exists(self) -> None:
        index = module_index.load_index(REPOSITORY_ROOT)

        for entry in index.entries:
            self.assertTrue(
                (REPOSITORY_ROOT / entry.file).is_file(),
                f"{entry.symbol} points at {entry.file}, which is not there",
            )


if __name__ == "__main__":
    unittest.main()
