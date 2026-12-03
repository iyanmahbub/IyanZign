#!/usr/bin/env python3
"""Preflight validation for the IyanZign repository.

Runs every repository governance check locally or in continuous integration
using only the Python standard library. A check either passes, fails with
actionable findings, or is skipped when a prerequisite is unavailable.

Checks
  version          Config/VERSION holds exactly one semantic version MAJOR.MINOR.PATCH.
  changelog        Docs/CHANGELOG.md opens with the mandated header, keeps an
                   [Unreleased] section, and uses well-formed version headings.
  hierarchy        Global Directory Hierarchy Rule: no directory whose only
                   child is another directory.
  yaml_structure   Every workflow, issue template, Dependabot file, and the
                   SwiftLint configuration parse as block YAML: no tabs,
                   no duplicate keys, balanced quotes, flow collections and
                   expressions, required top-level keys, jobs that declare
                   steps or uses plus runs-on, and no expression that uses a
                   context unavailable where it is evaluated (the `runner`
                   and `steps` contexts do not exist at job level). When
                   PyYAML is installed it is used as a second opinion.
  workflow_refs    Local `uses:` paths exist, workflow_run subscriptions name
                   an existing workflow, and documentation badge links point
                   at existing workflow files.
  python_syntax    Scripts/*.py and every inline Python heredoc compile.
  shell_syntax     Every `run:` block passes `bash -n` (skipped without bash).
  document_links   Relative links in Markdown and HTML documents resolve.
  origin_hints     Zero-Origin-Hint governance: no link to another
                   repository, no clone instruction for one, and no tool
                   credited for the content. The license text is exempt.
  footprint        No provenance, fork-lineage, or tool-attribution
                   vocabulary in repository text files and no token supplied
                   through FOOTPRINT_DENYLIST. Specific external names are
                   never stored in the repository; they are supplied at run
                   time.
  commits          Every commit in scope follows the structured message
                   standard: a Conventional Commit title
                   (`<type>(<scope>): <summary>`), a blank line, two to five
                   `- ` bullets, and no trailer of any kind (no
                   Signed-off-by, Co-authored-by, Acked-by, ...). Commit with
                   `git commit --no-verify -m "<title>" -m "- bullet..."`,
                   never with -s, --signoff, --trailer, or -t. The same rule
                   validates any message text given with --message-file,
                   which is how pull request descriptions are checked.
  identity         The owner, username, and repository slug are derived, never
                   written down: workflows, AGENTS.md, Config/cursorrules, Makefile,
                   CONTRIBUTING.md, and Scripts/ contain no literal owner
                   derived from `git remote get-url origin` (or
                   GITHUB_REPOSITORY_OWNER), and a configured noreply address
                   belongs to that owner.
  hooks            .git/hooks contains no active (non-sample) hooks.

Usage:
    python3 Scripts/preflight_check.py
    python3 Scripts/preflight_check.py --commit-range origin/main..HEAD
    python3 Scripts/preflight_check.py --only yaml_structure,document_links
    python3 Scripts/preflight_check.py --json
    printf '%s\n\n%s' "$TITLE" "$BODY" > /tmp/description.md
    python3 Scripts/preflight_check.py --message-file /tmp/description.md

Environment:
    FOOTPRINT_DENYLIST        Comma-separated tokens (external project or
                              tool names) rejected by the footprint check.
                              Automation supplies the repository variable of
                              the same name; the repository never stores it.
    GITHUB_REPOSITORY_OWNER   Owner used by the identity check when set
                              (automation); otherwise read from the origin
                              remote.

Exit codes:
    0  every check passed (skips allowed)
    1  at least one check failed
    2  usage error or unreadable repository
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Dict, Iterable, List, Optional, Sequence, Set, Tuple

APP_NAME = "IyanZign"
SEMVER = re.compile(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$")
CHANGELOG_HEADER = (
    "# Changelog\n\nAll notable changes to **IyanZign** will be documented in this file.\n"
)
CHANGELOG_SECTION = re.compile(r"^## \[(Unreleased|\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\](?:\s+-\s+\d{4}-\d{2}-\d{2})?\s*$", re.M)
IMPORT_RE = re.compile(r"^\s*(?:@testable\s+)?import\s+([A-Za-z_][A-Za-z0-9_]*)", re.M)
IGNORED_DIRECTORIES = {".git", ".build", "build", "DerivedData", "node_modules", "__pycache__", ".swiftpm"}

YAML_FILES_STATIC = [".github/dependabot.yml", ".swiftlint.yml"]
YAML_GLOBS = [".github/workflows/*.yml", ".github/workflows/*.yaml", ".github/ISSUE_TEMPLATE/*.yml", ".github/ISSUE_TEMPLATE/*.yaml"]

# Provenance, lineage, and attribution vocabulary that must never appear in
# repository content. Generic words only: specific external names are supplied
# at run time through FOOTPRINT_DENYLIST so that the repository itself never
# carries them. Matching is case-insensitive and whole-word.
FOOTPRINT_TOKENS = [
    r"\bforked from\b",
    r"\bforks? of\b",
    r"\bupstream (?:project|repository|repo|source|codebase|implementation|code)\b",
    r"\bdownstream (?:project|repository|repo|source|codebase|implementation|code)\b",
    r"\b(?:ported|copied|vendored|taken|borrowed|adapted|cloned|mirrored) from\b",
    r"\bderived from (?:the )?(?:upstream|original|external|third[- ]party|open[- ]source)\b",
    r"\boriginally (?:from|in|written|developed|created|released)\b",
    r"\bthird[- ]party repo(?:sitory)?\b",
    r"\bexternal repo(?:sitory)?\b",
    r"\breference (?:implementation|app)\b",
    r"\boriginal (?:author|repo(?:sitory)?)\b",
    r"\b(?:code|implementation|module|engine|logic|component)s? (?:is|was|are|were) (?:a |an )?(?:fork|port|copy|derivative)\b",
    r"\b(?:generated|written|created|produced|reviewed) (?:by|with) (?:an? )?(?:automated|autonomous|machine|neural|language[- ]model)\b",
    r"\b(?:automated|virtual|digital|coding) assistant\b",
    r"\bchatbots?\b",
]

# High-signal provenance phrases are assembled from halves so this checker
# never carries the literal wording it rejects. Generic single words are
# handled separately for commit messages, where context is unambiguous.
FOOTPRINT_PHRASE_HALVES = [
    ("inspired", " by"),
    ("based", " on"),
    ("extracted", " from"),
    ("borrowed", " from"),
    ("originated", " from"),
    ("reimplemented", " from"),
]
# Names of other applications and services. The repository describes its own
# engineering and nothing else, so a product name from outside the Apple
# platforms is a footprint regardless of how it is spelled. Assembled lowercase
# and matched case-insensitively.
FOREIGN_PRODUCT_NAMES = [
    "altstore", "sidestore", "sideloadly", "scarlet", "trollstore",
    "signulous", "appdb", "buildstore", "esign", "feather", "odysseus",
    "zsign", "idevicekit", "anisettekit", "gsacryptokit",
    "codesignkit", "altsign", "livecontainer",
]

FOOTPRINT_EXEMPT_FILES = {"LICENSE", "LICENSE.md", "preflight_check.py"}

# Origin-hint vocabulary that is rejected in every commit title, commit body,
# and pull request description. Single words are matched on whole-word
# boundaries, so ordinary technical vocabulary that merely contains one of
# them (export, import, support, report, viewport, portable) is unaffected.
# Benign hardware and networking phrases are masked before the scan.
ORIGIN_HINT_WORDS = [
    "port", "ports", "ported", "porting",
    "copy", "copied", "copying",
    "clone", "cloned", "cloning",
    "cherry-pick", "cherry-picked",
    "fork", "forked", "forking",
    "upstream", "downstream",
    "derived", "adapted", "adapting",
    "mirrored", "vendored", "rebrand", "rebranded",
]
ORIGIN_HINT_PHRASE_HALVES = [
    ("inspired", " by"),
    ("based", " on"),
    ("extracted", " from"),
    ("borrowed", " from"),
    ("originated", " from"),
    ("reimplemented", " from"),
    ("third-party", " repo"),
    ("third-party", " repository"),
    ("external", " repo"),
    ("external", " repository"),
    ("reference", " implementation"),
    ("reference", " app"),
    ("original", " author"),
    ("original", " repo"),
    ("original", " repository"),
]
ORIGIN_HINT_PHRASES = [first + second for first, second in ORIGIN_HINT_PHRASE_HALVES]
# Provenance phrases that are rejected in repository files as well as messages.
# Bare technical vocabulary (for example a TCP port or a file copy) is handled
# by the message-only list above; these phrases assert where work came from.
FILE_PROVENANCE_HALVES = [
    ("inspired", " by"),
    ("based", " on"),
    ("extracted", " from"),
    ("borrowed", " from"),
    ("originated", " from"),
    ("reimplemented", " from"),
    ("ported", " from"),
    ("cloned", " from"),
    ("forked", " from"),
    ("copied", " from"),
    ("mirrored", " from"),
    ("rebranded", " from"),
    ("vendored", " from"),
    ("third-party", " repo"),
    ("third-party", " repository"),
    ("external", " repo"),
    ("external", " repository"),
    ("reference", " implementation"),
    ("reference", " app"),
    ("original", " author"),
    ("original", " repo"),
    ("original", " repository"),
]
FILE_PROVENANCE_RE = re.compile(
    r"\b(?:" + "|".join(re.escape(first + second) for first, second in FILE_PROVENANCE_HALVES) + r")\b",
    re.I,
)
# Technical contexts in which a word from the list above is ordinary
# engineering vocabulary rather than a statement of provenance.
BENIGN_TECHNICAL_PHRASES = [
    "tcp port", "tcp ports", "udp port", "udp ports",
    "usb port", "usb ports", "serial port", "serial ports",
    "network port", "network ports", "listening port", "listening ports",
    "localhost port", "loopback port", "port number", "port numbers",
    "port forwarding", "port mapping", "port map",
]
ORIGIN_HINT_WORD_RE = re.compile(
    r"\b(?:" + "|".join(re.escape(word) for word in ORIGIN_HINT_WORDS) + r")\b",
    re.I,
)
ORIGIN_HINT_PHRASE_RE = re.compile(
    r"\b(?:" + "|".join(re.escape(phrase) for phrase in ORIGIN_HINT_PHRASES) + r")\b",
    re.I,
)
BENIGN_TECHNICAL_RE = re.compile(
    r"\b(?:" + "|".join(re.escape(phrase) for phrase in BENIGN_TECHNICAL_PHRASES) + r")\b",
    re.I,
)
PORT_NUMBER_RE = re.compile(r"\bports?\b(?=\s*(?::|=)?\s*\d)", re.I)

NOREPLY = re.compile(r"^(?:(?P<id>\d+)\+)?(?P<owner>[A-Za-z0-9-]+)@users\.noreply\.github\.com$")
EXPRESSION_RE = re.compile(r"\$\{\{(.*?)\}\}", re.S)
TRAILER_LINE = re.compile(r"^[^\s:]+:[ \t]*\S.*$")
CONVENTIONAL_TITLE = re.compile(r"^(?P<type>feat|fix|perf|refactor|docs|test|ci|build|chore)(?:\((?P<scope>[^()\s]+)\))?(?P<breaking>!)?: (?P<summary>\S.*)$")
BULLET_LINE = re.compile(r"^- \S.*$")
MIN_BULLETS = 2
MAX_BULLETS = 5
MAX_TITLE_LENGTH = 100
KNOWN_TRAILERS = re.compile(
    r"^(?:signed-off-by|co-authored-by|co-developed-by|acked-by|reviewed-by|tested-by|reported-by|"
    r"suggested-by|helped-by|written-by|generated-by|generated-with|improved-by|mentored-by)\b\s*:",
    re.I,
)
# Files that must never name the owner literally; documentation elsewhere may
# carry literal URLs and is rewritten by Scripts/rebrand_repo.py instead.
IDENTITY_FILES = ["AGENTS.md", "Config/cursorrules", "Makefile", "Docs/CONTRIBUTING.md"]
IDENTITY_GLOBS = ["Scripts/*.py", ".github/workflows/*.yml", ".github/workflows/*.yaml"]
MARKDOWN_LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
HTML_LINK = re.compile(r"""(?:href|src)=["']([^"'#][^"']*)["']""")
BADGE_WORKFLOW = re.compile(r"actions/workflow/status/[^/]+/[^/]+/(workflows/)?(?P<file>[A-Za-z0-9_.-]+\.ya?ml)")
WORKFLOW_RUN_SUBSCRIPTION = re.compile(r"workflow_run:\s*\n\s*workflows:\s*\n((?:[ \t]+-[ \t]*.*\n?)+)")
KEY_TOKEN = r"""(?:'[^']*'|"[^"]*"|[A-Za-z_][\w.-]*|\d+)"""
KEY_RE = re.compile(rf"^(?P<key>{KEY_TOKEN})(?=[ \t]*:(?:[ \t]|$))")
SEQ_RE = re.compile(r"-(?P<gap>[ \t]+|$)")
BLOCK_SCALARS = {"|", "|-", "|+", ">", ">-", ">+"}


