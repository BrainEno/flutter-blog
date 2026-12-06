#!/usr/bin/env python3
"""Check that every project symbol a file reads is actually in scope.

Three failures this repository walked into while one import cycle was being
unwound, all of them invisible until CI:

* A file that used a name through an `export` of another file, and the
  import that carried the `export` was removed to break a cycle. The name
  was still there; the path to it was not. `notion_csv.dart` read
  `notionDateStart` and `notionBoolean` from `notion_values.dart` by way of
  `notion_markdown.dart`, and the one import that connected them was
  exactly the edge the cycle had to go.
* A file that read a name from a `part` file's namespace, and the owner
  library stopped being imported.
* A file that read a name from a library that was only reachable through an
  `export` chain, and one link of that chain was dropped.

The analyzer finds all of this, but only where the analyzer runs, and it
reports them as a wall of errors. This script answers the narrower question
in a way a reviewer can act on: *which file reads a name it cannot see?*

It is deliberately conservative. It only looks at names this repository
declares itself, so a Flutter or a package name is never its business. A
name is "in scope" when it is declared in the file, in one of its `part`
files, or reachable through its own imports and their `export` chains.

Usage:
    python3 tool/ci/check_dart_symbols.py [--root DIRECTORY] [--scope lib|all]
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import check_dart_imports as imports_gate  # noqa: E402


# A type name: `Foo`, `FooBar`. A call: `foo(`. A member access is `x.foo`,
# and is not a scope question - the member belongs to whatever `x` is.
TYPE_USE = re.compile(r"(?<![\w.$])([A-Z][A-Za-z0-9_]*)")
CALL_USE = re.compile(r"(?<![\w.$])([a-z][A-Za-z0-9_]*)\s*\(")

# Dart's own names that a file can use without importing anything.
BUILTIN = {
    "Function",
    "Object",
    "String",
    "int",
    "double",
    "bool",
    "num",
    "List",
    "Map",
    "Set",
    "Iterable",
    "Future",
    "Stream",
    "Duration",
    "DateTime",
    "RegExp",
    "Uri",
    "Error",
    "Exception",
}

# A top-level function. The return type may be a record - `({String start,
# bool range})? notionDateStart(String raw)` - so the pattern has to allow
# braces and parentheses in the type, and it has to stop at the name.
TOP_LEVEL_FUNCTION = re.compile(
    r"^(?P<type>[A-Za-z_(\[][\w<>,\.\?\[\]\s(){}]*?)\s+"
    r"(?P<name>[a-z_]\w*)(?:<[^>]*>)?\s*\(",
    re.MULTILINE,
)

# A name declared inside a file: a local function, a static method, a field.
# These are visible without an import, so the scope check has to know them.
LOCAL_DECLARATION = re.compile(
    r"^[ \t]*(?:static\s+|final\s+|const\s+|late\s+|var\s+)*"
    r"(?:[A-Za-z_][\w<>,\.\?\[\]\s]*?\s+)?"
    r"([A-Za-z_]\w*)\s*(?:\(|=|\{|;)",
    re.MULTILINE,
)


# A private top-level declaration. A private name cannot be imported, so it
# lives in the library that declares it and nowhere else - which means it can
# be checked for use without being a type checker.
PRIVATE_DECLARATION = re.compile(
    r"^(?:abstract\s+|sealed\s+|final\s+|base\s+|interface\s+|mixin\s+)*"
    r"class\s+(_[A-Za-z_]\w*)",
    re.MULTILINE,
)
PRIVATE_CONST = re.compile(
    r"^(?:const|final|late\s+final|var)\s+"
    r"(?:[A-Za-z_][\w<>,\.\?\[\]\s]*?\s+)?(_[A-Za-z_]\w*)\s*=",
    re.MULTILINE,
)
PRIVATE_FUNCTION = re.compile(
    r"^(?:[A-Za-z_(\[][\w<>,\.\?\[\]\s(){}]*?\s+)"
    r"(_[a-zA-Z_]\w*)(?:<[^>]*>)?\s*\(",
    re.MULTILINE,
)


def private_declarations(code: str) -> set[str]:
    """The private top-level names a library declares."""
    names: set[str] = set()
    for pattern in (PRIVATE_DECLARATION, PRIVATE_CONST, PRIVATE_FUNCTION):
        for name in pattern.findall(code):
            names.add(name)
    return names


def local_declarations(code: str) -> set[str]:
    """The names a file declares for itself.

    Three places, and each one is a name the file can use without an import:
    a declaration at the start of a line, a parameter, and a field whose
    type is a function.
    """
    names: set[str] = set()
    for line in code.split("\n"):
        stripped = line.strip()
        if not stripped or stripped.startswith(("@", "return", "if", "for")):
            continue
        match = re.match(
            r"^(?:static\s+|final\s+|const\s+|late\s+|var\s+)*"
            r"(?:[A-Za-z_][\w<>,\.\?\[\]\s]*?\s+)?"
            r"([A-Za-z_]\w*)\s*(?:\(|=|\{|;)",
            stripped,
        )
        if match:
            names.add(match.group(1))
    # A field or a parameter whose type is a function: the name comes after
    # the signature, so the type-first pattern above finds the wrong word.
    for match in re.finditer(r"\bFunction\s*\([^)]*\)\s*([a-z_]\w*)", code):
        names.add(match.group(1))
    # Parameters: inside a parameter list, `Type name` names a parameter.
    for segment in _parameter_segments(code):
        for match in re.finditer(
            r"(?:^|,)\s*(?:required\s+|covariant\s+)*"
            r"(?:[A-Za-z_][\w<>,\.\?\[\]\s]*?\s+)?"
            r"([a-z_]\w*)\s*(?=,|\)|=|$)",
            segment,
        ):
            names.add(match.group(1))
    return names


def _parameter_segments(code: str) -> list[str]:
    """The text between each pair of parentheses."""
    segments: list[str] = []
    depth = 0
    start = 0
    for index, char in enumerate(code):
        if char == "(":
            if depth == 0:
                start = index + 1
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                segments.append(code[start:index])
    return segments


def strip_comments_and_strings(source: str) -> str:
    """The source with every comment and every string literal removed.

    A single pass, because a regex per kind does not work: a URL inside a
    string looks like a comment, and an apostrophe inside a comment looks
    like a string. Either one throws the rest of the file out of step, and
    then a name mentioned in a string reads like a name the code uses.

    An interpolation is code, not text: `'${x.y}'` uses `x` and `y`. So the
    scanner steps into `${...}` and keeps what is inside it, string literals
    and all.
    """
    out: list[str] = []
    index = 0
    length = len(source)

    def scan_code(end: str | None) -> None:
        """Copy code until `end` (a closing brace) or the end of the file."""
        nonlocal index
        while index < length:
            char = source[index]
            if end is not None and char == end:
                index += 1
                out.append(" ")
                return
            nxt = source[index + 1] if index + 1 < length else ""
            if char == "/" and nxt == "/":
                while index < length and source[index] != "\n":
                    index += 1
                continue
            if char == "/" and nxt == "*":
                index += 2
                depth = 1
                while index < length and depth:
                    if source.startswith("/*", index):
                        depth += 1
                        index += 2
                    elif source.startswith("*/", index):
                        depth -= 1
                        index += 2
                    else:
                        index += 1
                continue
            if char in "'\"":
                scan_string(char)
                continue
            out.append(char)
            index += 1

    def scan_string(quote: str) -> None:
        nonlocal index
        triple = source.startswith(quote * 3, index)
        closer = quote * 3 if triple else quote
        # A raw string (`r'...'`) does not treat a backslash as an escape, so
        # `r'\'` is a string holding one backslash - and reading it as an
        # escaped quote would run the string on into the rest of the file.
        raw = False
        if index > 0 and source[index - 1] == "r":
            before = index - 2
            raw = before < 0 or not (source[before].isalnum() or source[before] == "_")
        index += len(closer)
        while index < length:
            if not raw and source[index] == "\\":
                index += 2
                continue
            if source.startswith(closer, index):
                index += len(closer)
                break
            if source[index] == "$" and source.startswith("${", index):
                index += 2
                scan_code("}")
                continue
            if source[index] == "$" and index + 1 < length:
                # A simple interpolation - `'$name'` - is code too: it reads
                # the name it names.
                nxt = source[index + 1]
                if nxt.isalpha() or nxt == "_":
                    start = index + 1
                    while start < length and (
                        source[start].isalnum() or source[start] == "_"
                    ):
                        start += 1
                    # The name is kept, the dollar is not: a `$` in front of
                    # it would read as a member access to the scanner below.
                    out.append(" " + source[index + 1:start] + " ")
                    index = start
                    continue
            index += 1
        out.append(" ")

    scan_code(None)
    text = "".join(out)
    # An import or an export names the libraries it points at; the names in
    # the directive are not uses of them. The string literals are already
    # gone by now, so the whole line goes.
    return re.sub(
        r"^[ \t]*(?:import|export|part)\b[^\n]*",
        "",
        text,
        flags=re.MULTILINE,
    )


class Scope:
    """The names one file can see, and the names the tree declares."""

    def __init__(self, root: Path, scope: str):
        self.root = root
        self.libraries = imports_gate.collect(root, scope)
        self._exported: dict[str, set[str]] = {}
        self._visible: dict[str, set[str]] = {}
        self._functions: dict[str, set[str]] = {}
        self.project_names = self._collect_project_names()

    def _collect_project_names(self) -> set[str]:
        names: set[str] = set()
        for rel, library in self.libraries.items():
            if not rel.startswith("lib/"):
                continue
            names |= library.declared
            names |= self.top_level_functions(library)
            for part_uri in library.parts:
                target = (library.path.parent / part_uri).resolve()
                for other in self.libraries.values():
                    if other.path == target:
                        names |= other.declared
                        break
        return names

    def top_level_functions(self, library) -> set[str]:
        """The top-level functions a library declares.

        The import gate's own pattern misses a function whose return type is
        a record, because the record's braces are not part of a type name it
        recognises. A name it cannot see is a name it cannot check, so this
        one reads the source again with a wider pattern.
        """
        if library.rel in self._functions:
            return self._functions[library.rel]
        code = strip_comments_and_strings(library.source)
        names: set[str] = set()
        for match in TOP_LEVEL_FUNCTION.finditer(code):
            name = match.group("name")
            # A class or an enum declaration is not a function.
            if match.group("type").strip() in {"class", "enum", "mixin",
                                                "extension", "typedef"}:
                continue
            names.add(name)
        self._functions[library.rel] = names
        return names

    def exported_names(self, rel: str, seen: set[str] | None = None) -> set[str]:
        """The names a library exposes, following its `export` chains."""
        seen = seen if seen is not None else set()
        if rel in self._exported:
            return self._exported[rel]
        if rel in seen:
            return set()
        seen.add(rel)
        library = self.libraries[rel]
        names = set(library.declared) | self.top_level_functions(library)
        # A `part` shares its owner's namespace.
        for part_uri in library.parts:
            target = (library.path.parent / part_uri).resolve()
            for other in self.libraries.values():
                if other.path == target:
                    names |= other.declared
                    break
        for uri, _clause in library.exports:
            target_rel = self.resolve_import(rel, uri)
            if target_rel is None:
                continue
            if target_rel in self.libraries:
                names |= self.exported_names(target_rel, seen)
        self._exported[rel] = names
        return names

    def resolve_import(self, rel: str, uri: str) -> str | None:
        """The library a `package:` or relative import points at."""
        if uri.startswith("package:belog/"):
            target = imports_gate.resolve(uri, self.root)
            if target is None:
                return None
            return target.relative_to(self.root).as_posix()
        if uri.startswith("."):
            source = self.libraries[rel]
            target = (source.path.parent / uri).resolve()
            if not target.is_file():
                return None
            try:
                return target.relative_to(self.root).as_posix()
            except ValueError:
                return None
        # Dart lets a relative import omit the `./`, so `diagnostics_buffer.dart`
        # means the file next to the importer.
        source = self.libraries[rel]
        target = (source.path.parent / uri).resolve()
        if not target.is_file():
            return None
        try:
            return target.relative_to(self.root).as_posix()
        except ValueError:
            return None

    def visible_names(self, rel: str) -> set[str]:
        """The names a file can use: its own, its parts', and its imports'."""
        if rel in self._visible:
            return self._visible[rel]
        library = self.libraries[rel]
        # A `part` lives inside its owner's library, so it sees exactly what
        # the owner sees - the owner's imports included, not only the owner's
        # own declarations.
        owner = imports_gate.part_owner(library, self.libraries)
        if owner is not None:
            names = set(self.visible_names(owner.rel))
            self._visible[rel] = names
            return names
        names = set(library.declared) | self.top_level_functions(library)
        # The owner sees the declarations its parts make.
        for part_uri in library.parts:
            target = (library.path.parent / part_uri).resolve()
            for other in self.libraries.values():
                if other.path == target:
                    names |= other.declared
                    break
        for uri, clause in library.imports:
            target = self.resolve_import(rel, uri)
            if target is None:
                continue
            target_rel = target
            if target_rel not in self.libraries:
                continue
            exported = self.exported_names(target_rel)
            show = re.search(r"\bshow\s+([^;]+)$", clause)
            hide = re.search(r"\bhide\s+([^;]+)$", clause)
            if show:
                exported = {n for n in exported if n in show.group(1).split()}
            if hide:
                exported = {n for n in exported if n not in hide.group(1).split()}
            names |= exported
        self._visible[rel] = names
        return names


def find_unused_private_declarations(scope: Scope) -> list[str]:
    """A private top-level name nothing in its own library reads.

    A private name cannot be imported, so the only place it can be read is
    the library that declares it - the file and its parts. When a constant
    moves to `AppLimits` and the call sites move with it, the alias it left
    behind is still a declaration and nothing reads it. The analyzer says
    "unused_element"; this says which file and which name, before the
    analyzer runs.

    The check is deliberately narrow: only private top-level declarations,
    and only names that appear exactly once in the library - once for the
    declaration and never again. A name mentioned in a comment or a string
    does not count, because neither is a read.
    """
    problems: list[str] = []
    for rel, library in sorted(scope.libraries.items()):
        owner = imports_gate.part_owner(library, scope.libraries)
        if owner is not None:
            # A part shares its owner's namespace, so the check belongs to
            # the owner and counts the part's text too.
            continue
        text = strip_comments_and_strings(library.source)
        for part_uri in library.parts:
            target = (library.path.parent / part_uri).resolve()
            for other_rel, other in scope.libraries.items():
                if other.path == target:
                    text += "\n" + strip_comments_and_strings(other.source)
                    break
        declared = private_declarations(text)
        # A spread - `...name` - is not a member access, so the name after
        # it is a plain read.
        counted_text = text.replace('...', '   ')
        for name in sorted(declared):
            # The declaration itself is one occurrence. A second one means
            # something reads it.
            pattern = r"(?<![\w.$])" + re.escape(name) + r"\b"
            if len(re.findall(pattern, counted_text)) > 1:
                continue
            problems.append(
                f"{rel}: declares the private name {name}, which nothing in "
                f"this library reads"
            )
    return problems


def find_problems(scope: Scope) -> list[str]:
    problems: list[str] = []
    problems.extend(find_unused_private_declarations(scope))
    for rel, library in sorted(scope.libraries.items()):
        visible = scope.visible_names(rel)
        code = strip_comments_and_strings(library.source)
        visible |= local_declarations(code)
        for name in sorted(set(TYPE_USE.findall(code))):
            if name in visible or name in BUILTIN:
                continue
            if name not in scope.project_names:
                continue  # a package or a Flutter name; not this script's business
            problems.append(f"{rel}: reads the type {name}, which is not in scope")
        for name in sorted(set(CALL_USE.findall(code))):
            if name in visible:
                continue
            if name not in scope.project_names:
                continue
            problems.append(
                f"{rel}: calls {name}(), which is not in scope"
            )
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
                "Usage: check_dart_symbols.py [--root DIRECTORY] "
                "[--scope lib|all]",
                file=sys.stderr,
            )
            return 2
    problems = find_problems(Scope(root.resolve(), scope))
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print(f"{len(problems)} Dart scope violation(s).", file=sys.stderr)
        return 1
    print("Every project symbol a file reads is in scope.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
