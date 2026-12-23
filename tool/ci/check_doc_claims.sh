#!/usr/bin/env bash
# Keep the living documentation discoverable and tied to files that exist.
#
# Historical snapshots under docs/archive are indexed and labelled, but are not
# checked for live claims or paths: their value is preserving what was true at
# the time of the review.
#
# Usage: bash tool/ci/check_doc_claims.sh [--root DIRECTORY]
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [[ $# -eq 0 ]]; then
  root="$repo_root"
elif [[ $# -eq 2 && "$1" == "--root" ]]; then
  root="$2"
else
  echo "Usage: $0 [--root DIRECTORY]" >&2
  exit 2
fi

python3 - "$root" <<'PY'
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
docs = root / "docs"
index = docs / "README.md"
problems: list[str] = []

if not docs.is_dir():
    problems.append("docs: directory is missing")
if not index.is_file():
    problems.append("docs/README.md: documentation index is missing")
if not (root / "README.md").is_file():
    problems.append("README.md: repository README is missing")

# The schema number the storage document advertises has to be the number the app
# ships with. `docs/sqlite-storage.md` spent a whole round saying 22 while
# `AppDatabase` said 23, and nothing went red: a stale version in prose is how a
# migration review reads the wrong ladder, and the storage document is exactly
# what a reader trusts when the code is not open. Checked both ways - the
# sentence and the version table, because a table one row short reads as current.
# Skipping when either side is absent keeps the check out of the way of the
# minimal fixture trees the self-tests build, and it costs nothing in the real
# repository: both paths are cited in backticks in `docs/sqlite-storage.md`, so
# the reference check above already rejects deleting either one.
storage_doc = docs / "sqlite-storage.md"
database_file = root / "lib/core/storage/app_database.dart"
if storage_doc.is_file() and database_file.is_file():
    database_source = database_file.read_text(encoding="utf-8")
    declared = re.search(r"int get schemaVersion => (\d+);", database_source)
    if declared is None:
        problems.append(
            "lib/core/storage/app_database.dart: no `int get schemaVersion => "
            "N;` to check the documents against",
        )
    else:
        schema_version = int(declared.group(1))
        storage_text = storage_doc.read_text(encoding="utf-8")
        sentence = re.search(r"`schemaVersion` is (\d+)", storage_text)
        if sentence is None:
            problems.append(
                "docs/sqlite-storage.md: no `schemaVersion` is N claim to check",
            )
        elif int(sentence.group(1)) != schema_version:
            problems.append(
                "docs/sqlite-storage.md: says schemaVersion is "
                f"{sentence.group(1)}, but AppDatabase says {schema_version}",
            )
        tabled = [
            (int(number), text)
            for number, text in re.findall(r"^\| (\d+) \| (.+) \|$", storage_text, re.M)
        ]
        if not tabled:
            problems.append(
                "docs/sqlite-storage.md: no version table to compare with the code",
            )
        else:
            top = max(number for number, _ in tabled)
            if top != schema_version:
                problems.append(
                    "docs/sqlite-storage.md: its version table stops at v"
                    f"{top} while AppDatabase is at {schema_version}",
                )
            if 1 not in [number for number, _ in tabled]:
                problems.append(
                    "docs/sqlite-storage.md: the version table does not state v1, "
                    "the baseline `onCreate` builds",
                )
            duplicated = sorted(
                {
                    number
                    for number in (n for n, _ in tabled)
                    if [n for n, _ in tabled].count(number) > 1
                }
            )
            for number in duplicated:
                problems.append(
                    f"docs/sqlite-storage.md: v{number} appears in the version table twice"
                )

            # The per-step half of the parity, which the aggregate check above
            # cannot see. `onUpgrade` and the table have to agree version by
            # version, and the two directions are deliberately not symmetric:
            #
            #   a step must have a row. The ladder is what runs, so every version
            # it migrates through has to be described - "one row short" is
            # precisely how a bump gets reviewed against the wrong history.
            #
            #   a row may lack a step, but only while it says why. v1 is the
            # `onCreate` baseline, and a step a later release removed leaves its
            # row behind (v14-v16 are that case). Silently allowing those would
            # also silently allow a row invented for a migration nobody wrote, so
            # the exemption is a claim the gate can check: the row has to name a
            # version that really is a step (`dropped in v22`).
            steps = sorted(
                {int(n) for n in re.findall(r"if \(from < (\d+)\)", database_source)}
            )
            documented = {number for number, _ in tabled}
            for step in steps:
                if step < 2 or step > schema_version:
                    problems.append(
                        "lib/core/storage/app_database.dart: `if (from < "
                        f"{step})` is outside 2..{schema_version} - the versions "
                        "a ladder may own (v1 belongs to `onCreate`)",
                    )
                elif step not in documented:
                    problems.append(
                        "docs/sqlite-storage.md: AppDatabase migrates through v"
                        f"{step} but the version table has no row for it",
                    )
            for number, text in tabled:
                if number in steps or number == 1:
                    continue
                dropped = re.search(r"\bdropped in v(\d+)\b", text)
                if dropped is None:
                    problems.append(
                        f"docs/sqlite-storage.md: row v{number} has no migration "
                        "step and no `dropped in vN` explanation"
                    )
                elif int(dropped.group(1)) not in steps:
                    problems.append(
                        f"docs/sqlite-storage.md: row v{number} says v"
                        f"{dropped.group(1)} dropped it, and the ladder has no "
                        "such step"
                    )

            # Renumbering the ladder without its prose is the same mistake
            # wearing the code's clothes, so a step that opens by naming its own
            # version has to name the right one. Only the opening line is read:
            # a step may legitimately mention another version (v4's comment
            # explains what v7 will rebuild).
            for match in re.finditer(
                r"if \(from < (\d+)\) \{\n\s*// v(\d+)\b", database_source
            ):
                if match.group(1) != match.group(2):
                    problems.append(
                        "lib/core/storage/app_database.dart: a `// v"
                        f"{match.group(2)}` comment sits inside the `from < "
                        f"{match.group(1)}` step",
                    )

if problems:
    print("\n".join(problems), file=sys.stderr)
    raise SystemExit(1)

archived_root = docs / "archive"
root_docs = sorted(
    path for path in docs.rglob("*.md") if archived_root not in path.parents
)
archived_docs = sorted(archived_root.glob("*.md"))
all_docs = root_docs + archived_docs
status_pattern = re.compile(r"^> 状态：(active|draft|archived)(?:\s|｜|$)", re.MULTILINE)
# The category says what a document is *for*, which the status alone cannot:
# `active` and `draft` are both "in the tree right now", but one of them
# describes the behaviour the code has and the other describes a plan. The
# reference scan reads that difference, so it has to be in the file.
category_pattern = re.compile(r"^> 状态：\S+ ｜ 类别：(contract|snapshot|draft)(?:\s|｜|$)", re.MULTILINE)

index_text = index.read_text(encoding="utf-8")
for document in all_docs:
    relative = document.relative_to(docs).as_posix()
    text = document.read_text(encoding="utf-8")
    header = "\n".join(text.splitlines()[:8])
    status = status_pattern.search(header)
    if status is None:
        problems.append(
            f"docs/{relative}: missing status header; use '> 状态：active|draft|archived ｜ 类别：… ｜ 最后核对：…'"
        )
        continue
    category = category_pattern.search(header)
    if category is None:
        problems.append(
            f"docs/{relative}: missing category; use '> 状态：{status.group(1)} ｜ "
            f"类别：contract|snapshot|draft ｜ …'. The status says whether the "
            f"document is current; the category says what it is for."
        )
        continue
    # An archived document is a snapshot by definition: it records what was
    # true on a day, and its references are allowed to have rotted.
    if relative.startswith("archive/") and status.group(1) != "archived":
        problems.append(f"docs/{relative}: archived documents must use status 'archived'")
    if not relative.startswith("archive/") and status.group(1) == "archived":
        problems.append(f"docs/{relative}: archived documents must live under docs/archive")
    if relative.startswith("archive/") and category.group(1) != "snapshot":
        problems.append(f"docs/{relative}: archived documents must use category 'snapshot'")
    # A snapshot is a record of a day, so it lives in the archive - with one
    # exception. `code-audit.md` is the audit of a named baseline and has
    # always sat with the living documents, because a reader follows it from
    # the index rather than from the archive. The Dart side keeps the same
    # list in `_historicalDocuments` and asserts the two agree.
    if (
        not relative.startswith("archive/")
        and category.group(1) == "snapshot"
        and relative != "code-audit.md"
    ):
        problems.append(
            f"docs/{relative}: only archived documents (and code-audit.md) "
            f"may use category 'snapshot'"
        )
    if relative == "README.md":
        continue
    link = re.compile(r"\]\(" + re.escape(relative) + r"(?:#[^)]+)?\)")
    if link.search(index_text) is None:
        problems.append(f"docs/{relative}: missing from docs/README.md index")

# Living documentation must not make a claim about the current count of open
# issues. That fact changes outside this repository; link to the issue list
# instead. Archived snapshots intentionally retain their historical wording.
live_documents = [root / "README.md"] + root_docs
stale_issue_claim = re.compile(r"只剩\s*#\d+[^\n。]{0,80}开放")
for document in live_documents:
    text = document.read_text(encoding="utf-8")
    if stale_issue_claim.search(text):
        problems.append(
            f"{document.relative_to(root)}: live documentation must not claim which issue is the only open one"
        )

# The app has one runtime article source (no-wave), but it also ships a
# Notion bundle import/export. "There is only one content source" read as "no
# Notion support at all" and hid a finished feature (#287); say which part is
# meant instead. Archived snapshots keep their historical wording.
single_source_claim = re.compile(r"只有一个内容源|内容源只有一个")
for document in live_documents:
    text = document.read_text(encoding="utf-8")
    if single_source_claim.search(text):
        problems.append(
            f"{document.relative_to(root)}: live documentation must not claim a single content "
            "source without scope; distinguish the runtime source from the Notion bundle "
            "import/export"
        )

# Dependency-pin parity. `sqlite3` is a dev-only pin whose floor is documented in
# prose (docs/troubleshooting.md, docs/local-development.md): the number there is what a
# developer pastes when `flutter pub get` fails to solve. A bump that forgets the prose
# leaves a working-looking instruction that no longer matches pubspec - which is exactly
# what #397 nearly shipped. The rule is coarse on purpose: per *paragraph*, and only about
# the constraint that is currently declared, so writing history next to the truth
# ("it used to sit at ^3.5.2, for a reason that is gone") stays free.
pin_pattern = re.compile(r"^  sqlite3: (\^[\d.]+)$", re.MULTILINE)
pubspec = root / "pubspec.yaml"
declared_pin = pin_pattern.search(
    pubspec.read_text(encoding="utf-8")
    if pubspec.exists()
    else ""
)
if declared_pin is not None:
    caret_claim = re.compile(r"`(\^\d+\.\d+\.\d+)`")
    for document in live_documents:
        text = document.read_text(encoding="utf-8")
        for paragraph in re.split(r"\n[ \t]*\n", text):
            if "sqlite3" not in paragraph:
                continue
            claims = caret_claim.findall(paragraph)
            if not claims or declared_pin.group(1) in claims:
                continue
            relative = document.relative_to(root).as_posix()
            problems.append(
                f"{relative}: a paragraph about `sqlite3` quotes {', '.join(claims)} "
                f"but pubspec.yaml declares {declared_pin.group(1)}; a bump must "
                f"rewrite the prose in the same commit"
            )

# The Flutter version the repository pins is a fact the documents repeat, and
# a stale one is a broken instruction: `docs/local-development.md` tells a
# developer which SDK to install, and `docs/troubleshooting.md` tells them
# what to paste when `pub get` will not solve. Both are read by somebody
# whose next step is to run the command, so a version that no longer matches
# `tool/flutter_version.txt` is worse than no version at all.
#
# The rule is per line, and it only fires where a line mentions Flutter and
# a version number: the pinned SDK is a three-part number, so the line has
# to say which one it means. Archived snapshots are skipped - a snapshot
# that says "we were on 3.29.0" is doing its job.
#
# The pin itself is the source of truth, and `scripts/tests/test_flutter_pin.py`
# already checks that every workflow uses it. What is missing is the other
# half: the prose.
flutter_pin_file = root / "tool" / "flutter_version.txt"
if flutter_pin_file.exists():
    flutter_pin = flutter_pin_file.read_text(encoding="utf-8").strip()
    flutter_mention = re.compile(
        r"^.*flutter[^a-z0-9]*`?([0-9]+\.[0-9]+\.[0-9]+).*$",
        re.IGNORECASE | re.MULTILINE,
    )
    for document in live_documents + [root / "AGENTS.md"]:
        if not document.exists():
            continue
        relative = document.relative_to(root).as_posix()
        source = document.read_text(encoding="utf-8")
        for match in flutter_mention.finditer(source):
            if match.group(1) != flutter_pin:
                problems.append(
                    f"{relative}: says Flutter {match.group(1)}, but "
                    f"tool/flutter_version.txt pins {flutter_pin}"
                )

# Same discipline for the JDK / Java major version pinned in `.github/workflows/ci.yml`:
# if CI builds Android with Java 17 and a guide still claims Java 11 or JDK 21,
# contributors hit Gradle toolchain mismatches before their first build (#440).
ci_workflow_file = root / ".github" / "workflows" / "ci.yml"
if ci_workflow_file.exists():
    jdk_pin_match = re.search(
        r"java-version:\s*[\"']?(\d+)[\"']?",
        ci_workflow_file.read_text(encoding="utf-8"),
    )
    if jdk_pin_match:
        jdk_pin = jdk_pin_match.group(1)
        jdk_mention = re.compile(
            r"\b(?:JDK|Java)\s+`?(\d{1,2})`?\b",
        )
        for document in live_documents + [root / "AGENTS.md", root / "README.md"]:
            if not document.exists():
                continue
            relative = document.relative_to(root).as_posix()
            source = document.read_text(encoding="utf-8")
            for line_number, line in enumerate(source.splitlines(), 1):
                for match in jdk_mention.finditer(line):
                    if match.group(1) != jdk_pin:
                        problems.append(
                            f"{relative}:{line_number}: says Java/JDK "
                            f"{match.group(1)}, but .github/workflows/ci.yml "
                            f"pins java-version {jdk_pin}"
                        )

# Only backticked repository paths are checked. URLs and prose that happen to
# contain a slash are deliberately outside this small contract. A glob or an
# angle-bracket placeholder is documentation notation rather than one concrete
# path and is therefore skipped.
#
# The set of prefixes is the whole point: it used to be `lib/` and `docs/`,
# which meant a document could name a workflow, a CI script, a test fixture or
# an asset that had never existed and nothing would say so. `docs/
# troubleshooting.md` sent readers to `.github/workflows/flutter-test.yml`, a
# file this repository has never had, and the check that exists to keep
# documentation honest could not see it. Native platform directories
# (`android/`, `ios/`, `macos/`, `windows/`) are included as well (#437).
PATH_PREFIXES = (
    "lib",
    "docs",
    "tool",
    "scripts",
    "test",
    "assets",
    ".github",
    "android",
    "ios",
    "macos",
    "windows",
)

# Paths a document names in order to say they are gone or not yet created. The
# sentence is the record, not a link, so the path has to stay missing - and if
# one of these ever appears in the tree, the document and this exemption must
# be updated (#437).
REMOVED_PATHS = {
    "tool/legacy_isar_fixture/": (
        "docs/sqlite-storage.md",
        "the Isar fixture generator was removed with the Isar engine",
    ),
    "test/fixtures/legacy_isar_3_1_0/": (
        "docs/sqlite-storage.md",
        "the Isar import fixture was removed with the Isar engine",
    ),
    # A path inside the built APK, not a path in the repository: the audit
    # script reads the artifact, so it can only be checked against a build.
    "assets/flutter_assets/assets/": (
        "docs/releasing.md",
        "a path inside the built APK, which exists only after a build",
    ),
    # Removed when the unused macOS desktop target was deleted (#467, #494).
    "macos/Podfile": (
        "docs/ci-observability.md",
        "macos/Podfile was removed with the unused desktop target (#467, #494)",
    ),
    # Pending until canonical HTTPS Universal Links / AASA are deployed (#367).
    "ios/Runner/Runner.entitlements": (
        "docs/deep-links.md",
        "Runner.entitlements is not created until associated domains are approved (#367)",
    ),
}

path_pattern = re.compile(
    r"`((?:" + "|".join(re.escape(prefix) for prefix in PATH_PREFIXES) + r")/[^`\n]+)`"
)
line_suffix = re.compile(r":\d+(?:-L?\d+)?$")
for document in live_documents:
    for line_number, line in enumerate(document.read_text(encoding="utf-8").splitlines(), 1):
        for raw_path in path_pattern.findall(line):
            path = raw_path.split("#", 1)[0].rstrip(".,;:")
            path = line_suffix.sub("", path)
            if any(marker in path for marker in ("*", "<", ">", "…")):
                continue
            relative = document.relative_to(root).as_posix()
            if path in REMOVED_PATHS:
                owner, reason = REMOVED_PATHS[path]
                if (root / path).exists():
                    problems.append(
                        f"{relative}:{line_number}: {path} is listed as removed "
                        f"({reason}) but it is in the tree again; update "
                        f"{owner}"
                    )
                elif owner != relative:
                    problems.append(
                        f"{relative}:{line_number}: {path} is a removed path "
                        f"that belongs to {owner}"
                    )
                continue
            # A trailing slash means a directory; `Path.exists` would accept a
            # file at that path too, which is not what the sentence claims.
            if path.endswith("/"):
                if not (root / path.rstrip("/")).is_dir():
                    problems.append(
                        f"{relative}:{line_number}: referenced directory does "
                        f"not exist: {raw_path}"
                    )
                continue
            if not (root / path).exists():
                problems.append(
                    f"{relative}:{line_number}: referenced path does not exist: {raw_path}"
                )

# The names of CI jobs are facts the documents repeat, and a wrong one sends
# a reader to look for a job that has never existed. `docs/troubleshooting.md`
# once named `flutter-test.yml` - a workflow file this repository has never
# had - and three jobs that were all spelled differently from the real ones
# (`flutter-test` for `test`, `flutter-analyze` for `analyze`,
# `android-release-check` for `android-release`). The sentence was in a
# document for people new enough to the project to need it, and the
# conclusion it supported was right while every piece of evidence for it
# pointed at nothing.
#
# The rule reads the job names out of the workflows and compares them with
# the names the documents use in a job context. The context is what makes
# this decidable: a document says "the `analyze` job" or lists job names in
# parentheses after the word "job", and only names in that position are
# claims about a job. A backticked word anywhere else - an environment
# variable, a script path, a Flutter version - is not a job name and is not
# checked here.
#
# The workflow file itself is checked by the path rule above, so a document
# cannot name a workflow that does not exist either. What is added here is the
# name inside the workflow.
workflows_dir = root / ".github" / "workflows"
if workflows_dir.is_dir():
    job_names: set[str] = set()
    for workflow in sorted(workflows_dir.glob("*.yml")):
        source = workflow.read_text(encoding="utf-8")
        in_jobs = False
        for line in source.splitlines():
            # `jobs:` opens the mapping; a key at two-space indentation under
            # it is a job. The indentation check is what keeps `on:`,
            # `permissions:` and `env:` out of the job list.
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            if re.match(r"^jobs:\s*$", stripped):
                in_jobs = True
                continue
            if in_jobs:
                match = re.match(r"^ {2}([A-Za-z0-9_-]+):\s*$", line)
                if match:
                    job_names.add(match.group(1))
                elif line.startswith("  ") and not line.startswith("   "):
                    # Back to two-space indentation but not a key: the end of
                    # the `jobs:` mapping.
                    in_jobs = False

    if job_names:
        # Three shapes cover how the documents actually write it: a name
        # followed by the word ("the `analyze` job"), a name after the word
        # ("作业 `analyze`"), and a parenthesised list of names after the word
        # ("the 6 jobs (`a`, `b`)"). The list form is allowed to wrap across
        # lines, which is how the troubleshooting document writes it.
        name_then_word = re.compile(
            r"`([A-Za-z0-9_-]+)`\s*(?:作业|jobs?)\b",
            re.IGNORECASE,
        )
        word_then_name = re.compile(
            r"(?:作业|jobs?)\s*`([A-Za-z0-9_-]+)`",
            re.IGNORECASE,
        )
        job_list = re.compile(
            r"(?:作业|jobs?)\s*[（(]\s*`([A-Za-z0-9_-]+)`"
            r"(?:\s*[,、，]\s*`[A-Za-z0-9_-]+`)*\s*[)）]",
            re.IGNORECASE | re.DOTALL,
        )

        def looks_like_a_job(name: str) -> bool:
            # An environment variable is a backticked name too, and one that
            # a sentence about a workflow might well carry ("the workflow uses
            # `FLUTTER_VERSION`"). Those are not job claims, so they are not
            # checked here.
            return not (name.isupper() and "_" in name)

        for document in live_documents + [root / "AGENTS.md"]:
            if not document.exists():
                continue
            relative = document.relative_to(root).as_posix()
            source = document.read_text(encoding="utf-8")
            claimed: list[tuple[str, int]] = []
            for pattern in (name_then_word, word_then_name):
                for match in pattern.finditer(source):
                    if looks_like_a_job(match.group(1)):
                        claimed.append(
                            (match.group(1), source[: match.start()].count("\n") + 1)
                        )
            for match in job_list.finditer(source):
                for name in re.findall(r"`([A-Za-z0-9_-]+)`", match.group(0)):
                    claimed.append(
                        (name, source[: match.start()].count("\n") + 1)
                    )
            for name, line_number in claimed:
                if name not in job_names:
                    problems.append(
                        f"{relative}:{line_number}: names the job `{name}`, but no "
                        f"workflow in .github/workflows defines it. Known jobs: "
                        f"{', '.join(sorted(job_names))}"
                    )

# The names of the files that sit next to a mobile artifact are facts the
# documents repeat, because the document is what tells a person which file
# inside the downloaded ZIP carries the checksums and which one says what the
# build was. A renamed file leaves the document describing a ZIP that has
# nothing in it.
#
# The names are read out of the script that writes them, so the script stays
# the place that decides and the document stays the place that describes.
#
# The family is what makes the check decidable: the script names its output
# in the shouting hyphenated style of a checksum or a build stamp
# (`SHA256SUMS.txt`, `BUILD-INFO.txt`), and that style is the signal that a
# backticked `.txt` name in a document is a claim about an artifact file. A
# log or a fixture would be named in lower case, and is left alone.
artifact_script = root / "tool" / "mobile" / "artifact_metadata.py"
if artifact_script.exists():
    script_source = artifact_script.read_text(encoding="utf-8")
    produced = set(
        re.findall(r"directory\s*/\s*'([^']+\.txt)'", script_source)
    )
    if produced:
        artifact_name = re.compile(r"`([A-Z][A-Z0-9-]*\.txt)`")
        for document in live_documents + [root / "AGENTS.md"]:
            if not document.exists():
                continue
            relative = document.relative_to(root).as_posix()
            source = document.read_text(encoding="utf-8")
            for line_number, line in enumerate(source.splitlines(), 1):
                for name in artifact_name.findall(line):
                    if name in produced:
                        continue
                    problems.append(
                        f"{relative}:{line_number}: names the artifact file "
                        f"`{name}`, but tool/mobile/artifact_metadata.py writes "
                        f"{', '.join(sorted(produced))}"
                    )

# The coverage floor is a number the documents repeat and a reviewer checks
# against the file the gate reads. A threshold that moved and a document that
# did not move with it tells a reader the floor is lower than it is, and the
# person who trusts it stops caring about the gap.
#
# The threshold lives in JSON, so the JSON is the source of truth and the
# documents are compared against it. The document has to say the number
# somewhere; a document that only points at the file is not wrong, and is
# not checked.
coverage_file = root / "tool" / "ci" / "coverage_threshold.json"
if coverage_file.exists():
    try:
        coverage_config = json.loads(coverage_file.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        coverage_config = {}
    floor = coverage_config.get("minimum_line_coverage")
    if isinstance(floor, int):
        # A percentage written next to the words that name the floor. The
        # number has to be there; "the floor in the JSON" is not a claim the
        # gate can check, and the file is cited by path anyway. The gap
        # between the words and the number may hold a line break - the
        # Chinese sentence puts the number in the next clause - so it is
        # matched across lines but never across another number.
        floor_claim = re.compile(
            r"(?:最低行覆盖率|coverage floor|line coverage floor|minimum line "
            r"coverage|minimum_line_coverage)[^0-9%]{0,60}?(\d{1,3})\s*%",
            re.IGNORECASE,
        )
        for document in live_documents:
            if not document.exists():
                continue
            relative = document.relative_to(root).as_posix()
            source = document.read_text(encoding="utf-8")
            for match in floor_claim.finditer(source):
                claimed = int(match.group(1))
                if claimed != floor:
                    line_number = source[: match.start()].count("\n") + 1
                    problems.append(
                        f"{relative}:{line_number}: says the coverage floor is "
                        f"{claimed}%, but tool/ci/coverage_threshold.json "
                        f"records minimum_line_coverage {floor}"
                    )

# The public-module index is a list of things that already exist, and the
# whole reason it exists is that a reader could not find them. A row that
# points at a symbol which was renamed or deleted is worse than no row: the
# reader follows it, finds nothing, and concludes the capability does not
# exist - which is exactly the belief the index was written to remove.
#
# The table row is the unit: a symbol, the file it lives in, and what it is
# for. The path rule above already checks that the file exists; this checks
# that the file still declares the symbol the row names.
index_doc = docs / "architecture.md"
if index_doc.exists():
    index_source = index_doc.read_text(encoding="utf-8")
    # `symbol` | `lib/...dart` | description
    index_row = re.compile(
        r"^\|\s*[^|]*\|\s*`([A-Za-z_][A-Za-z0-9_]*)`[^|]*\|\s*`([^`]+\.dart)`",
        re.MULTILINE,
    )
    for match in index_row.finditer(index_source):
        symbol, path = match.group(1), match.group(2)
        source_file = root / path
        if not source_file.exists():
            # The path rule reports this one already.
            continue
        declaration = source_file.read_text(encoding="utf-8")
        declares = re.search(
            r"\b(?:class|mixin|enum|extension|typedef)\s+" + re.escape(symbol) + r"\b",
            declaration,
        ) or re.search(
            r"^\s*(?:Future<[^>]*>|[\w<>?,\s]+)\s+" + re.escape(symbol)
            + r"(?:<[^>]*>)?\s*\(",
            declaration,
            re.MULTILINE,
        ) or re.search(
            # A constant or a variable: `final GlobalKey<...> name = ...`.
            # The index may name one - the root messenger key is one - and a
            # row that points at a constant is as real as a row that points
            # at a class.
            r"^\s*(?:const|final|late\s+final|var)\s+"
            r"(?:[\w<>?,\s]+\s+)?" + re.escape(symbol) + r"\s*=",
            declaration,
            re.MULTILINE,
        )
        if declares is None:
            line_number = index_source[: match.start()].count("\n") + 1
            problems.append(
                f"docs/architecture.md:{line_number}: the public-module index "
                f"names `{symbol}` in {path}, but that file does not declare it; "
                f"update the row or the file in the same commit"
            )

if problems:
    print("\n".join(problems), file=sys.stderr)
    print(f"{len(problems)} documentation claim violation(s).", file=sys.stderr)
    raise SystemExit(1)

print("Documentation index, status headers, live claims, and referenced paths are valid.")
PY