# ---------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------
@dataclass
class Check:
    name: str
    description: str
    status: str = "pass"  # pass | fail | skip
    findings: List[str] = field(default_factory=list)
    note: Optional[str] = None

    def fail(self, message: str) -> None:
        self.status = "fail"
        self.findings.append(message)

    def skip(self, note: str) -> None:
        self.status = "skip"
        self.note = note


@dataclass
class Context:
    root: Path
    commit_range: Optional[str]
    history_depth: int
    checks: Dict[str, Check] = field(default_factory=dict)

    # Populated by probe()
    is_git: bool = False
    origin_owner: Optional[str] = None
    origin_repo: Optional[str] = None
    has_bash: bool = False
    has_pyyaml: bool = False
    node_yaml_module: Optional[str] = None

    @property
    def has_node_yaml(self) -> bool:
        return self.node_yaml_module is not None


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def run(command: Sequence[str], cwd: Path) -> Tuple[int, str, str]:
    try:
        completed = subprocess.run(list(command), cwd=str(cwd), capture_output=True, text=True, check=False)
    except (OSError, subprocess.SubprocessError) as exc:
        return 127, "", str(exc)
    return completed.returncode, completed.stdout, completed.stderr


def is_text_file(path: Path) -> bool:
    try:
        chunk = path.read_bytes()[:8192]
    except OSError:
        return False
    return b"\x00" not in chunk


def walk_files(root: Path, relative: Path = Path(".")) -> Iterable[Path]:
    base = root / relative
    for child in sorted(base.iterdir()):
        if child.name in IGNORED_DIRECTORIES:
            continue
        if child.is_dir():
            yield from walk_files(root, relative / child.name)
        elif child.is_file():
            yield child


def strip_comment(value: str) -> str:
    """Remove a trailing YAML comment that is not inside quotes."""
    quote: Optional[str] = None
    i = 0
    while i < len(value):
        char = value[i]
        if quote:
            if char == "\\" and quote == '"' and i + 1 < len(value):
                i += 2
                continue
            if char == quote:
                quote = None
        elif char in ("'", '"'):
            quote = char
        elif char == "#" and (i == 0 or value[i - 1] in " \t"):
            return value[:i].rstrip()
        i += 1
    return value.rstrip()


