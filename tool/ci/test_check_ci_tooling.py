"""Tests for the CI-tooling self-consistency check (R1/R2)."""

from __future__ import annotations

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import check_ci_tooling as checker


class CiToolingCheckTest(unittest.TestCase):
    def _root(self, base: Path) -> Path:
        (base / 'tool/ci').mkdir(parents=True)
        (base / 'docs/quality').mkdir(parents=True)
        (base / 'docs/adr').mkdir(parents=True)
        (base / 'tool/ci/test_ci_scripts.sh').write_text('#!/usr/bin/env bash\n', 'utf-8')
        return base

    def _write(self, base: Path, relative: str, text: str) -> None:
        path = base / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, 'utf-8')

    def test_cited_gate_that_exists_passes(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(base, 'tool/ci/check_real.sh', '#!/usr/bin/env bash\n')
            self._write(
                base,
                'docs/ci-observability.md',
                '| 真门 | `tool/ci/check_real.sh` |\n',
            )
            self.assertEqual(checker.check_document_paths(base), [])

    def test_cited_gate_that_does_not_exist_fails(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(
                base,
                'docs/adr/0099-x.md',
                '这条被 `tool/ci/check_ghost.sh` 的 schema 表规则挡住。\n',
            )
            violations = checker.check_document_paths(base)
        self.assertEqual(len(violations), 1, violations)
        self.assertIn('check_ghost.sh', violations[0])
        self.assertIn('is not in the', violations[0])

    def test_a_line_that_says_it_is_planned_passes(self) -> None:
        for marker in ('拟', '尚未', 'proposed'):
            with self.subTest(marker=marker):
                with TemporaryDirectory() as tmp:
                    base = self._root(Path(tmp))
                    self._write(
                        base,
                        'docs/adr/0099-x.md',
                        f'未来可加 `tool/ci/check_future.sh`（{marker}）。\n',
                    )
                    self.assertEqual(checker.check_document_paths(base), [])

    def test_a_glob_pattern_passes(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(
                base,
                'docs/ci-observability.md',
                '复制 `tool/ci/check_*.sh` 的形状。\n',
            )
            self.assertEqual(checker.check_document_paths(base), [])

    def test_dated_snapshots_are_exempt(self) -> None:
        # `docs/archive/**` and `docs/code-audit.md` are records of what the tree
        # looked like. Making them pass a freshness check would mean rewriting
        # history, which destroys the reason they exist - so R1 does not read
        # them, and this test pins that it stays that way.
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(
                base,
                'docs/archive/review-2026-11-02.md',
                '当时没有 `tool/ci/check_never_merged.sh`。\n',
            )
            self._write(
                base,
                'docs/code-audit.md',
                '曾经设想 `tool/ci/check_abandoned.sh`。\n',
            )
            self.assertEqual(checker.check_document_paths(base), [])

    def test_gate_with_paired_python_test_passes(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(base, 'tool/ci/check_new.sh', '#!/usr/bin/env bash\n')
            self._write(base, 'tool/ci/test_check_new.py', 'import unittest\n')
            self.assertEqual(checker.check_gates_are_tested(base), [])

    def test_gate_named_in_shell_fixtures_passes(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(base, 'tool/ci/check_shell.sh', '#!/usr/bin/env bash\n')
            self._write(
                base,
                'tool/ci/test_ci_scripts.sh',
                'bash "$tmp/tool/ci/check_shell.sh" >/dev/null\n',
            )
            self.assertEqual(checker.check_gates_are_tested(base), [])

    def test_gate_without_any_self_test_fails(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(base, 'tool/ci/check_lonely.py', 'print(1)\n')
            violations = checker.check_gates_are_tested(base)
        self.assertEqual(len(violations), 1, violations)
        self.assertIn('no self-test', violations[0])
        self.assertIn('test_check_lonely.py', violations[0])

    def test_non_script_gates_are_ignored(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(base, 'tool/ci/check_notes.md', 'docs only\n')
            self.assertEqual(checker.check_gates_are_tested(base), [])

    def test_usage_is_enforced(self) -> None:
        self.assertEqual(checker.main(['check_ci_tooling.py', '--root']), 2)
        self.assertEqual(checker.main(['check_ci_tooling.py', 'extra', 'x']), 2)

    def test_main_reports_a_clean_tree(self) -> None:
        with TemporaryDirectory() as tmp:
            base = self._root(Path(tmp))
            self._write(base, 'tool/ci/check_ok.sh', '#!/usr/bin/env bash\n')
            self._write(base, 'tool/ci/test_check_ok.py', 'import unittest\n')
            self.assertEqual(checker.main(['x', '--root', str(base)]), 0)


if __name__ == '__main__':
    unittest.main()
