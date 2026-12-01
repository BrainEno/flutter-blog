#!/usr/bin/env python3
"""Keep the gate layer honest in both directions (#403 follow-up).

Two failures this repository has actually hit, in this session's history:

* `docs/quality/check-checklist.md` and an ADR describing a gate that was never
  merged. The docs stayed green, so the next reader went looking for a script
  that did not exist - and the fix looked like "delete the docs" rather than
  "the claim was wrong".
* A new `tool/ci/check_*` script landing with no fixture, which is how a gate
  quietly stops being a gate: nobody can tell whether it still bites.

So:

R1 - a document whose job is to describe the *current* tree may only name
     script paths that exist. That is `AGENTS.md`, the CI/architecture/storage
     documents and `docs/adr/*.md`. Deliberately outside R1: `docs/archive/**`
     and `docs/code-audit.md` (dated snapshots - rewriting a record to make a
     check pass would destroy its value), and the planning documents
     (`docs/multi-source-program.md`, `docs/notion-content-source-assessment.md`)
     where naming a script a future PR should add is the point. A planned gate is written about in words, or the line
     says it is planned (`拟`, `尚未`, `proposed`, `planned`, `would`).
R2 - every `tool/ci/check_*` has a self-test: either `tool/ci/test_<name>.py`
     (which CI runs via `unittest discover -s tool/ci -p 'test_check*.py'`) or
     fixture cases inside `tool/ci/test_ci_scripts.sh`.

Both are read-only and both take `--root` so the fixtures can point them at a
scratch tree.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# Files whose contract is "these gates exist right now". A proposal document is
# deliberately not in this list: naming a script a future PR should add is its
# job (docs/multi-source-program.md does exactly that, and stays honest).
GATE_DOCUMENTS = [
    Path('AGENTS.md'),
    Path('docs/ci-observability.md'),
    Path('docs/architecture.md'),
    Path('docs/sqlite-storage.md'),
    Path('docs/releasing.md'),
]
GATE_DOCUMENT_GLOBS = [Path('docs/adr')]

# A path ending in a script extension, inside backticks or a markdown link.
SCRIPT_REF = re.compile(r'[`\(/]((?:tool|scripts)/[\w./-]*\.(?:sh|py|dart|yml))')

# Words that mark "this does not exist yet, and the line says so".
PLANNED = re.compile(r'拟|尚未|计划|待补|proposed|planned|would |if added|not yet')


def _gate_documents(root: Path) -> list[Path]:
    documents = [relative for relative in GATE_DOCUMENTS if (root / relative).is_file()]
    for directory in GATE_DOCUMENT_GLOBS:
        documents.extend(
            path.relative_to(root) for path in sorted((root / directory).glob('*.md'))
        )
    return documents


def check_document_paths(root: Path) -> list[str]:
    """R1: every script path named by a gate-describing document must exist."""
    violations: list[str] = []
    for relative in _gate_documents(root):
        text = (root / relative).read_text(encoding='utf-8')
        for number, line in enumerate(text.split('\n'), start=1):
            for match in SCRIPT_REF.finditer(line):
                cited = match.group(1)
                if '*' in cited or PLANNED.search(line):
                    continue
                if not (root / cited).exists():
                    violations.append(
                        f'{relative}:{number}: cites {cited}, which is not in the '
                        'tree; a gate that is only planned must say so on the same '
                        'line, or belong to a planning document that R1 skips'
                    )
    return violations


def check_gates_are_tested(root: Path) -> list[str]:
    """R2: every `tool/ci/check_*` gate has a fixture that exercises it."""
    directory = root / 'tool/ci'
    if not directory.is_dir():
        return []
    self_test = root / 'tool/ci/test_ci_scripts.sh'
    shell_fixtures = self_test.read_text(encoding='utf-8') if self_test.is_file() else ''
    violations: list[str] = []
    for gate in sorted(directory.glob('check_*')):
        if gate.suffix not in {'.sh', '.py'}:
            continue
        paired = directory / f'test_{gate.stem}.py'
        if paired.is_file():
            continue
        # Shell-side fixtures name the script they exercise.
        if gate.name in shell_fixtures:
            continue
        violations.append(
            f'tool/ci/{gate.name}: no self-test. Add tool/ci/test_{gate.stem}.py '
            f'(CI runs `unittest discover -s tool/ci -p \'test_check*.py\'`) or '
            'fixture cases in tool/ci/test_ci_scripts.sh - a gate nobody exercises '
            'cannot be told apart from a gate that stopped working.'
        )
    return violations


def check(root: Path) -> list[str]:
    return check_document_paths(root) + check_gates_are_tested(root)


def main(argv: list[str]) -> int:
    root = Path('.')
    if len(argv) > 1:
        if argv[1] != '--root' or len(argv) != 3:
            print('Usage: check_ci_tooling.py [--root DIRECTORY]', file=sys.stderr)
            return 2
        root = Path(argv[2])
    violations = check(root)
    for violation in violations:
        print(violation, file=sys.stderr)
    if violations:
        print(f'{len(violations)} CI-tooling violation(s).', file=sys.stderr)
        return 1
    print('CI gate layer is self-consistent: cited gates exist, every gate is tested.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv))