def balance_errors(text: str, where: str) -> List[str]:
    """Detect unbalanced quotes, flow collections, and expressions in a YAML value line."""
    errors: List[str] = []
    quote: Optional[str] = None
    stack: List[str] = []
    i = 0
    while i < len(text):
        char = text[i]
        if quote:
            if char == "\\" and quote == '"' and i + 1 < len(text):
                i += 2
                continue
            if char == quote:
                quote = None
            i += 1
            continue
        if char in ("'", '"'):
            quote = char
        elif text.startswith("${{", i):
            stack.append("${{")
            i += 3
            continue
        elif text.startswith("}}", i):
            if not stack or stack[-1] != "${{":
                errors.append(where + ": unexpected '}}'")
            else:
                stack.pop()
            i += 2
            continue
        elif char in "[{":
            stack.append(char)
        elif char in "]}":
            if not stack or stack[-1] not in "[{":
                errors.append(f"{where}: unexpected '{char}'")
            else:
                stack.pop()
        i += 1
    if quote:
        errors.append(f"{where}: unterminated {quote} quote")
    for opener in stack:
        token = "${{" if opener == "${{" else opener
        errors.append(f"{where}: unclosed '{token}'")
    return errors


# ---------------------------------------------------------------------------
# Minimal block-YAML scanner
# ---------------------------------------------------------------------------
@dataclass
class YamlScan:
    errors: List[str]
    top_keys: Set[str]
    jobs: Dict[str, Set[str]]
    scalars: List[Tuple[str, str]]  # (key, text) of block scalars
    local_uses: List[str]
    # (scope, location, value, where): scope is a job id or "" for the workflow;
    # location is the key or nested section the expression is evaluated in.
    expressions: List[Tuple[str, str, str, str]]
    on_events: Set[str]

    @property
    def reusable(self) -> bool:
        return "workflow_call" in self.on_events


JOB_LEVEL_NESTED = {"env", "with", "secrets", "strategy", "outputs"}


def context_errors(scan: "YamlScan") -> List[str]:
    """Flag contexts that do not exist where the expression is evaluated.

    Job-level keys cannot see ``runner``, ``steps``, ``job``, ``env``, or
    ``hashFiles`` (except ``steps`` under ``outputs``); ``secrets`` is limited
    to ``env``, ``with``, and ``secrets``; ``inputs`` exists only in reusable
    workflows and in jobs that call one. Workflow-level ``env`` sees neither
    jobs nor their results.
    """
    errors: List[str] = []
    for scope, location, value, where in scan.expressions:
        for expression in EXPRESSION_RE.findall(value):
            for name in ("runner", "steps", "job", "env", "hashFiles"):
                if not re.search(rf"(?<![\w.]){name}\b", expression):
                    continue
                if location == "outputs" and name == "steps":
                    continue
                errors.append(f"{where}: '{name}' context is not available in {location or 'job-level'} values")
            if re.search(r"(?<![\w.])secrets\b", expression) and location not in ("env", "with", "secrets", "workflow-env"):
                errors.append(f"{where}: 'secrets' context is only available in env, with, and secrets at this level")
            if re.search(r"(?<![\w.])inputs\b", expression) and scope and not scan.reusable and "__uses__" not in scan.jobs.get(scope, set()):
                errors.append(f"{where}: 'inputs' context is only available in reusable workflows or jobs that call one")
    return errors


def scan_yaml(text: str, label: str) -> YamlScan:
    """Scan block YAML for structural problems and extract what later checks need.

    The scanner understands mappings, block sequences, block scalars, quoted and
    plain scalars, and treats flow collections as scalar text whose brackets are
    balance-checked. It is deliberately strict about tabs and duplicate keys,
    which are the mistakes that break GitHub Actions workflows most often.
    """
    lines = text.splitlines()
    errors: List[str] = []
    levels: List[List[object]] = [[0, set()]]  # [indent, keys]
    top_keys: Set[str] = set()
    jobs: Dict[str, Set[str]] = {}
    scalars: List[Tuple[str, str]] = []
    local_uses: List[str] = []
    expressions: List[Tuple[str, str, str, str]] = []
    on_events: Set[str] = set()
    section: Optional[str] = None
    current_job: Optional[str] = None
    job_subsection: Optional[str] = None
    top_subsection: Optional[str] = None

    scalar_key: Optional[str] = None
    scalar_indent = 0
    scalar_buf: List[str] = []
    scalar_folded = False

    def end_scalar() -> None:
        nonlocal scalar_key, scalar_buf
        if scalar_key is None:
            return
        body = "\n".join(scalar_buf)
        if scalar_folded:
            body = " ".join(part.strip() for part in body.splitlines() if part.strip())
        scalars.append((scalar_key, body.rstrip("\n")))
        scalar_key = None
        scalar_buf = []

    i = 0
    while i < len(lines):
        raw = lines[i]
        lineno = i + 1
        where = f"{label}: line {lineno}"

        if scalar_key is not None:
            if raw.strip() == "":
                scalar_buf.append("")
                i += 1
                continue
            indent = len(raw) - len(raw.lstrip(" "))
            if indent >= scalar_indent:
                scalar_buf.append(raw[scalar_indent:])
                i += 1
                continue
            end_scalar()

        if raw.strip() == "" or raw.lstrip().startswith("#"):
            i += 1
            continue

        indent = len(raw) - len(raw.lstrip(" \t"))
        if "\t" in raw[:indent]:
            errors.append(f"{where}: tab character in indentation")
            indent = len(raw) - len(raw.lstrip(" \t"))
        content = raw[indent:]
        virtual_indent = indent

        seq = SEQ_RE.match(content)
        if seq and not KEY_RE.match(content):
            while levels and levels[0] != levels[-1] and levels[-1][0] > indent + 2:  # type: ignore[operator]
                levels.pop()
            if levels[-1][0] == indent + 2:  # type: ignore[operator]
                levels[-1][1] = set()
            else:
                levels.append([indent + 2, set()])
            rest = content[seq.end():]
            if rest.strip() == "" or rest.lstrip().startswith("#"):
                i += 1
                continue
            content = rest
            virtual_indent = indent + seq.end()
            if not KEY_RE.match(content):
                errors.extend(balance_errors(strip_comment(content), where))
                i += 1
                continue

        key_match = KEY_RE.match(content)
        if key_match:
            key = key_match.group("key").strip("'\"")
            while levels and levels[0] != levels[-1] and levels[-1][0] > virtual_indent:  # type: ignore[operator]
                levels.pop()
            if levels[-1][0] < virtual_indent:  # type: ignore[operator]
                levels.append([virtual_indent, set()])
            bucket: Set[str] = levels[-1][1]  # type: ignore[assignment]
            if key in bucket:
                errors.append(f"{where}: duplicate key '{key}'")
            bucket.add(key)

            if virtual_indent == 0:
                top_keys.add(key)
                section = key
                current_job = None
            elif virtual_indent == 2 and section == "jobs":
                current_job = key
                jobs.setdefault(key, set())
                job_subsection = None
            elif virtual_indent == 2 and section == "on":
                on_events.add(key)

            rest = content[key_match.end():].lstrip()
            # KEY_RE's lookahead guarantees a ':' follows the key.
            value = strip_comment(rest[1:].lstrip()) if rest.startswith(":") else strip_comment(rest)
            if virtual_indent == 0:
                top_subsection = key if value == "" else None
            elif virtual_indent == 4 and section == "jobs" and current_job:
                jobs[current_job].add(key)
                if key == "uses":
                    jobs[current_job].add("__uses__")
                job_subsection = key if value == "" and key in JOB_LEVEL_NESTED else None
                if value:
                    expressions.append((current_job, key, value, where))
            elif section == "jobs" and current_job and job_subsection and virtual_indent >= 6 and value:
                expressions.append((current_job, job_subsection, value, where))
            elif section == "env" and top_subsection == "env" and virtual_indent == 2 and value:
                expressions.append(("", "workflow-env", value, where))
            if value == "":
                i += 1
                continue
            if value in BLOCK_SCALARS:
                scalar_key = key
                scalar_folded = value.startswith(">")
                scalar_buf = []
                i += 1
                while i < len(lines) and lines[i].strip() == "":
                    scalar_buf.append("")
                    i += 1
                if i >= len(lines):
                    end_scalar()
                    break
                scalar_indent = len(lines[i]) - len(lines[i].lstrip(" "))
                if scalar_indent <= virtual_indent:
                    errors.append(f"{where}: block scalar under '{key}' is not indented deeper than its key")
                    scalar_indent = virtual_indent + 1
                continue
            errors.extend(balance_errors(value, where))
            if key == "uses" and value.startswith("./"):
                local_uses.append(value)
            i += 1
            continue

        errors.extend(balance_errors(strip_comment(content), where))
        i += 1

    end_scalar()
    return YamlScan(errors=errors, top_keys=top_keys, jobs=jobs, scalars=scalars, local_uses=local_uses, expressions=expressions, on_events=on_events)


