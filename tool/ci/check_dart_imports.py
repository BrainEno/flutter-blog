#!/usr/bin/env python3
"""Keep the Dart import graph acyclic, and keep imports that are actually used.

Two failures this repository can still walk into, both of which are invisible
until they are expensive:

* A circular import. Dart allows it, so nothing complains; the cost shows up
  later as a file that cannot be moved, a class that cannot be extracted, and
  a reader who cannot tell which of two imports owns a name. The Notion import
  domain had four files in one cycle and the router had a cycle through two
  of its own pages - all of it legal, all of it a trap.
* An import nobody uses. The analyzer can say so, but only where it is
  running; a path that is not covered by `flutter analyze` keeps its imports
  forever. An import that is never used is still a dependency: it keeps the
  two files coupled, and it is the reason a cycle can form at all.

This reads the source textually, the same way a reviewer would, so it needs no
Dart SDK and runs in the fast CI job. It is deliberately conservative: it
reports a cycle or an unused import, and it never tries to be a type checker.

Usage:
    python3 tool/ci/check_dart_imports.py [--root DIRECTORY] [--scope lib|all]
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# A `package:belog/...` URI. Only the app's own libraries matter: a cycle
# through a third-party package is not this repository's problem.
BELOG_URI = re.compile(
    r"""^\s*(?:import|export)\s+['"](package:belog/[^'"]+)['"]\s*;?\s*$""",
    re.MULTILINE,
)
# The same, but keeping the `show`/`hide`/`as` clauses that follow.
DIRECTIVE = re.compile(
    r"""^[ \t]*(?P<kind>import|export)[ \t]+['"](?P<uri>[^'"]+)['"]"""
    r"""(?P<clause>[^;]*);""",
    re.MULTILINE,
)
PART = re.compile(r"""^[ \t]*part[ \t]+['"]([^'"]+)['"]\s*;""", re.MULTILINE)
PART_OF = re.compile(r"""^[ \t]*part[ \t]+of[ \t]+['"]([^'"]+)['"]\s*;""", re.MULTILINE)

# Top-level declarations a library exposes. Private ones (leading underscore)
# are not part of a library's namespace for another file.
#
# The function pattern deliberately stops at the opening parenthesis: Dart
# signatures run over several lines and their parameter lists contain
# braces, so anything that tries to match a whole signature will miss real
# declarations. What matters here is the name, not the shape of the body.
DECLARATIONS = (
    re.compile(r"^(?:abstract\s+|sealed\s+|final\s+|base\s+|interface\s+|mixin\s+)*"
               r"class\s+([A-Za-z_][\w]*)", re.MULTILINE),
    re.compile(r"^enum\s+([A-Za-z_][\w]*)", re.MULTILINE),
    re.compile(r"^mixin\s+([A-Za-z_][\w]*)", re.MULTILINE),
    re.compile(r"^extension\s+([A-Za-z_][\w]*)", re.MULTILINE),
    re.compile(r"^typedef\s+([A-Za-z_][\w]*)", re.MULTILINE),
    # Top-level function: `Type name(` at column 0. The type may be generic,
    # nullable, or a function type - but it never contains a parenthesis,
    # which is what stops the pattern from eating a call.
    re.compile(r"^([A-Za-z_][\w<>,\.\?\[\]\s]*?)\s+([a-zA-Z_]\w*)"
               r"(?:<[^>]*>)?\s*\(", re.MULTILINE),
    # Top-level variable: `const/var/final [Type] name =`.
    re.compile(r"^(?:const|final|late\s+final|var)\s+"
               r"(?:[A-Za-z_][\w<>,\.\?\[\]\s]*?\s+)?([A-Za-z_]\w*)\s*=", re.MULTILINE),
)


class Library:
    """One Dart file, with the facts the checks need about it."""

    def __init__(self, path: Path, root: Path, source: str):
        self.path = path
        self.rel = path.relative_to(root).as_posix()
        self.source = source
        self.imports: list[tuple[str, str]] = []   # (uri, clause)
        self.exports: list[tuple[str, str]] = []
        self.parts: list[str] = []
        self.part_of: str | None = None
        self.declared: set[str] = set()
        self.has_extension = False
        self._parse()

    def _parse(self) -> None:
        for match in DIRECTIVE.finditer(self.source):
            uri = match.group("uri")
            clause = (match.group("clause") or "").strip()
            if match.group("kind") == "import":
                self.imports.append((uri, clause))
            else:
                self.exports.append((uri, clause))
        self.parts = PART.findall(self.source)
        part_of = PART_OF.search(self.source)
        if part_of:
            self.part_of = part_of.group(1)
        for pattern in DECLARATIONS:
            for found in pattern.findall(self.source):
                # The last group is the name: the function pattern also
                # captures the return type in its first group.
                name = found if isinstance(found, str) else found[-1]
                if name and not name.startswith("_"):
                    self.declared.add(name)
        self.has_extension = bool(
            re.search(r"^extension\s+[A-Za-z_][\w]*", self.source, re.MULTILINE)
        )


def resolve(uri: str, root: Path) -> Path | None:
    """Map a `package:belog/x/y.dart` URI onto a file in the tree."""
    if not uri.startswith("package:belog/"):
        return None
    candidate = root / "lib" / uri[len("package:belog/"):]
    return candidate if candidate.is_file() else None


def collect(root: Path, scope: str) -> dict[str, Library]:
    libraries: dict[str, Library] = {}
    roots = [root / "lib"]
    if scope == "all":
        roots.append(root / "test")
    for base in roots:
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*.dart")):
            source = path.read_text(encoding="utf-8")
            libraries[path.relative_to(root).as_posix()] = Library(path, root, source)
    return libraries


def body_without_directives(source: str) -> str:
    """The file's text with its import/export lines removed.

    An import is only "used" by something other than another import line.
    """
    kept = [
        line
        for line in source.split("\n")
        if not re.match(r"^\s*(?:import|export|part)\b", line)
    ]
    return "\n".join(kept)


def part_owner(library: Library, libraries: dict[str, Library]) -> Library | None:
    """The library a `part` file belongs to, if any."""
    if library.part_of is None:
        return None
    for other in libraries.values():
        if other.path.name == library.part_of:
            return other
    return None


def effective_imports(library: Library,
                       libraries: dict[str, Library]) -> list[tuple[str, str]]:
    """The imports that apply to a file.

    A `part` file has no imports of its own - it lives inside its owner's
    library and sees the owner's imports. So the question "is this import
    used?" has to be asked against the owner.
    """
    owner = part_owner(library, libraries)
    if owner is not None:
        return owner.imports
    return library.imports


def body_of(library: Library, libraries: dict[str, Library]) -> str:
    """The text an import could be used from.

    For a library with `part` files, the parts' text counts too: the parts
    share the owner's namespace, so a name used only inside a part still
    means the owner's import is used.
    """
    text = body_without_directives(library.source)
    for part_uri in library.parts:
        target = (library.path.parent / part_uri).resolve()
        for other in libraries.values():
            if other.path == target:
                text += "\n" + body_without_directives(other.source)
                break
    return text


def find_cycles(libraries: dict[str, Library], root: Path) -> list[list[str]]:
    """Every group of files that import each other, in one place."""
    graph: dict[str, set[str]] = {}
    for rel, library in libraries.items():
        deps: set[str] = set()
        for uri, _clause in effective_imports(library, libraries):
            target = resolve(uri, root)
            if target is None:
                continue
            target_rel = target.relative_to(root).as_posix()
            if target_rel in libraries:
                deps.add(target_rel)
        graph[rel] = deps

    index: dict[str, int] = {}
    low: dict[str, int] = {}
    on_stack: dict[str, bool] = {}
    stack: list[str] = []
    counter = [0]
    groups: list[list[str]] = []

    def visit(node: str) -> None:
        index[node] = low[node] = counter[0]
        counter[0] += 1
        stack.append(node)
        on_stack[node] = True
        for dep in sorted(graph[node]):
            if dep not in index:
                visit(dep)
                low[node] = min(low[node], low[dep])
            elif on_stack.get(dep):
                low[node] = min(low[node], index[dep])
        if low[node] == index[node]:
            component: list[str] = []
            while True:
                member = stack.pop()
                on_stack[member] = False
                component.append(member)
                if member == node:
                    break
            if len(component) > 1:
                groups.append(sorted(component))

    for node in sorted(graph):
        if node not in index:
            visit(node)
    return groups


def find_unused_imports(libraries: dict[str, Library], root: Path) -> list[str]:
    """Imports that contribute no name the importing file uses."""
    problems: list[str] = []
    exported: dict[str, set[str]] = {}

    def names_of(rel: str, seen: set[str]) -> set[str]:
        if rel in exported:
            return exported[rel]
        if rel in seen:
            return set()
        seen.add(rel)
        library = libraries[rel]
        names = set(library.declared)
        # A `part` shares its owner's namespace, so the names a part declares
        # are part of what the owner exposes. Leaving them out here makes a
        # correct import look unused: `blog_upload_bloc.dart` declares no
        # event of its own, and every event lives in its part file.
        for part_uri in library.parts:
            target = (library.path.parent / part_uri).resolve()
            for other_rel, other in libraries.items():
                if other.path == target:
                    names |= other.declared
                    break
        for uri, _clause in library.exports:
            target = resolve(uri, root)
            if target is None:
                continue
            target_rel = target.relative_to(root).as_posix()
            if target_rel in libraries:
                names |= names_of(target_rel, seen)
        exported[rel] = names
        return names

    for rel, library in sorted(libraries.items()):
        if library.part_of is not None:
            continue  # a part file cannot have imports of its own
        text = body_of(library, libraries)
        for uri, clause in library.imports:
            if not uri.startswith("package:belog/"):
                continue
            target = resolve(uri, root)
            if target is None:
                continue
            target_rel = target.relative_to(root).as_posix()
            if target_rel not in libraries:
                continue
            other = libraries[target_rel]
            names = names_of(target_rel, set())
            show = re.search(r"\bshow\s+([^;]+)$", clause)
            hide = re.search(r"\bhide\s+([^;]+)$", clause)
            if show:
                names = {n for n in names if n in show.group(1).split()}
            if hide:
                names = {n for n in names if n not in hide.group(1).split()}
            if not names:
                # A library with no public names can only be imported for a
                # side effect, and Dart libraries have none.
                problems.append(
                    f"{rel}: imports {uri}, which exposes no public name"
                )
                continue
            used = False
            for name in names:
                if re.search(rf"\b{re.escape(name)}\b", text):
                    used = True
                    break
            if not used and not other.has_extension:
                problems.append(
                    f"{rel}: imports {uri}, but uses none of the names it "
                    f"provides ({', '.join(sorted(names)[:6])})"
                )
    return problems


def check(root: Path, scope: str) -> list[str]:
    libraries = collect(root, scope)
    problems: list[str] = []
    for group in find_cycles(libraries, root):
        problems.append(
            "circular import: "
            + " -> ".join(group)
            + " -> "
            + group[0]
        )
    problems.extend(find_unused_imports(libraries, root))
    return problems


def main(argv: list[str]) -> int:
    root = Path(".")
    scope = "all"
    args = list(argv[1:])
    while args:
        if args[0] == "--root" and len(args) >= 2:
            root = Path(args[1])
            args = args[2:]
        elif args[0] == "--scope" and len(args) >= 2:
            scope = args[1]
            args = args[2:]
        else:
            print(
                "Usage: check_dart_imports.py [--root DIRECTORY] "
                "[--scope lib|all]",
                file=sys.stderr,
            )
            return 2
    problems = check(root.resolve(), scope)
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print(f"{len(problems)} Dart import violation(s).", file=sys.stderr)
        return 1
    print("Dart imports are acyclic and used.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
