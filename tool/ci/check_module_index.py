#!/usr/bin/env python3
"""Keep the public module index true to the code (#444).

The index in `docs/architecture.md` was written to stop a page from writing
a second copy of something the repository already has. It did not stop
anything, and the reason was not that the rule was wrong: it was that the
rule was a paragraph. Three times in the review that produced it, a page
re-implemented a shared component the table already named - the pressable
surface (`NoWavePressable`), the opacity ladder (`NoWaveOpacity`), the
account-scoped badge (`AccountScopedCountCubit`). Nobody ignored the table.
Nobody could find it.

So the index became `docs/module-index.json` - a directory a program can
read - plus `tool/module_index.py`, which is how you search it, plus this
gate, which is what keeps it from rotting. Five rules, all of them about
the same thing: the directory has to describe the tree that is actually
there.

R1 - the index is well formed. Every entry names a capability, an entry
     symbol, a file, a usage, a kind and a group; no public name is
     claimed by two entries; no capability is written twice; every entry
     has keywords, because an entry nobody can search for is an entry
     that does not answer the question it was added for.
R2 - every entry points at something real: the file exists, and the file
     still declares the symbol the entry names (and the companion names
     the entry claims for the same file).
R3 - every public name in the scanned directories is claimed by the index.
     This is the rule that does the work. A new shared component that
     nobody wrote down is exactly the kind of thing that gets written a
     second time, so the gate reports it instead of letting it pass.
R4 - the rendered tables agree with the JSON. The JSON is the source of
     truth and the tables are generated from it; a table that was edited
     by hand, or a JSON that was changed without re-rendering, is a second
     truth, and the whole point is that there is only one.
R5 - an exemption still refers to something. An exemption for a name that
     has been deleted is a hole nobody is watching: it lets a broken
     reference through and hides the fact that the file moved. An
     exemption without a reason is a decision nobody can audit.

Usage:
    python3 tool/ci/check_module_index.py [--root DIRECTORY]
"""

from __future__ import annotations

import sys
from pathlib import Path

# The index itself, the search entry point and the rules live next to the
# tool rather than in it, so that `python3 tool/module_index.py verify`
# and this gate cannot answer differently.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import module_index  # noqa: E402


def check(root: Path) -> list[str]:
    """Every way the index can disagree with the tree."""
    try:
        index = module_index.load_index(root)
    except module_index.IndexFormatError as error:
        return [str(error)]
    return module_index.check(root, index)


def main(argv: list[str]) -> int:
    root = Path(".")
    args = list(argv[1:])
    while args:
        if args[0] == "--root" and len(args) >= 2:
            root = Path(args[1])
            args = args[2:]
        else:
            print(
                "Usage: check_module_index.py [--root DIRECTORY]",
                file=sys.stderr,
            )
            return 2

    problems = check(root.resolve())
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print(f"{len(problems)} public-module-index violation(s).", file=sys.stderr)
        return 1
    print(
        "The public module index agrees with the code, and the rendered "
        "tables agree with the index."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