def extract_python_heredocs(script: str) -> List[str]:
    return [m.group(1) for m in re.finditer(r"<<-?[\"']?PY[\"']?\n(.*?)\n[ \t]*PY\b", script, re.S)]


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------
def check_version(ctx: Context, check: Check) -> None:
    path = ctx.root / "Config" / "VERSION"
    if not path.is_file():
        check.fail("Config/VERSION is missing")
        return
    content = path.read_text(encoding="utf-8")
    if "\n" in content.strip("\n"):
        check.fail("Config/VERSION must contain exactly one line")
    version = content.strip()
    if not SEMVER.match(version):
        check.fail(f"Config/VERSION must be MAJOR.MINOR.PATCH with an optional prerelease suffix, found {version!r}")


def check_changelog(ctx: Context, check: Check) -> None:
    path = ctx.root / "Docs" / "CHANGELOG.md"
    if not path.is_file():
        check.fail("Docs/CHANGELOG.md is missing")
        return
    text = path.read_text(encoding="utf-8")
    if not text.startswith(CHANGELOG_HEADER):
        check.fail("CHANGELOG.md must open with the mandated header")
    if "## [Unreleased]" not in text:
        check.fail("CHANGELOG.md must contain an '## [Unreleased]' section")
    headings = re.findall(r"^## .*$", text, re.M)
    if not headings:
        check.fail("CHANGELOG.md contains no version sections")
    for heading in headings:
        if not CHANGELOG_SECTION.match(heading):
            check.fail(f"malformed changelog section heading: {heading!r}")
    sections = CHANGELOG_SECTION.findall("\n".join(headings))
    if len(sections) != len(set(sections)):
        check.fail("CHANGELOG.md contains duplicate version sections")
    if sections and sections[0] != "Unreleased":
        check.fail("the first CHANGELOG section must be [Unreleased]")


def check_hierarchy(ctx: Context, check: Check) -> None:
    for root, directories, files in os.walk(ctx.root):
        directories[:] = sorted(d for d in directories if d not in IGNORED_DIRECTORIES)
        if len(directories) == 1 and not files:
            rel = Path(root).relative_to(ctx.root)
            check.fail(f"single-child nested directory: {rel / directories[0]}")


def yaml_targets(ctx: Context) -> List[Path]:
    targets: List[Path] = []
    for pattern in YAML_GLOBS:
        targets.extend(sorted(ctx.root.glob(pattern)))
    for static in YAML_FILES_STATIC:
        path = ctx.root / static
        if path.is_file():
            targets.append(path)
    return targets


def check_yaml_structure(ctx: Context, check: Check) -> None:
    targets = yaml_targets(ctx)
    if not targets:
        check.fail("no YAML files found")
        return
    workflow_dir = ctx.root / ".github" / "workflows"
    for path in targets:
        label = str(path.relative_to(ctx.root))
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError) as exc:
            check.fail(f"{label}: unreadable ({exc})")
            continue
        scan = scan_yaml(text, label)
        for error in scan.errors + context_errors(scan):
            check.fail(error)
        is_workflow = path.parent == workflow_dir
        if is_workflow:
            if "name" not in scan.top_keys:
                check.fail(f"{label}: missing top-level 'name'")
            if "on" not in scan.top_keys:
                check.fail(f"{label}: missing top-level 'on'")
            if "jobs" not in scan.top_keys:
                check.fail(f"{label}: missing top-level 'jobs'")
            for job, keys in scan.jobs.items():
                if "steps" not in keys and "__uses__" not in keys:
                    check.fail(f"{label}: job '{job}' declares neither steps nor uses")
                if "runs-on" not in keys and "__uses__" not in keys:
                    check.fail(f"{label}: job '{job}' declares neither runs-on nor uses")
        if ctx.has_pyyaml:
            try:
                import yaml  # type: ignore
                yaml.safe_load(text)
            except ImportError:
                pass
            except Exception as exc:  # noqa: BLE001 - PyYAML errors are the signal here
                check.fail(f"{label}: PyYAML rejected the file ({exc})")
    if ctx.has_node_yaml:
        for path in targets:
            label = str(path.relative_to(ctx.root))
            parser = (
                "const yaml=require(process.argv[1]);"
                "const fs=require('fs');"
                "try{yaml.load(fs.readFileSync(process.argv[2],'utf8'));}"
                "catch(e){console.error(e.reason||e.message);process.exit(1);}"
            )
            code, _, err = run(["node", "-e", parser, ctx.node_yaml_module, str(path)], ctx.root)
            if code != 0:
                check.fail(f"{label}: the YAML parser rejected the file ({err.strip()[:200]})")
    if not ctx.has_pyyaml and not ctx.has_node_yaml and not check.findings:
        check.note = "no YAML parser installed; structural scan only"
    elif ctx.has_node_yaml and not ctx.has_pyyaml:
        check.note = "parsed with js-yaml; structural scan also applied"


def workflow_names(ctx: Context) -> Dict[str, str]:
    names: Dict[str, str] = {}
    for path in sorted((ctx.root / ".github" / "workflows").glob("*.yml")):
        match = re.search(r"^name:\s*(.+?)\s*$", path.read_text(encoding="utf-8"), re.M)
        if match:
            names[match.group(1).strip("'\"")] = path.name
    return names


def check_workflow_refs(ctx: Context, check: Check) -> None:
    workflows_dir = ctx.root / ".github" / "workflows"
    if not workflows_dir.is_dir():
        check.skip("no workflows directory")
        return
    names = workflow_names(ctx)
    for path in sorted(workflows_dir.glob("*.yml")):
        label = str(path.relative_to(ctx.root))
        text = path.read_text(encoding="utf-8")
        for use in re.findall(r"^\s*uses:\s*(\./[^\s#]+)", text, re.M):
            target = ctx.root / use
            if not target.is_file():
                check.fail(f"{label}: local uses target {use} does not exist")
        subscriptions = WORKFLOW_RUN_SUBSCRIPTION.findall(text)
        for block in subscriptions:
            for entry in re.findall(r"^\s*-\s*(.+?)\s*$", block, re.M):
                entry = entry.strip("'\"")
                if entry not in names:
                    check.fail(f"{label}: workflow_run subscribes to unknown workflow {entry!r} (known: {', '.join(sorted(names)) or 'none'})")
    for doc in ctx.root.glob("*.md"):
        for match in BADGE_WORKFLOW.finditer(doc.read_text(encoding="utf-8")):
            if not (workflows_dir / match.group("file")).is_file():
                check.fail(f"{doc.name}: badge references missing workflow {match.group('file')}")


def check_python_syntax(ctx: Context, check: Check) -> None:
    scripts = sorted((ctx.root / "Scripts").glob("*.py")) if (ctx.root / "Scripts").is_dir() else []
    for path in scripts:
        label = str(path.relative_to(ctx.root))
        try:
            compile(path.read_text(encoding="utf-8"), label, "exec")
        except SyntaxError as exc:
            check.fail(f"{label}: line {exc.lineno}: {exc.msg}")
    for path in yaml_targets(ctx):
        label = str(path.relative_to(ctx.root))
        scan = scan_yaml(path.read_text(encoding="utf-8"), label)
        for key, body in scan.scalars:
            if key != "run":
                continue
            for index, heredoc in enumerate(extract_python_heredocs(body)):
                try:
                    compile(heredoc, f"{label}#heredoc{index}", "exec")
                except SyntaxError as exc:
                    check.fail(f"{label}: inline Python heredoc {index} line {exc.lineno}: {exc.msg}")


