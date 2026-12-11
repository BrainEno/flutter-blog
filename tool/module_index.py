#!/usr/bin/env python3
"""The public module index: a machine-readable directory, and the way to search it (#444).

The repository already had a table of "what does this codebase already have" -
`docs/architecture.md`, section 公共模块索引. It was written by hand, it was
correct, and it did not stop the duplication it was written to stop. Three
times in the review that produced it, a page re-implemented a shared component
that the table already named: the pressable surface (`NoWavePressable`), the
opacity ladder (`NoWaveOpacity`), the account-scoped badge
(`AccountScopedCountCubit`). Nobody had ignored the table. Nobody had been able
to *find* it.

So the index becomes three things instead of one:

* a **machine-readable directory** - `docs/module-index.json` - that a program
  can read, so "what already exists" is a question with an answer that does
  not depend on a human reading a markdown table;
* a **search entry point** - this script - so the question "is there already a
  snackbar helper?" is one command instead of a scroll through a document;
* a **gate** - `tool/ci/check_module_index.py` - so the directory cannot go
  stale: an entry whose symbol no longer exists, a public module that is not
  in the index, or a rendered table that disagrees with the JSON all fail the
  build.

The JSON is the source of truth. The table in `docs/architecture.md` and the
catalogue in `docs/module-index.md` are *rendered* from it, between markers,
and the gate compares what is on disk with what the renderer would produce.
There is no second copy of the truth to drift.

Usage:
    python3 tool/module_index.py search "按压"
    python3 tool/module_index.py search snackbar --kind helper --json
    python3 tool/module_index.py list
    python3 tool/module_index.py show NoWaveStatus
    python3 tool/module_index.py verify
    python3 tool/module_index.py coverage
    python3 tool/module_index.py render [--check]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

# The scanner that reads Dart source is the one the symbol gate already uses.
# It is imported rather than copied: a second comment-and-string stripper
# would be a second answer to "what does this file declare", and the two
# answers would drift.
sys.path.insert(0, str(Path(__file__).resolve().parent / "ci"))

from check_dart_symbols import strip_comments_and_strings  # noqa: E402

# Where the directory lives, and where its two renderings live.
INDEX_PATH = Path("docs/module-index.json")
ARCHITECTURE_PATH = Path("docs/architecture.md")
CATALOGUE_PATH = Path("docs/module-index.md")

# The markers that say "everything between these two lines is generated".
# A rendering without markers cannot be checked, and a rendering with markers
# nobody regenerates is a rendering that lies.
ARCHITECTURE_START = "<!-- module-index:start -->"
ARCHITECTURE_END = "<!-- module-index:end -->"
CATALOGUE_START = "<!-- module-index:catalogue:start -->"
CATALOGUE_END = "<!-- module-index:catalogue:end -->"

# The kinds an entry can have. A closed list, because a free-text kind is a
# kind nobody can filter by.
KINDS = ("widget", "helper", "config", "contract", "flow")

# The schema version of the JSON. It goes up when the shape changes, so that
# an old file is rejected with a reason instead of read as a new one.
SCHEMA_VERSION = 1


class IndexFormatError(Exception):
    """The index file is missing, unreadable, or not shaped like an index."""


@dataclass(frozen=True)
class Entry:
    """One capability, the symbol that provides it, and where it lives."""

    capability: str
    symbol: str
    file: str
    usage: str
    kind: str
    group: str
    keywords: tuple[str, ...] = ()
    related: tuple[str, ...] = ()

    @property
    def claimed_names(self) -> tuple[str, ...]:
        """Every public name this entry is responsible for."""
        return (self.symbol, *self.related)

    def to_json(self) -> dict:
        return {
            "capability": self.capability,
            "symbol": self.symbol,
            "file": self.file,
            "usage": self.usage,
            "kind": self.kind,
            "group": self.group,
            "keywords": list(self.keywords),
            "related": list(self.related),
        }


@dataclass(frozen=True)
class Exemption:
    """A public name that is deliberately not an entry, and why."""

    symbol: str
    file: str
    reason: str


@dataclass
class Index:
    """The whole directory: entries, exemptions and the directories to scan."""

    schema: int
    scanned_directories: tuple[str, ...]
    entries: list[Entry]
    exemptions: list[Exemption] = field(default_factory=list)
    group_order: tuple[str, ...] = ()

    def names_claimed_by(self) -> dict[str, list[Entry]]:
        """Every public name the entries claim, and the entries that claim it."""
        claims: dict[str, list[Entry]] = {}
        for entry in self.entries:
            for name in entry.claimed_names:
                claims.setdefault(name, []).append(entry)
        return claims

    def entry_for(self, symbol: str) -> Entry | None:
        """The entry whose entry point is [symbol]."""
        for entry in self.entries:
            if entry.symbol == symbol:
                return entry
        return None

    def ordered_groups(self) -> list[str]:
        """The groups, in the order the documents read them.

        The order is written down rather than derived: an alphabetical order
        of Chinese group names puts 「状态与占位」 in the middle of the page
        and 「网络与重试」 next to it, which is not how anybody reads a
        catalogue. A group that is not listed goes last.
        """
        groups = {entry.group for entry in self.entries}
        ordered = [group for group in self.group_order if group in groups]
        remaining = sorted(groups - set(ordered))
        return ordered + remaining


# --------------------------------------------------------------------------
# Reading the JSON
# --------------------------------------------------------------------------


def _require(mapping: dict, key: str, where: str) -> object:
    if key not in mapping:
        raise IndexFormatError(f"{where}: no {key!r}")
    return mapping[key]


def _text(mapping: dict, key: str, where: str) -> str:
    value = _require(mapping, key, where)
    if not isinstance(value, str) or not value.strip():
        raise IndexFormatError(f"{where}: {key!r} must be a non-empty string")
    return value.strip()


def _names(mapping: dict, key: str, where: str) -> tuple[str, ...]:
    value = mapping.get(key, [])
    if not isinstance(value, list):
        raise IndexFormatError(f"{where}: {key!r} must be a list")
    names: list[str] = []
    for item in value:
        if not isinstance(item, str) or not item.strip():
            raise IndexFormatError(f"{where}: {key!r} must hold non-empty strings")
        name = item.strip()
        if name in names:
            raise IndexFormatError(f"{where}: {key!r} holds {name} twice")
        names.append(name)
    return tuple(names)


def parse_index(payload: object, source: str = "the index") -> Index:
    """Turn a decoded JSON document into an [Index].

    Every complaint names the file and the entry it is about, because the
    person who has to fix this is the person who wrote the row, and a
    message that says "invalid index" sends them looking.
    """
    if not isinstance(payload, dict):
        raise IndexFormatError(f"{source}: the index must be a JSON object")

    schema = payload.get("schema")
    if schema != SCHEMA_VERSION:
        raise IndexFormatError(
            f"{source}: schema {schema!r} is not the version this tool reads "
            f"({SCHEMA_VERSION})"
        )

    scanned = payload.get("scanned_directories", [])
    if not isinstance(scanned, list) or not scanned:
        raise IndexFormatError(
            f"{source}: 'scanned_directories' must be a non-empty list of "
            "directories whose public names the index has to account for"
        )
    directories: list[str] = []
    for item in scanned:
        if not isinstance(item, str) or not item.strip():
            raise IndexFormatError(
                f"{source}: 'scanned_directories' must hold directory paths"
            )
        directories.append(item.strip().rstrip("/"))

    raw_entries = payload.get("entries")
    if not isinstance(raw_entries, list) or not raw_entries:
        raise IndexFormatError(f"{source}: 'entries' must be a non-empty list")

    entries: list[Entry] = []
    for position, raw in enumerate(raw_entries):
        where = f"{source}: entry {position}"
        if not isinstance(raw, dict):
            raise IndexFormatError(f"{where}: an entry must be a JSON object")
        kind = _text(raw, "kind", where)
        if kind not in KINDS:
            raise IndexFormatError(
                f"{where}: kind {kind!r} is not one of {', '.join(KINDS)}"
            )
        entries.append(
            Entry(
                capability=_text(raw, "capability", where),
                symbol=_text(raw, "symbol", where),
                file=_text(raw, "file", where),
                usage=_text(raw, "usage", where),
                kind=kind,
                group=_text(raw, "group", where),
                keywords=_names(raw, "keywords", where),
                related=_names(raw, "related", where),
            )
        )

    raw_exemptions = payload.get("exemptions", [])
    if not isinstance(raw_exemptions, list):
        raise IndexFormatError(f"{source}: 'exemptions' must be a list")
    exemptions: list[Exemption] = []
    for position, raw in enumerate(raw_exemptions):
        where = f"{source}: exemption {position}"
        if not isinstance(raw, dict):
            raise IndexFormatError(f"{where}: an exemption must be a JSON object")
        exemptions.append(
            Exemption(
                symbol=_text(raw, "symbol", where),
                file=_text(raw, "file", where),
                reason=_text(raw, "reason", where),
            )
        )

    group_order = _names(payload, "group_order", source)

    return Index(
        schema=schema,
        scanned_directories=tuple(directories),
        entries=entries,
        exemptions=exemptions,
        group_order=group_order,
    )


def load_index(root: Path) -> Index:
    """Read the index from [root]."""
    path = root / INDEX_PATH
    if not path.is_file():
        raise IndexFormatError(f"{INDEX_PATH.as_posix()}: the index file is missing")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        raise IndexFormatError(
            f"{INDEX_PATH.as_posix()}: the index is not valid JSON ({error})"
        ) from error
    return parse_index(payload, INDEX_PATH.as_posix())


# --------------------------------------------------------------------------
# Reading Dart
# --------------------------------------------------------------------------

# A top-level declaration. The modifiers are optional and repeatable, and the
# name is what matters: `abstract final class NoWaveSpacing` and `enum Tone`
# are both declarations, and the index is about the name a caller writes.
DECLARATION = re.compile(
    r"^(?:abstract\s+|sealed\s+|final\s+|base\s+|interface\s+|mixin\s+)*"
    r"(?:class|enum|extension|mixin|typedef)\s+(?P<name>[A-Za-z_]\w*)"
)

# A top-level function. The return type may be generic (`Future<T>`) and the
# name may be generic too (`retryOnConnectionClosed<T>`), and the signature
# may run over several lines - so the pattern stops at the opening
# parenthesis and never tries to match the whole signature.
FUNCTION = re.compile(
    r"^(?:[A-Za-z_][\w<>,\.\?\[\]\s]*\??)\s+"
    r"(?P<name>[a-z_]\w*)(?:<[^>]*>)?\s*\("
)

# A top-level constant or variable.
CONSTANT = re.compile(
    r"^(?:const|final|late\s+final|var)\s+"
    r"(?:[A-Za-z_][\w<>,\.\?\[\]\s]*\??\s+)?(?P<name>[A-Za-z_]\w*)\s*="
)


def top_level_declarations(source: str) -> set[str]:
    """The names a Dart library declares at the top level.

    Top level, and not "anywhere": a class member is not something another
    file can import, so it is not something the index has to account for.
    The braces are counted so that a member is never mistaken for a
    declaration, and the comments and the strings are removed first so that
    a `class` in a doc comment is not a declaration.
    """
    code = strip_comments_and_strings(source)
    names: set[str] = set()
    depth = 0
    for line in code.split("\n"):
        stripped = line.strip()
        if depth == 0 and stripped and not stripped.startswith("@"):
            for pattern in (DECLARATION, FUNCTION, CONSTANT):
                match = pattern.match(stripped)
                if match is None:
                    continue
                names.add(match.group("name"))
                break
        depth += line.count("{") - line.count("}")
        if depth < 0:
            depth = 0
    return names


def public_declarations(source: str) -> set[str]:
    """The public top-level names a Dart library offers."""
    return {
        name for name in top_level_declarations(source) if not name.startswith("_")
    }


def declarations_in_file(path: Path) -> set[str]:
    """The public top-level names a file declares."""
    return public_declarations(path.read_text(encoding="utf-8"))


# --------------------------------------------------------------------------
# Searching
# --------------------------------------------------------------------------

# How much a match is worth, per field. The numbers are not a score in the
# mathematical sense; they are an order: the symbol is what a caller writes,
# a keyword is what a caller searches for, and the usage sentence is the
# prose that happens to mention it.
WEIGHT_SYMBOL_EXACT = 100
WEIGHT_SYMBOL_PREFIX = 60
WEIGHT_SYMBOL_INSIDE = 40
WEIGHT_KEYWORD_EXACT = 70
WEIGHT_KEYWORD_INSIDE = 35
WEIGHT_CAPABILITY = 30
WEIGHT_FILE = 20
WEIGHT_USAGE = 15


@dataclass(frozen=True)
class Match:
    """One search result: an entry, why it matched, and how strongly."""

    entry: Entry
    score: int
    matched: tuple[str, ...]

    def to_json(self) -> dict:
        return {
            **self.entry.to_json(),
            "score": self.score,
            "matched": list(self.matched),
        }


def _score_token(entry: Entry, token: str) -> int:
    """How well one query token matches one entry."""
    needle = token.lower()
    symbol = entry.symbol.lower()
    keywords = [keyword.lower() for keyword in entry.keywords]

    best = 0
    if symbol == needle:
        best = WEIGHT_SYMBOL_EXACT
    elif symbol.startswith(needle):
        best = WEIGHT_SYMBOL_PREFIX
    elif needle in symbol:
        best = WEIGHT_SYMBOL_INSIDE

    for keyword in keywords:
        if keyword == needle:
            best = max(best, WEIGHT_KEYWORD_EXACT)
        elif needle in keyword:
            best = max(best, WEIGHT_KEYWORD_INSIDE)

    if needle in entry.capability.lower():
        best = max(best, WEIGHT_CAPABILITY)
    if needle in entry.file.lower():
        best = max(best, WEIGHT_FILE)
    if needle in entry.usage.lower():
        best = max(best, WEIGHT_USAGE)
    return best


def search(
    index: Index,
    query: str,
    *,
    kind: str | None = None,
    file_prefix: str | None = None,
    require_all: bool = False,
    limit: int | None = None,
) -> list[Match]:
    """The entries that answer [query].

    The query is a list of words, and by default an entry matches when any
    of them does. `require_all` asks for entries that match every word, which
    is what a caller means by "empty state AND widget".
    """
    tokens = [token for token in query.split() if token]
    matches: list[Match] = []
    for entry in index.entries:
        if kind is not None and entry.kind != kind:
            continue
        if file_prefix is not None and not entry.file.startswith(file_prefix):
            continue
        if not tokens:
            matches.append(Match(entry=entry, score=0, matched=()))
            continue
        score = 0
        matched: list[str] = []
        for token in tokens:
            token_score = _score_token(entry, token)
            if token_score <= 0:
                if require_all:
                    score = 0
                    break
                continue
            score += token_score
            matched.append(token)
        if score <= 0:
            continue
        matches.append(Match(entry=entry, score=score, matched=tuple(matched)))

    matches.sort(key=lambda match: (-match.score, match.entry.group,
                                    match.entry.capability))
    if limit is not None:
        matches = matches[:limit]
    return matches


# --------------------------------------------------------------------------
# Rendering
# --------------------------------------------------------------------------


def _cell(text: str) -> str:
    """A table cell: no pipe, no line break."""
    return text.replace("|", "\\|").replace("\n", " ").strip()


def render_architecture_section(index: Index) -> str:
    """The 公共模块索引 section, grouped by capability rather than by folder.

    The shape is the one `tool/ci/check_doc_claims.sh` already reads: the
    symbol in the second cell, the file in the third. That gate checks that
    each row still points at a file that declares the symbol it names, and
    the shape has to survive it.
    """
    lines: list[str] = []
    lines.append("<!-- 由 `tool/module_index.py` 从 `docs/module-index.json` 生成。")
    lines.append("     改 JSON，然后运行 `python3 tool/module_index.py render`；")
    lines.append("     不要手改这张表 - `tool/ci/check_module_index.py` 会比对。 -->")
    lines.append("")
    groups: dict[str, list[Entry]] = {}
    for entry in index.entries:
        groups.setdefault(entry.group, []).append(entry)

    for group in index.ordered_groups():
        lines.append(f"### {group}")
        lines.append("")
        lines.append("| 能力 | 入口符号 | 文件 | 用法 |")
        lines.append("| --- | --- | --- | --- |")
        for entry in sorted(groups[group], key=lambda item: item.capability):
            usage = _cell(entry.usage)
            if entry.related:
                names = "、".join(f"`{name}`" for name in entry.related)
                usage = _cell(f"{usage}（同文件另有公开名 {names}）")
            lines.append(
                f"| {_cell(entry.capability)} | `{entry.symbol}` | "
                f"`{entry.file}` | {usage} |"
            )
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def render_catalogue_section(index: Index) -> str:
    """The by-file projection: which public names each file offers.

    The capability table answers "what do I use for X". This one answers the
    other question a reader has: "this file is already open - what is in it?"
    """
    lines: list[str] = []
    lines.append("<!-- 由 `tool/module_index.py` 从 `docs/module-index.json` 生成。")
    lines.append("     改 JSON，然后运行 `python3 tool/module_index.py render`；")
    lines.append("     不要手改这张表 - `tool/ci/check_module_index.py` 会比对。 -->")
    lines.append("")
    by_file: dict[str, list[Entry]] = {}
    for entry in index.entries:
        by_file.setdefault(entry.file, []).append(entry)

    lines.append("| 文件 | 公开名 | 能力 | 类型 |")
    lines.append("| --- | --- | --- | --- |")
    for file in sorted(by_file):
        entries = sorted(by_file[file], key=lambda item: item.symbol)
        names: list[str] = []
        for entry in entries:
            names.append(f"`{entry.symbol}`")
            names.extend(f"`{name}`" for name in entry.related)
        capabilities = "；".join(entry.capability for entry in entries)
        kinds = "、".join(sorted({entry.kind for entry in entries}))
        name_cell = "、".join(names)
        lines.append(
            f"| `{file}` | {name_cell} | {_cell(capabilities)} | {kinds} |"
        )
    lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def replace_section(text: str, start: str, end: str, body: str) -> str:
    """Replace the text between two markers with [body]."""
    begin = text.find(start)
    finish = text.find(end)
    if begin == -1 or finish == -1 or finish < begin:
        raise IndexFormatError(
            f"the markers {start!r} and {end!r} are not both present, in order"
        )
    head = text[: begin + len(start)]
    tail = text[finish:]
    return f"{head}\n{body}\n{tail}"


def section_body(text: str, start: str, end: str) -> str | None:
    """The text between two markers, or None when they are not both there."""
    begin = text.find(start)
    finish = text.find(end)
    if begin == -1 or finish == -1 or finish < begin:
        return None
    return text[begin + len(start) : finish].strip("\n")


# --------------------------------------------------------------------------
# The rules
# --------------------------------------------------------------------------


def structure_problems(index: Index) -> list[str]:
    """Problems with the shape of the index itself."""
    problems: list[str] = []
    capabilities: dict[str, str] = {}
    symbols: dict[str, str] = {}
    for entry in index.entries:
        where = f"{entry.symbol}"
        if not re.fullmatch(r"[A-Za-z_]\w*", entry.symbol):
            problems.append(f"{where}: the entry point is not a Dart identifier")
        for name in entry.claimed_names:
            if name in symbols:
                problems.append(
                    f"{where}: the public name {name} is claimed twice - by "
                    f"{symbols[name]} and by this entry. One name, one row."
                )
            else:
                symbols[name] = where
        if entry.capability in capabilities:
            problems.append(
                f"{where}: the capability {entry.capability!r} is used twice - "
                f"by {capabilities[entry.capability]} and by this entry"
            )
        else:
            capabilities[entry.capability] = where
        if not entry.file.startswith("lib/") or not entry.file.endswith(".dart"):
            problems.append(
                f"{where}: the file {entry.file} is not a Dart file under lib/"
            )
        if not entry.keywords:
            problems.append(
                f"{where}: the entry has no keywords, so a search for the "
                "capability in another language finds nothing"
            )
    for exemption in index.exemptions:
        if exemption.symbol in symbols:
            problems.append(
                f"{exemption.symbol}: the name is exempted and indexed at the "
                "same time; it is either in the index or it is not"
            )
        if not re.fullmatch(r"[A-Za-z_]\w*", exemption.symbol):
            problems.append(
                f"{exemption.symbol}: the exempted name is not a Dart identifier"
            )
    return problems


def symbol_problems(root: Path, index: Index) -> list[str]:
    """Problems with the files and symbols the entries point at."""
    problems: list[str] = []
    for entry in index.entries:
        path = root / entry.file
        if not path.is_file():
            problems.append(
                f"{entry.symbol}: {entry.file} does not exist. The index is a "
                "list of things that are really there."
            )
            continue
        declared = declarations_in_file(path)
        for name in entry.claimed_names:
            if name not in declared:
                problems.append(
                    f"{entry.symbol}: {entry.file} does not declare {name}. "
                    "Update the row and the file in the same commit."
                )
    return problems


def coverage_problems(root: Path, index: Index) -> list[str]:
    """Public names in the scanned directories that the index does not claim.

    This is the rule that makes the index worth keeping: a new shared
    component that nobody wrote down is exactly the kind of thing that gets
    written a second time. The exemption list is the way out of it, and it
    carries a reason, so the decision is visible.
    """
    problems: list[str] = []
    claims = index.names_claimed_by()
    exempted = {exemption.symbol for exemption in index.exemptions}

    for directory in index.scanned_directories:
        path = root / directory
        if not path.is_dir():
            problems.append(
                f"{directory}: the scanned directory does not exist. A rule "
                "about a directory that is not there checks nothing."
            )
            continue
        for source in sorted(path.rglob("*.dart")):
            relative = source.relative_to(root).as_posix()
            for name in sorted(declarations_in_file(source)):
                if name in claims:
                    owner = claims[name][0]
                    if owner.file != relative:
                        problems.append(
                            f"{relative}: declares {name}, but the index "
                            f"claims it for {owner.file}"
                        )
                    continue
                if name in exempted:
                    continue
                problems.append(
                    f"{relative}: declares the public name {name}, which the "
                    "index does not mention. Add a row to "
                    "docs/module-index.json, or an exemption with a reason."
                )

    # An exemption for a name that is gone is a hole nobody is watching: it
    # lets a broken reference through and hides the fact that the file moved.
    for exemption in index.exemptions:
        path = root / exemption.file
        if not path.is_file():
            problems.append(
                f"{exemption.symbol}: the exempted file {exemption.file} does "
                "not exist; delete the exemption"
            )
            continue
        if exemption.symbol not in declarations_in_file(path):
            problems.append(
                f"{exemption.symbol}: {exemption.file} does not declare it "
                "any more; delete the exemption"
            )
    return problems


def rendering_problems(root: Path, index: Index) -> list[str]:
    """Renderings that disagree with the index."""
    problems: list[str] = []
    architecture = root / ARCHITECTURE_PATH
    if not architecture.is_file():
        problems.append(
            f"{ARCHITECTURE_PATH.as_posix()}: the document that carries the "
            "index is missing"
        )
    else:
        text = architecture.read_text(encoding="utf-8")
        body = section_body(text, ARCHITECTURE_START, ARCHITECTURE_END)
        if body is None:
            problems.append(
                f"{ARCHITECTURE_PATH.as_posix()}: the markers "
                f"{ARCHITECTURE_START} / {ARCHITECTURE_END} are not both "
                "present, so the table cannot be checked"
            )
        elif body.strip() != render_architecture_section(index).strip():
            problems.append(
                f"{ARCHITECTURE_PATH.as_posix()}: the public-module table "
                "disagrees with docs/module-index.json. Run "
                "`python3 tool/module_index.py render`."
            )

    catalogue = root / CATALOGUE_PATH
    if not catalogue.is_file():
        problems.append(
            f"{CATALOGUE_PATH.as_posix()}: the searchable catalogue is missing"
        )
    else:
        text = catalogue.read_text(encoding="utf-8")
        body = section_body(text, CATALOGUE_START, CATALOGUE_END)
        if body is None:
            problems.append(
                f"{CATALOGUE_PATH.as_posix()}: the markers "
                f"{CATALOGUE_START} / {CATALOGUE_END} are not both present"
            )
        elif body.strip() != render_catalogue_section(index).strip():
            problems.append(
                f"{CATALOGUE_PATH.as_posix()}: the by-file table disagrees with "
                "docs/module-index.json. Run "
                "`python3 tool/module_index.py render`."
            )
    return problems


def check(root: Path, index: Index | None = None) -> list[str]:
    """Every problem with the index and the tree it describes."""
    if index is None:
        index = load_index(root)
    problems: list[str] = []
    problems.extend(structure_problems(index))
    problems.extend(symbol_problems(root, index))
    problems.extend(coverage_problems(root, index))
    problems.extend(rendering_problems(root, index))
    return problems


# --------------------------------------------------------------------------
# The command line
# --------------------------------------------------------------------------


def _print_matches(matches: list[Match], index: Index, as_json: bool) -> None:
    if as_json:
        print(
            json.dumps(
                [match.to_json() for match in matches],
                ensure_ascii=False,
                indent=2,
            )
        )
        return
    if not matches:
        print(
            f"没有匹配项。索引里有 {len(index.entries)} 条；"
            "用 `python3 tool/module_index.py list` 看全部。"
        )
        return
    for match in matches:
        entry = match.entry
        print(f"{entry.capability}  ·  {entry.symbol}  ·  {entry.file}")
        print(f"    {entry.usage}")
        if entry.related:
            names = "、".join(entry.related)
            print(f"    同文件另有公开名：{names}")
        print(f"    类型：{entry.kind}　关键词：{'、'.join(entry.keywords)}")
        print()


def _render(root: Path, index: Index, check_only: bool) -> int:
    architecture = root / ARCHITECTURE_PATH
    catalogue = root / CATALOGUE_PATH
    changed: list[str] = []

    if architecture.is_file():
        text = architecture.read_text(encoding="utf-8")
        try:
            updated = replace_section(
                text,
                ARCHITECTURE_START,
                ARCHITECTURE_END,
                render_architecture_section(index),
            )
        except IndexFormatError as error:
            print(
                f"{ARCHITECTURE_PATH.as_posix()}: {error}. Put the markers "
                "back, or copy them from another document.",
                file=sys.stderr,
            )
            return 1
        if updated != text:
            changed.append(ARCHITECTURE_PATH.as_posix())
            if not check_only:
                architecture.write_text(updated, encoding="utf-8")
    else:
        print(f"{ARCHITECTURE_PATH.as_posix()} is missing", file=sys.stderr)
        return 1

    if catalogue.is_file():
        text = catalogue.read_text(encoding="utf-8")
        try:
            updated = replace_section(
                text,
                CATALOGUE_START,
                CATALOGUE_END,
                render_catalogue_section(index),
            )
        except IndexFormatError as error:
            print(
                f"{CATALOGUE_PATH.as_posix()}: {error}. Put the markers back, "
                "or copy them from another document.",
                file=sys.stderr,
            )
            return 1
        if updated != text:
            changed.append(CATALOGUE_PATH.as_posix())
            if not check_only:
                catalogue.write_text(updated, encoding="utf-8")
    else:
        print(f"{CATALOGUE_PATH.as_posix()} is missing", file=sys.stderr)
        return 1

    if check_only:
        if changed:
            print(
                "These renderings disagree with the index: "
                + ", ".join(changed),
                file=sys.stderr,
            )
            return 1
        print("The renderings agree with the index.")
        return 0

    if changed:
        print("Rendered: " + ", ".join(changed))
    else:
        print("The renderings were already up to date.")
    return 0


def main(argv: list[str] | None = None) -> int:
    default_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        prog="module_index.py",
        description="Search and check the public module index (#444).",
    )
    parser.add_argument(
        "--root",
        default=str(default_root),
        help="the repository root (default: the one this script lives in)",
    )
    commands = parser.add_subparsers(dest="command", required=True)

    search_command = commands.add_parser(
        "search", help="find the capabilities that answer a question"
    )
    search_command.add_argument("query", help="words to look for")
    search_command.add_argument("--kind", choices=KINDS, help="only one kind")
    search_command.add_argument(
        "--file", dest="file_prefix", help="only files under this path"
    )
    search_command.add_argument(
        "--all",
        dest="require_all",
        action="store_true",
        help="every word has to match, not just one",
    )
    search_command.add_argument("--limit", type=int, help="how many results")
    search_command.add_argument("--json", action="store_true", help="JSON output")

    list_command = commands.add_parser("list", help="every entry, in order")
    list_command.add_argument("--kind", choices=KINDS, help="only one kind")
    list_command.add_argument("--json", action="store_true", help="JSON output")

    show_command = commands.add_parser("show", help="one entry in full")
    show_command.add_argument("symbol", help="the entry point to show")
    show_command.add_argument("--json", action="store_true", help="JSON output")

    commands.add_parser("verify", help="check the index against the tree")
    commands.add_parser("coverage", help="public names the index does not claim")

    render_command = commands.add_parser(
        "render", help="write the rendered sections from the index"
    )
    render_command.add_argument(
        "--check",
        action="store_true",
        help="report what would change instead of writing it",
    )

    args = parser.parse_args(argv)
    root = Path(args.root).resolve()

    try:
        index = load_index(root)
    except IndexFormatError as error:
        print(str(error), file=sys.stderr)
        return 1

    if args.command == "search":
        matches = search(
            index,
            args.query,
            kind=args.kind,
            file_prefix=args.file_prefix,
            require_all=args.require_all,
            limit=args.limit,
        )
        _print_matches(matches, index, args.json)
        return 0

    if args.command == "list":
        order = {group: position for position, group in enumerate(index.ordered_groups())}
        entries = sorted(
            (
                entry
                for entry in index.entries
                if args.kind is None or entry.kind == args.kind
            ),
            key=lambda entry: (order.get(entry.group, len(order)), entry.capability),
        )
        if args.json:
            print(
                json.dumps(
                    [entry.to_json() for entry in entries],
                    ensure_ascii=False,
                    indent=2,
                )
            )
            return 0
        current_group = None
        for entry in entries:
            if entry.group != current_group:
                current_group = entry.group
                print(f"\n{current_group}")
                print("-" * len(current_group))
            print(f"  {entry.capability}  ·  {entry.symbol}  ·  {entry.file}")
        print(f"\n{len(entries)} 条。")
        return 0

    if args.command == "show":
        entry = index.entry_for(args.symbol)
        if entry is None:
            print(f"索引里没有 {args.symbol}。", file=sys.stderr)
            return 1
        if args.json:
            print(json.dumps(entry.to_json(), ensure_ascii=False, indent=2))
            return 0
        print(f"{entry.capability}")
        print(f"  入口符号：{entry.symbol}")
        print(f"  文件：{entry.file}")
        print(f"  类型：{entry.kind}（分组：{entry.group}）")
        print(f"  用法：{entry.usage}")
        if entry.related:
            print(f"  同文件另有公开名：{'、'.join(entry.related)}")
        print(f"  关键词：{'、'.join(entry.keywords)}")
        return 0

    if args.command in {"verify", "coverage"}:
        # `coverage` answers one question - which public names the index does
        # not account for - so it asks the rule that answers it instead of
        # filtering the whole report by the shape of its sentences.
        if args.command == "coverage":
            problems = coverage_problems(root, index)
        else:
            problems = check(root, index)
        for problem in problems:
            print(problem, file=sys.stderr)
        if problems:
            print(f"{len(problems)} 个索引问题。", file=sys.stderr)
            return 1
        print(f"索引与代码一致：{len(index.entries)} 条，{len(index.exemptions)} 个豁免。")
        return 0

    if args.command == "render":
        return _render(root, index, args.check)

    parser.error(f"unknown command {args.command!r}")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
