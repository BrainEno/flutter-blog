#!/usr/bin/env python3
"""Check that a file that names a well-known package type can see that type.

The analyzer finds a missing import, but only where the analyzer runs - and
in this repository the analyzer runs in CI, on Linux, Windows and macOS
runners, after the commit is pushed. A file that says `Either<Failure, T>`
without a way to reach `package:fpdart/fpdart.dart` therefore reaches CI
before anybody sees it, and it does so three times over: once as an
analyzer error and once for every native runner that compiles the same
tree.

That is what happened to the shared taxonomy browser (#428). The shared
flow, the tag browser and the category browser all named `Either` and all
three files had been written without the import. The failure was not
subtle and it was not the analyzer's fault; the analyzer simply was not
here.

So this script asks the narrower question the analyzer answers, in the
place where a reviewer can act on it: *a file that names a type from a
package this project depends on - can it see that type?*

"Can see" is not the same as "imports directly". A file reaches a type
through its own imports, through a `part` file, and through the `export`
chains of the libraries it imports. This script follows all three, so it
does not report a file that is in fact correct.

The list of names is deliberately short and explicit. It covers the types
this repository uses from its dependencies, and nothing else: a name that
is not on the list is not this script's business, exactly as a Flutter or
a Dart SDK name is not `check_dart_symbols.py`'s business.

Usage:
    python3 tool/ci/check_dart_package_types.py [--root DIRECTORY] [--scope lib|all]
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# The package a type comes from, and the import spellings that reach it.
# The value is the list of import URIs that provide the name; a file is
# allowed to reach the name through any one of them.
PACKAGE_TYPES: dict[str, tuple[str, ...]] = {
    "Either": ("package:fpdart/fpdart.dart",),
    "Option": ("package:fpdart/fpdart.dart",),
    "Some": ("package:fpdart/fpdart.dart",),
    "None": ("package:fpdart/fpdart.dart",),
    "Unit": ("package:fpdart/fpdart.dart",),
    "Failure": ("package:belog/core/error/failures.dart",),
    "Bloc": ("package:flutter_bloc/flutter_bloc.dart",),
    "Cubit": ("package:flutter_bloc/flutter_bloc.dart",),
    "Emitter": ("package:flutter_bloc/flutter_bloc.dart",),
    "BlocProvider": ("package:flutter_bloc/flutter_bloc.dart",),
    "BlocBuilder": ("package:flutter_bloc/flutter_bloc.dart",),
    "BlocListener": ("package:flutter_bloc/flutter_bloc.dart",),
    "BlocConsumer": ("package:flutter_bloc/flutter_bloc.dart",),
    "MultiBlocProvider": ("package:flutter_bloc/flutter_bloc.dart",),
    "RepositoryProvider": ("package:flutter_bloc/flutter_bloc.dart",),
    "GetIt": ("package:get_it/get_it.dart",),
}

# A type name in the source: `Either`, `BlocProvider`. A member access is
# `x.Either` and is not a type reference.
TYPE_USE = re.compile(r"(?<![\w.$])([A-Z][A-Za-z0-9_]*)")

# The import and export lines of a file.
#
# The trailing part covers the shapes Dart allows after the URI: a prefix
# (`as name`), a list of shown names (`show A, B`), a list of hidden names
# (`hide A`), and combinations of the two.
IMPORT_LINE = re.compile(
    r"^\s*(import|export)\s+'([^']+)'\s*(?:as\s+\w+\s*)?"
    r"(?:\s*(?:show|hide)\s+[\w\s,]*)?\s*;",
    re.MULTILINE,
)

# A type the file declares itself, or writes down in a `part` file.
DECLARED = re.compile(
    r"(?:\bclass|\bmixin|\benum|\btypedef|\bextension)\s+([A-Z][A-Za-z0-9_]*)"
)

PART_LINE = re.compile(r"^\s*part\s+'([^']+)'\s*;", re.MULTILINE)


def strip_comments(text: str) -> str:
    """The source without comments.

    A type name inside a comment is not a type reference, and a name
    inside a doc comment such as `[Either]` is documentation.

    String literals are left alone on purpose. An import path is itself a
    string literal, so a script that removed string literals would remove
    the very lines it is looking for. A type name that happens to sit
    inside a string is a rare enough shape that the analyzer, not this
    script, is the right place to complain about it.
    """
    out: list[str] = []
    index = 0
    length = len(text)
    while index < length:
        char = text[index]
        if char == "/" and index + 1 < length and text[index + 1] == "/":
            while index < length and text[index] != "\n":
                index += 1
            continue
        if char == "/" and index + 1 < length and text[index + 1] == "*":
            index += 2
            while index + 1 < length and not (
                text[index] == "*" and text[index + 1] == "/"
            ):
                index += 1
            index += 2
            continue
        out.append(char)
        index += 1
    return "".join(out)


def type_names(text: str) -> set[str]:
    """The type names a file reads, ignoring comments and string literals.

    The import lines are read before the literals are removed, so the
    script still sees what a file imports; only the *uses* of a name are
    filtered, because a name inside a string is text, not a type.
    """
    import_lines = "\n".join(
        line for line in text.splitlines() if IMPORT_LINE.match(line)
    )
    body = strip_comments(text)
    # Keep the import lines: they carry the URIs, which are string
    # literals themselves.
    without_imports = "\n".join(
        line for line in body.splitlines() if not IMPORT_LINE.match(line)
    )
    names = set(TYPE_USE.findall(import_lines))
    names |= set(TYPE_USE.findall(remove_literals(without_imports)))
    return names


def remove_literals(text: str) -> str:
    """The source with every string literal replaced by a space."""
    out: list[str] = []
    index = 0
    length = len(text)
    while index < length:
        char = text[index]
        if char in "'\"":
            quote = char
            if text[index : index + 3] == quote * 3:
                index += 3
                while index + 2 < length and text[index : index + 3] != quote * 3:
                    index += 1
                index += 3
            else:
                index += 1
                while index < length and text[index] != quote:
                    if text[index] == "\\":
                        index += 1
                    index += 1
                index += 1
            out.append(" ")
            continue
        out.append(char)
        index += 1
    return "".join(out)


def dart_files(root: Path, scope: str) -> list[Path]:
    if scope == "all":
        directories = ["lib", "test", "tool"]
    else:
        directories = ["lib"]
    files: list[Path] = []
    for directory in directories:
        base = root / directory
        if not base.is_dir():
            continue
        files.extend(sorted(base.rglob("*.dart")))
    return files


def uri_to_path(uri: str, root: Path, importer: Path | None = None) -> Path | None:
    """The file a URI points at, or None for an SDK or third party.

    A package URI of this project names a file under `lib/`. A relative
    URI names a file beside the file that wrote it.
    """
    if uri.startswith("package:belog/"):
        return root / "lib" / uri[len("package:belog/") :]
    if importer is not None and not uri.startswith(("dart:", "package:")):
        return (importer.parent / uri).resolve()
    return None


def visible_packages(path: Path, root: Path) -> set[str]:
    """Every package URI whose types this file can see.

    A file sees a type through its own imports and through the `export`
    chains of the libraries it imports. `export` is what passes a name
    along: a library that exports `package:fpdart/fpdart.dart` offers
    `Either` to whoever imports it, and a library that only imports it
    does not.

    A `part` file is not a library of its own - it lives in the namespace
    of the library that declares it - so it is followed like one.
    """
    seen: set[str] = set()
    visited: set[Path] = set()
    queue: list[Path] = [path]
    while queue:
        current = queue.pop()
        try:
            resolved = current.resolve()
        except OSError:
            continue
        if resolved in visited:
            continue
        visited.add(resolved)
        try:
            text = current.read_text(encoding="utf-8")
        except OSError:
            continue
        source = strip_comments(text)
        for keyword, uri in IMPORT_LINE.findall(source):
            seen.add(uri)
            if keyword != "export":
                # An import brings in the names the imported library
                # declares, not the names that library re-exports. The
                # re-exported names arrive through the library's own
                # `export` lines, which are followed when that library
                # is visited - and a library is visited when it is
                # imported by the file whose visibility is being asked
                # about.
                continue
            # An `export` of a third-party package hands that package's
            # names to whoever imports this library. An `export` of one
            # of this project's files is followed further, so that
            # file's own exports travel along too.
            exported = uri_to_path(uri, root, current)
            if exported is not None and exported.is_file():
                queue.append(exported)
        for match in PART_LINE.finditer(source):
            part = (current.parent / match.group(1)).resolve()
            if part.is_file():
                queue.append(part)
    return seen


def exported_packages(path: Path, root: Path) -> set[str]:
    """The packages a library hands to whoever imports it.

    This is the other half of the export rule: a file that imports a
    library sees the names that library exports, but not the names that
    library merely imported.
    """
    exported: set[str] = set()
    visited: set[Path] = set()
    queue: list[Path] = [path]
    while queue:
        current = queue.pop()
        try:
            resolved = current.resolve()
        except OSError:
            continue
        if resolved in visited:
            continue
        visited.add(resolved)
        try:
            text = current.read_text(encoding="utf-8")
        except OSError:
            continue
        source = strip_comments(text)
        for keyword, uri in IMPORT_LINE.findall(source):
            if keyword != "export":
                continue
            exported.add(uri)
            target = uri_to_path(uri, root, current)
            if target is not None and target.is_file():
                queue.append(target)
    return exported


def owner_of_part(path: Path) -> Path | None:
    """The library a `part` file belongs to, or None for a normal file.

    A `part` file has no imports of its own: it lives in the namespace of
    the library that declares it, so what it can see is what that library
    can see.
    """
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return None
    match = re.search(r"^\s*part\s+of\s+'([^']+)'\s*;", text, re.MULTILINE)
    if match is None:
        return None
    owner = (path.parent / match.group(1)).resolve()
    return owner if owner.is_file() else None


def check_file(path: Path, root: Path) -> list[str]:
    """The package-type problems in one file."""
    text = path.read_text(encoding="utf-8")
    source = strip_comments(text)

    owner = owner_of_part(path)
    if owner is not None:
        # A part file sees what its library sees.
        base = owner
    else:
        base = path

    reachable = visible_packages(base, root)

    # The libraries this file imports hand it the names they export.
    for match in IMPORT_LINE.finditer(strip_comments(text)):
        keyword, uri = match.group(1), match.group(2)
        if keyword != "import":
            continue
        target = uri_to_path(uri, root, base)
        if target is not None and target.is_file():
            reachable |= exported_packages(target, root)

    declared = set(DECLARED.findall(source))
    for match in PART_LINE.finditer(source):
        part = path.parent / match.group(1)
        if not part.is_file():
            continue
        try:
            declared |= set(DECLARED.findall(strip_comments(part.read_text(encoding="utf-8"))))
        except OSError:
            continue

    problems: list[str] = []
    for name in sorted(type_names(text)):
        if name not in PACKAGE_TYPES:
            continue
        if name in declared:
            continue
        providers = PACKAGE_TYPES[name]
        if any(uri in reachable for uri in providers):
            continue
        problems.append(
            f"{name} is used but nothing it imports reaches it: "
            f"{', '.join(providers)}"
        )
    return problems


def check(root: Path, scope: str = "lib") -> list[str]:
    """Every package-type problem in the tree."""
    problems: list[str] = []
    for path in dart_files(root, scope):
        for problem in check_file(path, root):
            relative = path.relative_to(root).as_posix()
            problems.append(f"{relative}: {problem}")
    return problems


def main(argv: list[str]) -> int:
    root = Path.cwd()
    scope = "lib"
    index = 1
    while index < len(argv):
        argument = argv[index]
        if argument == "--root" and index + 1 < len(argv):
            root = Path(argv[index + 1]).resolve()
            index += 2
            continue
        if argument == "--scope" and index + 1 < len(argv):
            scope = argv[index + 1]
            index += 2
            continue
        print(f"unknown argument: {argument}", file=sys.stderr)
        return 2

    problems = check(root, scope)
    if problems:
        print("Dart files that name a package type they cannot see:")
        for problem in problems:
            print(f"  {problem}")
        return 1
    print("Every package type a file names is one it can see.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
