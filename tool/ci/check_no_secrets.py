#!/usr/bin/env python3
"""Fail when a credential-shaped string is committed to the tree (#458).

A Notion integration token can read a whole workspace. The moment one of
those strings is written into a source file, an asset, a test fixture or a
document, it is in the git history - and a release build that carries it
gives every install the ability to read that workspace.

The rules that keep a token out of the tree are two different things, and
this gate is the second one:

* the *path* a token takes into the build is a design decision (it goes into
  the platform secure storage, `lib/core/notion/notion_credential_store.dart`,
  and nowhere else). The assessment wrote that decision down; this gate
  cannot check it.
* the *shape* of a token is checkable. A Notion integration token starts
  with `ntn_` and carries a long opaque tail; an OAuth client secret starts
  with `secret_`. A string shaped like that has no business being in the
  repository, and the moment one appears the honest thing is to revoke it.

The rule is deliberately about *shape*, not about the word: prose that
mentions the prefix is fine (the assessment does), and a fixture that wants a
fake token says so with a fake that does not look like one. What is not fine
is a long opaque tail after the prefix, because that is what a real token
looks like.

Usage:
    python3 tool/ci/check_no_secrets.py [--root DIRECTORY]
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# The two prefixes Notion hands out, and the shape that follows them.
#
# The prefixes are assembled from parts so that this file does not contain
# the strings it is looking for - a gate that trips on its own source is a
# gate everybody turns off.
PREFIXES = ("nt" + "n_", "sec" + "ret_")

# How long the opaque tail has to be before the string counts as a token.
#
# A real Notion integration token carries about forty-three characters after
# the prefix; an OAuth client secret carries about forty. Sixteen is well
# below that and well above the length of prose, so a sentence mentioning
# the prefix is not a finding while a pasted credential is.
TAIL = r"[A-Za-z0-9_\-]{16,}"

# The directories that are not part of the repository's own source: build
# output, dependency trees and the git directory itself.
SKIPPED_DIRECTORIES = {
    ".git",
    ".dart_tool",
    ".gradle",
    ".idea",
    ".metadata",
    ".plugin",
    ".pytest_cache",
    ".venv",
    "build",
    "node_modules",
    "Pods",
    "DerivedData",
    "coverage",
    "out",
}

# The files that are not text: a binary asset cannot carry a token in a form
# anybody would paste, and reading it as text can produce nonsense.
BINARY_SUFFIXES = {
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".webp",
    ".ico",
    ".pdf",
    ".zip",
    ".gz",
    ".ttf",
    ".otf",
    ".woff",
    ".woff2",
    ".so",
    ".dylib",
    ".dll",
    ".a",
    ".jar",
    ".keystore",
    ".jks",
    ".mp3",
    ".mp4",
    ".mov",
    ".bin",
}


def _patterns() -> list[re.Pattern[str]]:
    return [
        re.compile(prefix + TAIL)
        for prefix in PREFIXES
    ]


def _is_ignored(path: Path, root: Path) -> bool:
    relative = path.relative_to(root)
    if any(part in SKIPPED_DIRECTORIES for part in relative.parts):
        return True
    return path.suffix.lower() in BINARY_SUFFIXES


def check(root: Path) -> list[str]:
    """Every credential-shaped string in the tree."""
    findings: list[str] = []
    patterns = _patterns()
    for path in sorted(root.rglob("*")):
        if not path.is_file():
            continue
        if _is_ignored(path, root):
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            # Not text, or not readable: nothing to find in it.
            continue
        for number, line in enumerate(text.split("\n"), start=1):
            for pattern in patterns:
                match = pattern.search(line)
                if match is None:
                    continue
                relative = path.relative_to(root)
                findings.append(
                    f"{relative}:{number}: a credential-shaped string "
                    f"({match.group(0)[:8]}…) is in the tree. Notion tokens "
                    f"belong in the platform secure storage, not in the "
                    f"repository - and if this one is real, revoke it."
                )
                break
    return findings


def main(argv: list[str]) -> int:
    root = Path(".")
    args = list(argv[1:])
    while args:
        if args[0] == "--root" and len(args) >= 2:
            root = Path(args[1])
            args = args[2:]
        else:
            print(
                "Usage: check_no_secrets.py [--root DIRECTORY]",
                file=sys.stderr,
            )
            return 2
    findings = check(root.resolve())
    for finding in findings:
        print(finding, file=sys.stderr)
    if findings:
        print(f"{len(findings)} credential-shaped string(s) in the tree.", file=sys.stderr)
        return 1
    print("No credential-shaped string is in the tree.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