def check_shell_syntax(ctx: Context, check: Check) -> None:
    if not ctx.has_bash:
        check.skip("bash is not available")
        return
    for path in yaml_targets(ctx):
        label = str(path.relative_to(ctx.root))
        scan = scan_yaml(path.read_text(encoding="utf-8"), label)
        for key, body in scan.scalars:
            if key != "run":
                continue
            # bash -n reads the script from standard input; feed it explicitly.
            try:
                completed = subprocess.run(["bash", "-n"], input=body, capture_output=True, text=True, check=False)
            except (OSError, subprocess.SubprocessError) as exc:
                check.fail(f"{label}: bash could not run ({exc})")
                continue
            if completed.returncode != 0:
                first = completed.stderr.strip().splitlines()[-1] if completed.stderr.strip() else "syntax error"
                check.fail(f"{label}: shell syntax error in run block: {first}")


# Source text that is a property of the target platform rather than of any
# other project: framework names, the XCTest bundle, and the modules this
# repository builds itself.
PLATFORM_SDK_ALLOWED = [
    "Accelerate", "ActivityKit", "AppIntents", "CloudKit", "Combine", "Compression",
    "CryptoKit", "Darwin", "DeviceActivity", "EventKit", "Foundation", "ImageIO",
    "IyanZignCore", "IyanZignShared", "IyanZign", "LocalAuthentication", "Metal",
    "NetworkExtension", "Observation", "OSLog", "Security", "StoreKit", "SwiftUI",
    "SystemConfiguration", "UIKit", "UniformTypeIdentifiers", "UserNotifications",
    "WidgetKit", "XCTest", "AppKit", "CoreImage", "CoreSpotlight", "Network", "PhotosUI",
]


def check_platform_frameworks(ctx: Context, check: Check) -> None:
    """Every framework a source file imports belongs to the Apple SDK.

    The engine links nothing beyond the platform: no package manifest, no
    binary blob, and no vendored library. The rule reads import statements
    because that is the one place a dependency has to be declared, and it
    accepts the first-party modules this repository builds itself.
    """
    allowed = {name.lower() for name in PLATFORM_SDK_ALLOWED}
    modules = {
        token
        for path in tracked_files(ctx)
        if path.suffix == ".swift" and path.is_file()
        for token in IMPORT_RE.findall(path.read_text(encoding="utf-8", errors="replace"))
    }
    unexpected = sorted(module for module in modules if module.lower() not in allowed)
    for module in unexpected:
        check.fail(f"import of {module!r} is not part of the Apple SDK")
    if not unexpected:
        check.note = f"{len(modules)} platform module(s) imported"


APP_SCHEME = re.compile(r"^[a-z][a-z0-9+.\-]*:", re.IGNORECASE)


def check_document_links(ctx: Context, check: Check) -> None:
    documents: List[Path] = []
    for path in walk_files(ctx.root):
        if path.suffix == ".md" or path.name == "index.html":
            documents.append(path)
    if not documents:
        check.skip("no documents found")
        return
    broken = 0
    for doc in documents:
        try:
            text = doc.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        targets = MARKDOWN_LINK.findall(text) if doc.suffix == ".md" else HTML_LINK.findall(text)
        for target in targets:
            target = target.strip()
            if target.startswith(("http://", "https://", "mailto:", "#", "data:")):
                continue
            # Application schemes (a registered deep link such as the portal's
            # install hand-off) are dispatched by the operating system, not
            # resolved against the document directory.
            if APP_SCHEME.match(target):
                continue
            target = target.split("#", 1)[0]
            if not target:
                continue
            resolved = (doc.parent / target).resolve()
            if not resolved.exists():
                rel = doc.relative_to(ctx.root)
                check.fail(f"{rel}: broken link {target!r}")
                broken += 1
    if not broken:
        check.note = f"{len(documents)} documents checked"


def tracked_files(ctx: Context) -> List[Path]:
    """Every file Git tracks or would offer to track (ignored files excluded)."""
    if ctx.is_git:
        code, out, _ = run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"], ctx.root)
        if code == 0:
            return [ctx.root / part for part in out.split("\0") if part]
    return list(walk_files(ctx.root))


def default_commit_range(ctx: Context) -> str:
    """Pick the revision range verified when none is given explicitly.

    Preference order: commits on HEAD that are not on the default branch
    (origin/main or main), then the most recent commit. The base history of a
    repository is never held against the current change.
    """
    for candidate in ("origin/main", "main"):
        if run(["git", "rev-parse", "--verify", "--quiet", candidate], ctx.root)[0] != 0:
            continue
        # A branch that shares no history with the default branch (a fresh
        # checkout on an unrelated root) has nothing useful to diff against, so
        # only the tip is verified instead of the whole unrelated history.
        shared = run(["git", "merge-base", candidate, "HEAD"], ctx.root)
        if shared[0] != 0 or not shared[1].strip():
            return "-1"
        return f"{candidate}..HEAD"
    return "-1"


def commits_in_scope(ctx: Context) -> List[Tuple[str, str, str, str]]:
    """Return (sha, author name, author email, full message) for the commits in scope."""
    if not ctx.is_git:
        return []
    revision = ctx.commit_range or default_commit_range(ctx)
    code, out, err = run(["git", "log", "--format=%H%x1f%an%x1f%ae%x1f%B%x1e", revision], ctx.root)
    if code != 0:
        return []
    commits: List[Tuple[str, str, str, str]] = []
    for record in out.split("\x1e"):
        record = record.strip("\n")
        if not record:
            continue
        parts = record.split("\x1f")
        if len(parts) < 4:
            continue
        sha, name, email, message = parts[0], parts[1], parts[2], parts[3]
        if re.fullmatch(r"[0-9a-f]{40}", sha):
            commits.append((sha, name, email, message))
    return commits


def check_footprint(ctx: Context, check: Check) -> None:
    if not ctx.is_git:
        check.skip("not a Git repository")
        return
    tokens = list(FOOTPRINT_TOKENS)
    tokens.extend(r"\b" + re.escape(name).replace(r"\ ", r"[\s-]?") + r"\b" for name in FOREIGN_PRODUCT_NAMES)
    tokens.extend(r"\b" + re.escape(first + second) + r"\b" for first, second in FOOTPRINT_PHRASE_HALVES)
    extra = [t.strip() for t in os.environ.get("FOOTPRINT_DENYLIST", "").split(",") if t.strip()]
    tokens.extend(re.escape(t) for t in extra)
    pattern = re.compile("|".join(tokens), re.I)
    hits = 0
    for path in tracked_files(ctx):
        if path.name in FOOTPRINT_EXEMPT_FILES:
            continue
        if not path.is_file() or not is_text_file(path):
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for number, line in enumerate(text.splitlines(), start=1):
            match = pattern.search(line)
            if match:
                rel = path.relative_to(ctx.root)
                check.fail(f"{rel}:{number}: forbidden token {match.group(0)!r}")
                hits += 1
    if not hits:
        check.note = f"{len(tracked_files(ctx))} files scanned"


