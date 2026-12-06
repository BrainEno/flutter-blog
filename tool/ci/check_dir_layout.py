#!/usr/bin/env python3
"""Keep the directory names in `lib/` to one spelling each (#420).

This repository carried two spellings of the same idea: `usecase` and
`usecases`, `bloc` and `blocs`, `repository` and `repositories`, and - under
`lib/features/user/` - two separate roots for the same layer. Nothing broke
because Dart does not care what a directory is called, which is exactly the
problem: the cost of the drift was paid by whoever had to answer "where does
this go", and the answer was "either".

The names are now fixed, and this script keeps them fixed. The rules are
about the three names that drifted, not about every directory in the tree -
a feature may organise its own subdirectories by business area, and that is
its business.

* one spelling per layer: `usecases`, `repositories`, `bloc`. The other
  spelling of each is refused wherever it appears.
* each layer directory lives where it belongs: `usecases` under a domain,
  `repositories` under a data or a domain, `bloc` under a presentation.
* a feature has one root per layer. `user/bloc/` beside
  `user/presentation/bloc/` was the shape this rule exists to stop, and a
  reader looking at `user/bloc/` would think `user_edit_bloc` was not part
  of the UI layer.

The script reads the tree rather than a list of known files, so a new
feature is checked the moment its directory appears.
"""

from __future__ import annotations

import sys
from pathlib import Path

# The spellings that are refused, and the one that replaced each of them.
SPELLINGS = {
    "usecase": "usecases",
    "blocs": "bloc",
    "repository": "repositories",
}

# Where the kept spelling is allowed to appear, as a suffix of the path
# that leads to it. `lib/core/usecases` is the UseCase abstraction itself
# and sits in the core layer rather than in a domain, so it is listed too.
ALLOWED = {
    "usecases": ("/domain/usecases", "/core/usecases"),
    "repositories": ("/data/repositories", "/domain/repositories"),
    "bloc": ("/presentation/bloc",),
}


def check(root: Path) -> list[str]:
    """Every directory-name problem in the tree."""
    problems: list[str] = []
    lib = root / "lib"
    if not lib.is_dir():
        return ["lib: directory is missing"]

    for directory in sorted(lib.rglob("*")):
        if not directory.is_dir():
            continue
        name = directory.name
        relative = directory.relative_to(root).as_posix()
        if name in SPELLINGS:
            problems.append(
                f"{relative}: the directory is called `{name}`, and the tree "
                f"also has `{SPELLINGS[name]}`; one layer, one spelling"
            )
            continue
        allowed = ALLOWED.get(name)
        if allowed is None:
            continue
        if not any(relative.endswith(suffix) for suffix in allowed):
            problems.append(
                f"{relative}: `{name}` belongs under "
                f"{' or '.join(suffix.strip('/') for suffix in allowed)}"
            )

    # A feature has one root per layer: the layer directory is under the
    # layer it belongs to, not beside it.
    features = lib / "features"
    if features.is_dir():
        for feature in sorted(features.iterdir()):
            if not feature.is_dir():
                continue
            relative = feature.relative_to(root).as_posix()
            for child in sorted(feature.iterdir()):
                if child.is_dir() and child.name in ALLOWED:
                    problems.append(
                        f"{relative}/{child.name}: the {child.name} layer "
                        f"belongs under presentation/, not beside it"
                    )
    return problems


def main(argv: list[str]) -> int:
    root = Path(".")
    if len(argv) > 1:
        if argv[1] != "--root" or len(argv) != 3:
            print("Usage: check_dir_layout.py [--root DIRECTORY]", file=sys.stderr)
            return 2
        root = Path(argv[2])
    problems = check(root)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        print(f"{len(problems)} directory-layout violation(s).", file=sys.stderr)
        return 1
    print("Every layer directory has one name, and every feature has one root per layer.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
