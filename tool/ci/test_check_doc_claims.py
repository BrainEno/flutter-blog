"""Focused fixtures for the documentation-claim gate (#290)."""

from __future__ import annotations

import subprocess
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory


SCRIPT = Path(__file__).with_name("check_doc_claims.sh")
STATUS = "> 状态：active ｜ 类别：contract ｜ 最后核对：2026-11-16 @ fixture\n"
ARCHIVED_STATUS = "> 状态：archived ｜ 类别：snapshot ｜ 最后核对：2026-11-02 @ snapshot\n"


class DocumentationClaimCheckTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs").mkdir()
        (self.root / "lib").mkdir()
        self.write("README.md", "# Project\n")
        self.write("lib/example.dart", "void main() {}\n")
        self.write("docs/README.md", f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nThe implementation is `lib/example.dart`.\n",
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(SCRIPT), "--root", str(self.root)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_stale_flutter_version_in_prose_is_reported(self) -> None:
        # The SDK version a document tells a developer to install is a fact
        # the repository pins; a stale one is a broken instruction (#440).
        self.write("tool/flutter_version.txt", "3.47.8\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "This project is pinned to **Flutter 3.29.0**.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("says Flutter 3.29.0", result.stderr)
        self.assertIn("tool/flutter_version.txt pins 3.47.8", result.stderr)

    def test_the_pinned_flutter_version_in_prose_is_accepted(self) -> None:
        self.write("tool/flutter_version.txt", "3.47.8\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "This project is pinned to **Flutter 3.47.8**.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_stale_flutter_version_without_the_pin_file_is_ignored(self) -> None:
        # A minimal fixture tree has no pin, so there is nothing to compare
        # against and the rule keeps out of the way.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "This project is pinned to **Flutter 3.29.0**.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_stale_dependency_pin_claim_in_prose_is_reported(self) -> None:
        # The number a developer pastes when `flutter pub get` cannot solve must
        # be the one pubspec declares; a bump that forgets the prose is a lie
        # that still looks like an instruction.
        self.write("pubspec.yaml", "dev_dependencies:\n  sqlite3: ^3.9.2\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "When `sqlite3` fails to solve, the floor is `^3.5.2` on purpose.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("but pubspec.yaml declares ^3.9.2", result.stderr)
        self.assertIn("docs/guide.md", result.stderr)

    def test_history_written_next_to_the_current_pin_passes(self) -> None:
        # Prose may explain why the floor moved by naming the old value, as long
        # as the paragraph also carries the one that is true now.
        self.write("pubspec.yaml", "dev_dependencies:\n  sqlite3: ^3.9.2\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "`sqlite3` sits at `^3.9.2`; it used to be `^3.5.2` to help old SDKs.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_prose_about_the_package_without_a_constraint_is_untouched(self) -> None:
        self.write("pubspec.yaml", "dev_dependencies:\n  sqlite3: ^3.9.2\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "`sqlite3` >=3.6.0 loads its native library through a build hook.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_pin_check_skips_when_the_fixture_has_no_pubspec(self) -> None:
        # Every other fixture in this file has no pubspec.yaml; the pin rule must
        # stay silent rather than invent a default constraint.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nThe `sqlite3` floor is `^1.2.3`.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)


    def test_valid_living_and_archived_documents_pass(self) -> None:
        self.write(
            "docs/archive/review.md",
            "# Historical review\n\n"
            + ARCHIVED_STATUS
            + "\nIt once said the repository only had one open issue.\n",
        )
        self.write(
            "docs/README.md",
            f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n[Historical](archive/review.md)\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Documentation index", result.stdout)

    def test_unindexed_document_is_rejected(self) -> None:
        self.write("docs/extra.md", f"# Extra\n\n{STATUS}\n")

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("docs/extra.md: missing from docs/README.md index", result.stderr)

    def test_missing_status_header_is_rejected(self) -> None:
        self.write("docs/guide.md", "# Guide\n\nThe implementation is `lib/example.dart`.\n")

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("docs/guide.md: missing status header", result.stderr)

    def test_live_stale_issue_claim_is_rejected(self) -> None:
        self.write("README.md", "# Project\n\n现在只剩 #18 开放。\n")

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("README.md: live documentation must not claim", result.stderr)

    def test_unscoped_single_content_source_claim_is_rejected(self) -> None:
        self.write("README.md", "# Project\n\n当前只有一个内容源，Notion 尚未实现。\n")

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("README.md: live documentation must not claim a single content", result.stderr)

    def test_scoped_content_source_wording_passes(self) -> None:
        self.write(
            "README.md",
            "# Project\n\n运行时文章内容源是 no-wave；Notion bundle 导入/导出已实现。\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_category_is_rejected(self) -> None:
        # The category is what tells the reference scan whether a document's
        # file references have to resolve (#438). A document without one
        # would fall out of the scan without anybody noticing.
        self.write(
            "docs/guide.md",
            "# Guide\n\n"
            "> 状态：active ｜ 最后核对：2026-11-16 @ fixture\n"
            "The implementation is `lib/example.dart`.\n",
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing category", result.stderr)

    def test_archived_status_outside_archive_is_rejected(self) -> None:
        self.write(
            "docs/guide.md",
            "# Guide\n\n" + ARCHIVED_STATUS,
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("docs/guide.md: archived documents must live under docs/archive", result.stderr)

    def test_missing_backticked_repository_path_is_rejected(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nThe removed file was `lib/missing.dart`.\n",
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("docs/guide.md:", result.stderr)
        self.assertIn("referenced path does not exist: lib/missing.dart", result.stderr)

    def give_storage_pair(self, code_version: int, doc_version: int, table_top: int) -> None:
        """Writes the two sides the schema-number parity check compares."""
        self.write(
            "lib/core/storage/app_database.dart",
            "class AppDatabase {\n"
            f"  int get schemaVersion => {code_version};\n"
            "}\n",
        )
        self.write(
            "docs/sqlite-storage.md",
            f"# Storage\n\n{STATUS}\n"
            f"`schemaVersion` is {doc_version}.\n\n"
            "| Version | Change |\n"
            "| --- | --- |\n"
            f"| {table_top} | base schema |\n",
        )
        self.write(
            "docs/README.md",
            f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n[Storage](sqlite-storage.md)\n",
        )

    def give_ladder(
        self,
        code_version: int,
        doc_version: int,
        steps: list[int],
        rows: list[tuple[int, str]],
    ) -> None:
        """Writes the two sides the per-step parity compares.

        [steps] are the versions `onUpgrade` migrates through; [rows] are the
        version table's entries, so a fixture can put a row where the ladder has
        no step (or the other way round) and see which of the two files the gate
        blames.
        """
        ladder = "\n".join(
            f"      if (from < {step}) {{" for step in sorted(steps)
        )
        body = "\n".join(f"| {number} | {text} |" for number, text in rows)
        self.write(
            "lib/core/storage/app_database.dart",
            "class AppDatabase {\n"
            f"  int get schemaVersion => {code_version};\n"
            "  Migration get migration => Migration(\n"
            "    onUpgrade: (m, from, to) => transaction(() async {\n"
            f"{ladder}\n"
            "      }),\n"
            "    );\n"
            "}\n",
        )
        self.write(
            "docs/sqlite-storage.md",
            f"# Storage\n\n{STATUS}\n"
            f"`schemaVersion` is {doc_version}.\n\n"
            "| Version | Change |\n"
            "| --- | --- |\n"
            f"{body}\n",
        )
        self.write(
            "docs/README.md",
            f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n[Storage](sqlite-storage.md)\n",
        )

    def test_step_without_a_row_is_rejected(self) -> None:
        # The whole point of going per-version: a table that ends at the right
        # number can still be missing the row a reviewer would have read.
        self.give_ladder(3, 3, [2, 3], [(1, "Initial SQLite schema"), (2, "v2 row")])

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "docs/sqlite-storage.md: AppDatabase migrates through v3 but the "
            "version table has no row for it",
            result.stderr,
        )

    def test_row_without_a_step_needs_a_drop_note(self) -> None:
        # A row for a version nobody migrates through is only honest while it says
        # why - otherwise it reads like a migration that got lost.
        self.give_ladder(
            4,
            4,
            [2, 4],
            [
                (1, "Initial SQLite schema"),
                (2, "v2 row"),
                (3, "A recovery store nobody rebuilt"),
                (4, "v4 row"),
            ],
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "docs/sqlite-storage.md: row v3 has no migration step and no "
            "`dropped in vN` explanation",
            result.stderr,
        )

    def test_drop_note_must_point_at_a_step_that_exists(self) -> None:
        # The exemption is a claim, not a keyword: naming a version the ladder
        # does not have is exactly as misleading as naming nothing.
        self.give_ladder(
            4,
            4,
            [2, 4],
            [
                (1, "Initial SQLite schema"),
                (2, "v2 row"),
                (3, "v3 row (dropped in v9)"),
                (4, "v4 row"),
            ],
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "row v3 says v9 dropped it, and the ladder has no such step",
            result.stderr,
        )

    def test_row_without_a_step_but_a_real_drop_note_passes(self) -> None:
        # The shape of the repository's own v14-v16 rows: kept, explained, and
        # pointing at v22, which is a step.
        self.give_ladder(
            4,
            4,
            [2, 4],
            [
                (1, "Initial SQLite schema"),
                (2, "v2 row"),
                (3, "v3 row (dropped in v4)"),
                (4, "v4 row"),
            ],
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_ladder_comment_naming_the_wrong_version_is_rejected(self) -> None:
        self.give_ladder(
            3,
            3,
            [2, 3],
            [(1, "Initial SQLite schema"), (2, "v2 row"), (3, "v3 row")],
        )
        # Renumbering the ladder without its prose: both files still agree about
        # the numbers, and only the code contradicts itself.
        self.write(
            "lib/core/storage/app_database.dart",
            "class AppDatabase {\n"
            "  int get schemaVersion => 3;\n"
            "  Migration get migration => Migration(\n"
            "    onUpgrade: (m, from, to) => transaction(() async {\n"
            "      if (from < 2) {\n"
            "        // v2 adds a column.\n"
            "      }\n"
            "      if (from < 3) {\n"
            "        // v4 added only an index.\n"
            "      }\n"
            "    }),\n"
            "  );\n"
            "}\n",
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "lib/core/storage/app_database.dart: a `// v4` comment sits inside "
            "the `from < 3` step",
            result.stderr,
        )

    def test_duplicate_and_missing_baseline_rows_are_rejected(self) -> None:
        # Two rows for one version read as coverage while hiding a hole, and a
        # table that never states v1 has nothing for the other rows to count from.
        self.give_ladder(
            2,
            2,
            [2],
            [(2, "v2 row"), (2, "v2 row again")],
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("v2 appears in the version table twice", result.stderr)
        self.assertIn("does not state v1, the baseline", result.stderr)

    def test_step_beyond_the_declared_version_is_rejected(self) -> None:
        # A ladder that migrates past its own `schemaVersion` cannot be
        # documented into consistency, so the gate says so instead of comparing.
        self.give_ladder(
            2,
            2,
            [2, 5],
            [(1, "Initial SQLite schema"), (2, "v2 row")],
        )

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "lib/core/storage/app_database.dart: `if (from < 5)` is outside "
            "2..2 - the versions a ladder may own",
            result.stderr,
        )

    def test_matching_schema_version_passes(self) -> None:
        self.give_storage_pair(1, 1, 1)

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_schema_version_prose_drift_is_rejected(self) -> None:
        # The shape this gate exists for: the code moved, the document did not.
        self.give_storage_pair(2, 1, 1)

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "docs/sqlite-storage.md: says schemaVersion is 1, but AppDatabase says 2",
            result.stderr,
        )

    def test_schema_version_table_drift_is_rejected(self) -> None:
        # A document whose sentence is current but whose table stops one row
        # short still reads as "no such migration" to anyone reviewing a bump.
        self.give_storage_pair(2, 2, 1)

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "docs/sqlite-storage.md: its version table stops at v1 while "
            "AppDatabase is at 2",
            result.stderr,
        )

    def test_missing_database_class_is_reported_not_crashed(self) -> None:
        # A fixture tree without the storage pair must not turn the gate into a
        # traceback: the check compares two documents and skips when either side
        # is absent (in the real repository both are cited paths, so deleting
        # one is caught by the reference check instead).
        self.write(
            "docs/sqlite-storage.md",
            f"# Storage\n\n{STATUS}\n`schemaVersion` is 7.\n",
        )
        self.write(
            "docs/README.md",
            f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n[Storage](sqlite-storage.md)\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_database_without_a_version_accessor_is_rejected(self) -> None:
        self.give_storage_pair(1, 1, 1)
        self.write("lib/core/storage/app_database.dart", "class AppDatabase {}\n")

        result = self.run_check()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "lib/core/storage/app_database.dart: no `int get schemaVersion => N;`",
            result.stderr,
        )


class WorkflowJobNameCheckTest(unittest.TestCase):
    """A document that names a CI job has to name one that exists (#440).

    `docs/troubleshooting.md` once sent a newcomer to
    `.github/workflows/flutter-test.yml` and named three jobs that were all
    spelled differently from the real ones. The sentence was in the document
    for people new to the project, and every piece of evidence it offered
    pointed at something that was not there.
    """

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs").mkdir()
        (self.root / "lib").mkdir()
        (self.root / ".github" / "workflows").mkdir(parents=True)
        self.write("README.md", "# Project\n")
        self.write("lib/example.dart", "void main() {}\n")
        self.write("scripts/run_android.cmd", "@echo off\n")
        self.write("docs/README.md", f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nThe implementation is `lib/example.dart`.\n",
        )
        self.write(
            ".github/workflows/ci.yml",
            "name: CI\non: [push]\njobs:\n"
            "  agent-contract:\n    runs-on: ubuntu-latest\n"
            "  analyze:\n    runs-on: ubuntu-latest\n"
            "  test:\n    runs-on: ubuntu-latest\n",
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(SCRIPT), "--root", str(self.root)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_a_job_name_that_no_workflow_defines_is_reported(self) -> None:
        # The exact error F-017 was: `flutter-analyze` for a job called
        # `analyze`.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The `flutter-analyze` job runs on every pull request.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("names the job `flutter-analyze`", result.stderr)
        self.assertIn("no workflow in .github/workflows defines it", result.stderr)

    def test_a_job_list_naming_a_missing_job_is_reported(self) -> None:
        # The other shape: a parenthesised list of job names, which is how the
        # troubleshooting document writes it.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The workflow has three jobs (`agent-contract`, `analyze`,\n"
            "  `flutter-test`).\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("names the job `flutter-test`", result.stderr)

    def test_the_real_job_names_are_accepted(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The workflow has three jobs (`agent-contract`, `analyze`,\n"
            "  `test`).\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_backticked_word_that_is_not_a_job_is_untouched(self) -> None:
        # The context is what makes the rule decidable. An environment
        # variable, a script path and a Flutter version are backticked words
        # that are not job names, and the rule must not chase them.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "Set `PUB_HOSTED_URL` before running `scripts/run_android.cmd`; the "
            "workflow uses `FLUTTER_VERSION`.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_tree_without_workflows_is_untouched(self) -> None:
        # A minimal fixture tree has no workflows, so there is no job list to
        # compare against and the rule keeps out of the way.
        (self.root / ".github" / "workflows" / "ci.yml").unlink()
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The `flutter-analyze` job runs on every pull request.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)


class ArtifactAndThresholdCheckTest(unittest.TestCase):
    """The numbers a document quotes about a build have to be the ones the
    build uses (#440)."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs").mkdir()
        (self.root / "lib").mkdir()
        (self.root / "tool" / "ci").mkdir(parents=True)
        (self.root / "tool" / "mobile").mkdir(parents=True)
        self.write("README.md", "# Project\n")
        self.write("lib/example.dart", "void main() {}\n")
        self.write("docs/README.md", f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nThe implementation is `lib/example.dart`.\n",
        )
        self.write(
            "tool/mobile/artifact_metadata.py",
            "with (directory / 'SHA256SUMS.txt').open('x') as stream:\n"
            "    pass\n"
            "with (directory / 'BUILD-INFO.txt').open('x') as stream:\n"
            "    pass\n",
        )
        self.write(
            "tool/ci/coverage_threshold.json",
            '{\n  "minimum_line_coverage": 85,\n'
            '  "exclude": ["lib/l10n/app_localizations*.dart"]\n}\n',
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(SCRIPT), "--root", str(self.root)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_an_artifact_file_name_the_script_does_not_write_is_reported(
        self,
    ) -> None:
        # The document tells a person which file inside the downloaded ZIP
        # carries the checksums. A renamed file leaves them looking at a ZIP
        # with nothing in it.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "`SHA256SUMS.txt` checks the download; `BUILD-METADATA.txt` says "
            "what the build was.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("names the artifact file `BUILD-METADATA.txt`", result.stderr)
        self.assertIn(
            "tool/mobile/artifact_metadata.py writes BUILD-INFO.txt, SHA256SUMS.txt",
            result.stderr,
        )

    def test_the_artifact_file_names_the_script_writes_are_accepted(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "`SHA256SUMS.txt` checks the download; `BUILD-INFO.txt` says what "
            "the build was.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_coverage_floor_that_does_not_match_the_json_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The coverage floor is **60%** of lines.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("says the coverage floor is 60%", result.stderr)
        self.assertIn(
            "tool/ci/coverage_threshold.json records minimum_line_coverage 85",
            result.stderr,
        )

    def test_the_coverage_floor_that_matches_the_json_is_accepted(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The coverage floor is **85%** of lines.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_percentage_that_is_not_a_coverage_floor_is_untouched(self) -> None:
        # The rule is about the floor, not about every percentage in the
        # documentation.
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "The battery lasts 90% longer than the previous release.\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)


class PublicModuleIndexCheckTest(unittest.TestCase):
    """The public-module index has to point at things that exist (#444).

    The index exists because a reader could not find the capabilities that
    were already built. A row pointing at a renamed symbol sends them
    looking for something that is not there, and they conclude the
    capability does not exist - the belief the index was written to remove.
    """

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs").mkdir()
        (self.root / "lib" / "core" / "design" / "components").mkdir(parents=True)
        self.write("README.md", "# Project\n")
        self.write("docs/README.md", f"# Docs\n\n{STATUS}\n[Architecture](architecture.md)\n")
        self.write(
            "lib/core/design/components/no_wave_skeleton.dart",
            "class NoWaveSkeleton extends StatelessWidget {\n"
            "  const NoWaveSkeleton({super.key});\n}\n",
        )
        self.write(
            "docs/architecture.md",
            f"# Architecture\n\n{STATUS}\n"
            "## 公共模块索引\n\n"
            "| 能力 | 入口符号 | 文件 | 用法 |\n"
            "| --- | --- | --- | --- |\n"
            "| 骨架屏 | `NoWaveSkeleton` | "
            "`lib/core/design/components/no_wave_skeleton.dart` | 加载中的占位块 |\n",
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(SCRIPT), "--root", str(self.root)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_a_symbol_the_file_does_not_declare_is_reported(self) -> None:
        self.write(
            "docs/architecture.md",
            f"# Architecture\n\n{STATUS}\n"
            "## 公共模块索引\n\n"
            "| 能力 | 入口符号 | 文件 | 用法 |\n"
            "| --- | --- | --- | --- |\n"
            "| 骨架屏 | `NoWaveSkeletonXX` | "
            "`lib/core/design/components/no_wave_skeleton.dart` | 加载中的占位块 |\n",
        )

        result = self.run_check()

        self.assertEqual(result.returncode, 1)
        self.assertIn("names `NoWaveSkeletonXX`", result.stderr)
        self.assertIn("does not declare it", result.stderr)

    def test_the_symbol_the_file_declares_is_accepted(self) -> None:
        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stderr)


class NativePathsAndJdkVersionTest(unittest.TestCase):
    """Native platform directory paths (#437) and JDK version pin (#440)."""

    def setUp(self) -> None:
        self._tmp = TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.write("README.md", "# Fixture\n\nUses JDK 17.\n")
        self.write("lib/example.dart", "// fixture\n")
        self.write("android/app/build.gradle", "// fixture\n")
        self.write("ios/Podfile", "# fixture\n")
        self.write("macos/Runner/Info.plist", "<plist/>\n")
        self.write("windows/runner/main.cpp", "// fixture\n")
        self.write(
            ".github/workflows/ci.yml",
            "name: CI\njobs:\n  android:\n    steps:\n"
            "      - name: Set up Java 17\n"
            "        with:\n"
            "          java-version: '17'\n",
        )
        self.write("docs/README.md", f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n")
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\n"
            "Uses `android/app/build.gradle`, `ios/Podfile`, "
            "`macos/Runner/Info.plist`, and `windows/runner/main.cpp` with JDK 17.\n",
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(SCRIPT), "--root", str(self.root)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_existing_native_paths_and_matching_jdk_pass(self) -> None:
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_android_path_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nMissing `android/app/nonexistent.gradle`.\n",
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("android/app/nonexistent.gradle", result.stderr)

    def test_missing_ios_path_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nMissing `ios/Runner/NonExistent.plist`.\n",
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("ios/Runner/NonExistent.plist", result.stderr)

    def test_missing_macos_path_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nMissing `macos/Runner/NonExistent.plist`.\n",
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("macos/Runner/NonExistent.plist", result.stderr)

    def test_missing_windows_path_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nMissing `windows/runner/missing.cpp`.\n",
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("windows/runner/missing.cpp", result.stderr)

    def test_recreated_exempt_native_path_is_reported(self) -> None:
        self.write(
            "docs/README.md",
            f"# Docs\n\n{STATUS}\n[Guide](guide.md)\n[DL](deep-links.md)\n",
        )
        self.write(
            "docs/deep-links.md",
            f"# Deep Links\n\n{STATUS}\nPending `ios/Runner/Runner.entitlements`.\n",
        )
        # Missing -> passes because exempted for docs/deep-links.md
        ok_result = self.run_check()
        self.assertEqual(ok_result.returncode, 0, ok_result.stderr)

        # Recreated -> fails so maintainer updates exemption
        self.write("ios/Runner/Runner.entitlements", "<plist/>\n")
        fail_result = self.run_check()
        self.assertEqual(fail_result.returncode, 1)
        self.assertIn("ios/Runner/Runner.entitlements is listed as removed", fail_result.stderr)

    def test_mismatched_jdk_version_is_reported(self) -> None:
        self.write(
            "docs/guide.md",
            f"# Guide\n\n{STATUS}\nBuild requires Java 21.\n",
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("says Java/JDK 21", result.stderr)
        self.assertIn("pins java-version 17", result.stderr)


if __name__ == "__main__":
    unittest.main()