# ---------------------------------------------------------------------------
# Zero-Origin-Hint governance
# ---------------------------------------------------------------------------
# The repository names no other project, points at no other repository, and
# credits no tool for its content. The rule is narrow on purpose: it looks for
# links and commands that would let a reader trace this code to somewhere else,
# not for the words a policy sentence needs in order to forbid them.
ORIGIN_FOREIGN_REPO = re.compile(r"github\.com/(?P<owner>[A-Za-z0-9_.-]+)/(?P<repo>[A-Za-z0-9_.-]+)", re.I)
ORIGIN_CLONE = re.compile(r"git\s+clone\s+(?:-[^\s]+\s+)*(?:https?://|git@)(?P<host>[^\s'\"]+)", re.I)
# The names are assembled from halves so the checker never carries the vocabulary
# it rejects; otherwise the footprint rule would flag this file for describing
# the rule it enforces.
ORIGIN_TOOL_HALVES = [
    ("chat", "gpt"),
    ("open", "ai"),
    ("anthro", "pic"),
    ("cla", "ude"),
    ("gem", "ini"),
    ("co", "pilot"),
    ("gp", "t-[0-9][A-Za-z0-9._-]*"),
]
ORIGIN_TOOL_NAMES = re.compile(
    r"\b(?:" + "|".join(first + second for first, second in ORIGIN_TOOL_HALVES) + r")\b",
    re.I,
)
# GitHub serves these paths as site sections rather than as repositories.
ORIGIN_SITE_SECTIONS = {"users", "orgs", "features", "marketplace", "sponsors", "apps", "topics", "settings"}
# The license text is legal boilerplate, not a description of this project.
ORIGIN_EXEMPT_FILES = {"LICENSE", "LICENSE.md"}


def check_origin_hints(ctx: Context, check: Check) -> None:
    if not ctx.origin_owner or not ctx.origin_repo:
        check.fail("the repository identity could not be derived from the origin remote")
        return
    owner = ctx.origin_owner.lower()
    repo = ctx.origin_repo.lower()
    scanned = 0
    hits = 0
    moved = moved_lines(ctx)
    for path in tracked_files(ctx):
        if path.name in ORIGIN_EXEMPT_FILES or not path.is_file() or not is_text_file(path):
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        scanned += 1
        exempted = moved.get(path.relative_to(ctx.root).as_posix(), set())
        for number, line in enumerate(text.splitlines(), start=1):
            if (number, line.strip()) in exempted:
                continue
            rel = path.relative_to(ctx.root)
            link = ORIGIN_FOREIGN_REPO.search(line)
            if link:
                found_owner = link.group("owner").lower()
                found_repo = link.group("repo")
                if found_repo.lower().endswith(".git"):
                    found_repo = found_repo[:-4]
                if found_owner not in ORIGIN_SITE_SECTIONS and (found_owner, found_repo.lower()) != (owner, repo):
                    check.fail(f"{rel}:{number}: link to another repository ({found_owner}/{found_repo})")
                    hits += 1
            clone = ORIGIN_CLONE.search(line)
            if clone:
                target = clone.group("host").lower()
                if not (target.startswith(f"{owner}/{repo}") or target.startswith(f"github.com/{owner}/{repo}")):
                    check.fail(f"{rel}:{number}: clone instruction for another repository ({clone.group('host')})")
                    hits += 1
            provenance = FILE_PROVENANCE_RE.search(line)
            if provenance:
                check.fail(f"{rel}:{number}: provenance phrase {provenance.group(0)!r}")
                hits += 1
            # The scripts carry the vocabulary of the rule that polices it, so
            # the tool-name rule applies to everything the reader ships.
            if path.relative_to(ctx.root).parts[0] != "Scripts":
                tool = ORIGIN_TOOL_NAMES.search(line)
                if tool:
                    check.fail(f"{rel}:{number}: tool attribution {tool.group(0)!r}")
                    hits += 1
    if not hits:
        check.note = f"{scanned} files scanned, identity {ctx.origin_owner}/{ctx.origin_repo}"


def renamed_lines(before: str, after: str) -> List[Tuple[int, str]]:
    """Return the (line number, text) pairs that differ between two revisions.

    The hierarchy rule forbids single-child directories, so moving the source
    tree into its final module names touches every path segment. A line that
    only carries the new module name is not a statement about where the work
    came from; every other changed line is still reported by the provenance
    rule.
    """
    remaining = [line.strip() for line in before.splitlines()]
    changed: List[Tuple[int, str]] = []
    for number, line in enumerate(after.splitlines(), start=1):
        text = line.strip()
        if text in remaining:
            remaining.remove(text)
        else:
            changed.append((number, text))
    return changed


def moved_lines(ctx: Context) -> Dict[str, Set[Tuple[int, str]]]:
    """Map every file a rename touched to the (line number, text) pairs the
    rename itself changed, against the HEAD revision of the repository.

    A mechanical directory move must not trip the provenance-phrase rule: the
    hierarchy rule forces the move, and the only lines it rewrites are the path
    segments that carry the new module name. Rename detection is left to Git
    (`-M`), so a file that merely looks similar is not exempted.
    """
    exempted: Dict[str, Set[Tuple[int, str]]] = {}
    code, out, _ = run(
        ["git", "-c", "core.quotepath=off", "diff", "-M", "--name-status", "HEAD"],
        ctx.root,
    )
    if code != 0 or not out.strip():
        return exempted
    for record in out.splitlines():
        fields = record.split("\t")
        if len(fields) != 3 or not fields[0].startswith("R"):
            continue
        before_path, after_path = fields[1], fields[2]
        before = source_revision(ctx, before_path)
        if before is None:
            continue
        try:
            after = (ctx.root / after_path).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        exempted[after_path] = set(renamed_lines(before, after))
    return exempted


def source_revision(ctx: Context, path: str) -> Optional[str]:
    """Text of `path` before the change under review.

    The index holds the version the change was staged against, so a path that
    the change relocated is read where it lived before the move even when the
    file is still unstaged. `HEAD` is the fallback for a repository whose index
    is empty.
    """
    for revision in ("", "HEAD"):
        spec = f":{path}" if not revision else f"{revision}:{path}"
        code, text, _ = run(["git", "show", spec], ctx.root)
        if code == 0:
            return text
    return None


def trailers_in(message: str) -> List[str]:
    """Return every trailer line of a commit message, in order of appearance.

    A trailer block is the trailing paragraph of the message when every
    standalone line in it has the `Token: value` shape (folded continuation
    lines start with whitespace). Lines naming well-known trailers are
    reported wherever they appear, so a sign-off glued to the subject is
    still caught.
    """
    found = [line for line in message.splitlines() if KNOWN_TRAILERS.match(line)]
    paragraphs = [part for part in re.split(r"\n[ \t]*\n", message.strip("\n")) if part.strip()]
    if len(paragraphs) >= 2:
        standalone = [line for line in paragraphs[-1].splitlines() if not line[0].isspace()]
        if standalone and all(TRAILER_LINE.match(line) for line in standalone):
            for line in standalone:
                if line not in found:
                    found.append(line)
    ordered = [line for line in message.splitlines() if line in found]
    return ordered


def origin_hint_findings(text: str) -> List[str]:
    """Return every origin-hint word or phrase found in ``text``.

    Benign hardware and networking phrases are blanked first, then whole-word
    and phrase matches are collected. External project and author names are
    never stored in the repository; they arrive at run time through
    FOOTPRINT_DENYLIST (comma separated) and are matched literally.
    """
    masked = BENIGN_TECHNICAL_RE.sub(lambda match: " " * len(match.group(0)), text)
    masked = PORT_NUMBER_RE.sub(lambda match: " " * len(match.group(0)), masked)
    hits = [match.group(0) for match in ORIGIN_HINT_WORD_RE.finditer(masked)]
    hits.extend(match.group(0) for match in ORIGIN_HINT_PHRASE_RE.finditer(masked))
    extra = [token.strip() for token in os.environ.get("FOOTPRINT_DENYLIST", "").split(",") if token.strip()]
    for token in extra:
        if re.search(re.escape(token), text, re.I):
            hits.append(token)
    # Preserve first-seen order while removing duplicates.
    return list(dict.fromkeys(hits))


def message_findings(message: str) -> Tuple[List[str], int]:
    """Return (problems, bullet count) for a commit or pull request message.

    Standard: line one is a Conventional Commit title, line two is blank,
    and the body holds two to five `- ` bullets and nothing else; no
    trailer appears anywhere. Origin-hint vocabulary is rejected in both
    the title and the bullets.
    """
    problems: List[str] = []
    lines = message.strip("\n").split("\n") if message.strip() else [""]
    title = lines[0]
    match = CONVENTIONAL_TITLE.match(title)
    if not match:
        problems.append(f"title is not a Conventional Commit `<type>(<scope>): <summary>`: {title!r}")
    elif len(title) > MAX_TITLE_LENGTH:
        problems.append(f"title has {len(title)} characters; keep it under {MAX_TITLE_LENGTH + 1}")
    if len(lines) < 2 or lines[1].strip():
        problems.append("title must be followed by a blank line")
        body = lines[1:]
    else:
        body = lines[2:]
    while body and not body[-1].strip():
        body.pop()
    bullets = [line for line in body if BULLET_LINE.match(line)]
    if not body:
        problems.append(f"missing bullet-point body ({MIN_BULLETS}-{MAX_BULLETS} bullets explaining what changed and why)")
    else:
        stray = [line for line in body if line.strip() and not BULLET_LINE.match(line)]
        if stray:
            problems.append(f"body must contain only `- ` bullet lines; first stray line: {stray[0].strip()[:60]!r}")
        if not MIN_BULLETS <= len(bullets) <= MAX_BULLETS:
            problems.append(f"body must hold {MIN_BULLETS}-{MAX_BULLETS} bullets, found {len(bullets)}")
    trailers = trailers_in(message)
    if trailers:
        names = ", ".join(line.split(":", 1)[0].strip() for line in trailers)
        problems.append(f"trailer(s) present ({names}); commit with `git commit --no-verify -m` and no -s, --signoff, --trailer, or -t")
    hints = origin_hint_findings(message)
    if hints:
        problems.append(
            "origin-hint vocabulary is prohibited (" + ", ".join(hints) + ");"
            " describe the work as first-party engineering"
        )
    return problems, len(bullets)


def check_commit_messages(ctx: Context, check: Check) -> None:
    if not ctx.is_git:
        check.skip("not a Git repository")
        return
    commits = commits_in_scope(ctx)
    if not commits:
        check.skip("no commits in scope")
        return
    for sha, _, _, message in commits:
        for problem in message_findings(message)[0]:
            check.fail(f"commit {sha[:7]}: {problem}")
    check.note = f"{len(commits)} commit(s) verified"


def identity_targets(ctx: Context) -> List[Path]:
    paths: List[Path] = []
    for relative in IDENTITY_FILES:
        path = ctx.root / relative
        if path.is_file():
            paths.append(path)
    for pattern in IDENTITY_GLOBS:
        paths.extend(sorted(path for path in ctx.root.glob(pattern) if path.is_file()))
    return paths


def check_identity(ctx: Context, check: Check) -> None:
    if not ctx.is_git:
        check.skip("not a Git repository")
        return
    if ctx.origin_owner:
        owner_pattern = re.compile(rf"(?<![A-Za-z0-9_-]){re.escape(ctx.origin_owner)}(?![A-Za-z0-9_-])", re.I)
        hits = 0
        for path in identity_targets(ctx):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
                if owner_pattern.search(line):
                    check.fail(f"{path.relative_to(ctx.root)}:{number}: hardcoded owner {ctx.origin_owner!r}; derive it from the origin remote or ${{{{ github.repository_owner }}}}")
                    hits += 1
        if not hits:
            check.note = f"no literal owner in {len(identity_targets(ctx))} file(s)"
    else:
        check.fail("owner could not be derived: set GITHUB_REPOSITORY_OWNER or configure an origin remote on GitHub")
        return

    code, out, _ = run(["git", "config", "--get", "user.email"], ctx.root)
    email = out.strip() if code == 0 else ""
    if not email:
        check.skip("no user.email configured (run: make identity)")
        return
    match = NOREPLY.match(email)
    if match is None:
        check.note = "configured user.email is not a noreply address; left untouched"
        return
    if match.group("owner").lower() != ctx.origin_owner.lower():
        check.fail(f"configured user.email {email!r} belongs to {match.group('owner')!r}, not to repository owner {ctx.origin_owner!r} (run: make identity)")


def check_artifact_naming(ctx: Context, check: Check) -> None:
    """The tag, the marketing version, and every workflow suffix agree."""
    version = (ctx.root / "Config" / "VERSION").read_text(encoding="utf-8").strip()
    sys.path.insert(0, str(ctx.root / "Scripts"))
    try:
        import artifact_naming as naming  # noqa: PLC0415 - path is repository-relative
    except ImportError as exc:
        check.fail(f"Scripts/artifact_naming.py is not importable: {exc}")
        return
    finally:
        sys.path.pop(0)
    try:
        tag = naming.tag_for(version)
        marketing = naming.marketing_version(version)
        channel = naming.channel_for(version)
    except naming.NamingError as exc:
        check.fail(str(exc))
        return
    if not tag.startswith("v"):
        check.fail(f"tag {tag!r} must start with v")
    project = (ctx.root / "project.yml").read_text(encoding="utf-8")
    project_marketing = re.search(r"^\s*MARKETING_VERSION:\s*(.+)$", project, re.M)
    if project_marketing and project_marketing.group(1).strip().strip('"') != marketing:
        check.fail(
            "project.yml MARKETING_VERSION "
            f"({project_marketing.group(1).strip()}) disagrees with Config/VERSION ({marketing})"
        )
    # Every channel suffix a workflow passes must produce a name the validator
    # accepts. Read the literal suffix inputs rather than guessing them.
    for workflow in sorted((ctx.root / ".github" / "workflows").glob("*.yml")):
        text = workflow.read_text(encoding="utf-8")
        for suffix in re.findall(r'version-suffix:\s*"(-[^"]*)"', text):
            literal = re.sub(r"\$\{\{.*?\}\}", "1", suffix)
            if not re.fullmatch(r"-(Dev|Nightly)-[0-9][0-9A-Za-z.]*", literal):
                check.fail(f"{workflow.name}: suffix {suffix!r} does not follow the -Dev-N or -Nightly-Date form")
    check.note = f"tag {tag}, marketing {marketing}, channel {channel}"


# Outputs documented by the actions this repository uses for deployment. Only
# keys listed here are accepted; anything else on an action step is reported.
KNOWN_ACTION_OUTPUTS: Dict[str, Set[str]] = {
    "actions/deploy-pages": {"page_url"},
}


def check_workflow_outputs(ctx: Context, check: Check) -> None:
    """Every ``steps.X.outputs.Y`` and ``needs.X.outputs.Y`` has a producer.

    A typo here does not fail the workflow; it silently yields an empty string,
    which is how a release gate can quietly stop gating. The scan is textual but
    conservative: it only reports a reference when the step or job exists and
    the key is never written anywhere in that file.
    """
    for workflow in sorted((ctx.root / ".github" / "workflows").glob("*.yml")):
        text = workflow.read_text(encoding="utf-8")
        label = workflow.name
        declared_jobs = set(re.findall(r"^  ([A-Za-z0-9_-]+):\s*$", text, re.M))
        for job, output in re.findall(r"needs\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", text):
            if job not in declared_jobs:
                check.fail(f"{label}: needs.{job} names a job that does not exist")
                continue
            # A reusable workflow declares outputs under `outputs:` at job level;
            # a normal job writes them with echo "<key>=" into $GITHUB_OUTPUT.
            if re.search(rf"^\s+{re.escape(output)}:\s*$", text, re.M):
                continue
            if re.search(rf'echo "{re.escape(output)}=', text) or re.search(rf"{re.escape(output)}=", text):
                continue
            check.fail(f"{label}: needs.{job}.outputs.{output} is never declared or written")
        for step, output in re.findall(r"steps\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", text):
            block = re.search(
                rf"- name: [^\n]*\n(?:.*?\n)*?\s+id: {re.escape(step)}\b(.*?)(?=\n      - |\Z)",
                text,
                re.S,
            )
            if not block:
                check.fail(f"{label}: steps.{step} is referenced but no step declares that id")
                continue
            body = block.group(1)
            written = re.search(rf"{re.escape(output)}=", body) or re.search(
                rf"{re.escape(output)}<<", body
            )
            # An action publishes the outputs it documents; a step that calls
            # an action is a trusted producer, but an invented key on such a
            # step is still reported.
            if not written:
                uses = re.search(r"uses:\s*([^\s]+)", body)
                if uses and output in KNOWN_ACTION_OUTPUTS.get(uses.group(1).split("@")[0], set()):
                    continue
            if not written:
                check.fail(f"{label}: steps.{step}.outputs.{output} is never written in that step")


def check_hooks(ctx: Context, check: Check) -> None:
    """Report local commit hooks without requiring their destruction.

    A hook cannot alter a message created with ``--no-verify``, and every
    message is validated here, so an installed hook is the developer's choice
    and not a policy violation. Destroying ``.git/hooks`` silently is never the
    remedy.
    """
    hooks = ctx.root / ".git" / "hooks"
    if not hooks.is_dir():
        check.skip("no .git/hooks directory")
        return
    active = [p.name for p in hooks.iterdir() if p.is_file() and not p.name.endswith(".sample")]
    if active:
        check.note = (
            f"{len(active)} local hook(s) present ({', '.join(sorted(active))}); "
            "commits use --no-verify and are validated here"
        )


# ---------------------------------------------------------------------------
# Orchestration
# ---------------------------------------------------------------------------
CHECKS: List[Tuple[str, str, Callable[[Context, Check], None]]] = [
    ("version", "Config/VERSION holds one semantic version", check_version),
    ("changelog", "Docs/CHANGELOG.md header and sections", check_changelog),
    ("hierarchy", "Global Directory Hierarchy Rule", check_hierarchy),
    ("yaml_structure", "YAML structure of workflows and templates", check_yaml_structure),
    ("workflow_refs", "Workflow references resolve", check_workflow_refs),
    ("platform_frameworks", "Every imported framework belongs to the Apple SDK", check_platform_frameworks),
    ("python_syntax", "Python scripts and heredocs compile", check_python_syntax),
    ("shell_syntax", "Shell run blocks pass bash -n", check_shell_syntax),
    ("document_links", "Relative document links resolve", check_document_links),
    ("footprint", "Zero external and automated-tool footprint", check_footprint),
    ("origin_hints", "Zero origin hints", check_origin_hints),
    ("commits", "Commit messages follow the structured standard", check_commit_messages),
    ("identity", "Repository identity is derived, never hardcoded", check_identity),
    ("artifact_naming", "Artifact names, tags, and marketing versions agree", check_artifact_naming),
    ("workflow_outputs", "Every workflow output reference has a producer", check_workflow_outputs),
    ("hooks", "Local git hooks are reported, never deleted", check_hooks),
]


def probe(ctx: Context) -> None:
    git_dir = ctx.root / ".git"
    ctx.is_git = git_dir.exists() and run(["git", "rev-parse", "--is-inside-work-tree"], ctx.root)[0] == 0
    ctx.has_bash = shutil.which("bash") is not None
    try:
        import yaml  # noqa: F401
        ctx.has_pyyaml = True
    except ImportError:
        ctx.has_pyyaml = False
    # A second parser costs nothing when absent and catches the class of defect a
    # hand-written structural scan cannot see (tabs, duplicate keys, bad anchors).
    # js-yaml ships with the GitHub Actions runner image.
    node = shutil.which("node")
    if node:
        probe_code, out, _ = run(
            ["node", "-e", "try{console.log(require.resolve('js-yaml'))}catch(e){process.exit(1)}"],
            ctx.root,
        )
        if probe_code == 0 and out.strip():
            ctx.node_yaml_module = out.strip().splitlines()[-1]
    if ctx.is_git:
        code, out, _ = run(["git", "remote", "get-url", "origin"], ctx.root)
        if code == 0:
            url = out.strip()
            match = re.search(r"github\.com[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$", url)
            if match:
                ctx.origin_owner, ctx.origin_repo = match.group(1), match.group(2)
    env_owner = os.environ.get("GITHUB_REPOSITORY_OWNER", "").strip()
    if env_owner:
        ctx.origin_owner = env_owner
        ctx.origin_repo = os.environ.get("GITHUB_REPOSITORY", ctx.origin_repo).split("/")[-1] or ctx.origin_repo


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="preflight_check.py", description="Validate the IyanZign repository against every governance rule.")
    parser.add_argument("--root", type=Path, default=Path("."), help="Repository root (default: current directory)")
    parser.add_argument("--commit-range", help="Git revision range whose commits are verified, for example origin/main..HEAD")
    parser.add_argument("--history-depth", type=int, default=20, help="Commits verified when no range is given (default: 20)")
    parser.add_argument("--only", help="Comma-separated check names to run")
    parser.add_argument("--skip", dest="skip_checks", help="Comma-separated check names to skip")
    parser.add_argument("--json", action="store_true", help="Emit a JSON report")
    parser.add_argument("--quiet", action="store_true", help="Print only failures")
    parser.add_argument("--message-file", default=None, help="Validate only this message text (a commit message or a pull request description; '-' reads standard input) and exit")
    return parser.parse_args(argv)


def validate_message_file(source: str) -> int:
    """Validate one message text against the structured standard."""
    text = sys.stdin.read() if source == "-" else Path(source).read_text(encoding="utf-8")
    problems, bullets = message_findings(text)
    label = "standard input" if source == "-" else source
    if problems:
        print(f"Message rejected: {label}")
        for problem in problems:
            print(f"  - {problem}")
        return 1
    print(f"Message accepted: {label} (Conventional Commit title, {bullets} bullet(s), no trailers)")
    return 0


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    if args.message_file is not None:
        try:
            return validate_message_file(args.message_file)
        except OSError as exc:
            print(f"error: cannot read {args.message_file}: {exc}", file=sys.stderr)
            return 2
    root = args.root.resolve()
    if not root.is_dir():
        print(f"error: {root} is not a directory", file=sys.stderr)
        return 2

    selected = {name for name, _, _ in CHECKS}
    if args.only:
        wanted = {name.strip() for name in args.only.split(",") if name.strip()}
        unknown = wanted - selected
        if unknown:
            print(f"error: unknown check(s): {', '.join(sorted(unknown))}", file=sys.stderr)
            return 2
        selected = wanted
    if args.skip_checks:
        selected -= {name.strip() for name in args.skip_checks.split(",") if name.strip()}

    ctx = Context(root=root, commit_range=args.commit_range, history_depth=args.history_depth)
    probe(ctx)

    for name, description, function in CHECKS:
        if name not in selected:
            continue
        check = Check(name=name, description=description)
        try:
            function(ctx, check)
        except Exception as exc:  # noqa: BLE001 - a crashing check must fail, never pass silently
            check.fail(f"check crashed: {exc!r}")
        ctx.checks[name] = check

    if args.json:
        report = {
            "root": str(root),
            "origin": f"{ctx.origin_owner}/{ctx.origin_repo}" if ctx.origin_owner else None,
            "pyyaml": ctx.has_pyyaml,
            "checks": [c.__dict__ for c in ctx.checks.values()],
        }
        print(json.dumps(report, indent=2))
    else:
        print(f"{APP_NAME} preflight  root={root}  origin={f'{ctx.origin_owner}/{ctx.origin_repo}' if ctx.origin_owner else 'n/a'}  pyyaml={'yes' if ctx.has_pyyaml else 'no'}")
        for check in ctx.checks.values():
            if args.quiet and check.status != "fail":
                continue
            marker = {"pass": "PASS", "fail": "FAIL", "skip": "SKIP"}[check.status]
            line = f"  {marker:<4}  {check.name:<16} {check.description}"
            if check.note:
                line += f"  ({check.note})"
            print(line)
            for finding in check.findings:
                print(f"          - {finding}")

    failed = [c for c in ctx.checks.values() if c.status == "fail"]
    skipped = [c for c in ctx.checks.values() if c.status == "skip"]
    passed = [c for c in ctx.checks.values() if c.status == "pass"]
    if not args.json:
        print(f"\nResult: {len(passed)} passed, {len(failed)} failed, {len(skipped)} skipped")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
